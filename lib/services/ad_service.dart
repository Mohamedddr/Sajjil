import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/local_db.dart';
import 'supabase_service.dart';

/// Represents a non-intrusive, locally-cached student announcement / ad.
class SajjilAd {
  final String id;
  final String type; // 'text' | 'image' | 'video'
  final String text;
  final String mediaUrl;
  final String linkUrl;
  final int expiresAtMs; // 0 = no explicit expiry
  final int maxSec; // clamped to 1..10s for video
  final String localPath;

  const SajjilAd({
    required this.id,
    required this.type,
    required this.text,
    required this.mediaUrl,
    required this.linkUrl,
    required this.expiresAtMs,
    required this.maxSec,
    this.localPath = '',
  });

  bool get isExpired => expiresAtMs > 0 && DateTime.now().millisecondsSinceEpoch > expiresAtMs;
  bool get hasValidLink {
    final u = linkUrl.trim().toLowerCase();
    return u.startsWith('https://') || u.startsWith('http://');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'text': text,
        'media_url': mediaUrl,
        'url': linkUrl,
        'expires_at_ms': expiresAtMs,
        'max_sec': maxSec,
        'local_path': localPath,
      };

  static SajjilAd? fromJson(Map<String, dynamic> m) {
    final id = '${m['id'] ?? ''}'.trim();
    if (id.isEmpty) return null;
    final rawType = '${m['type'] ?? 'text'}'.trim().toLowerCase();
    final type = (rawType == 'image' || rawType == 'video') ? rawType : 'text';
    final rawSec = (m['max_sec'] is num) ? (m['max_sec'] as num).toInt() : 10;
    final maxSec = rawSec.clamp(1, 10);
    int expMs = 0;
    if (m['expires_at_ms'] is num) {
      expMs = (m['expires_at_ms'] as num).toInt();
    } else if (m['expires_at'] is String && '${m['expires_at']}'.isNotEmpty) {
      final dt = DateTime.tryParse('${m['expires_at']}');
      if (dt != null) expMs = dt.millisecondsSinceEpoch;
    }
    return SajjilAd(
      id: id,
      type: type,
      text: '${m['text'] ?? ''}'.trim(),
      mediaUrl: '${m['media_url'] ?? ''}'.trim(),
      linkUrl: '${m['url'] ?? ''}'.trim(),
      expiresAtMs: expMs,
      maxSec: maxSec,
      localPath: '${m['local_path'] ?? ''}'.trim(),
    );
  }
}

/// Non-intrusive, offline-cached Ads manager:
///   - Fetches remote config from `kv_config.student.ads`
///   - Downloads image or <=10s video locally so it opens instantly (even offline)
///   - Respects expiry date (`expires_at`) and permanent per-ID dismissal (`ad_dismissed_<id>`)
///   - Automatically deletes cached files when admin disables/deletes or replaces an ad!
class AdService {
  static const int _maxBytes = 15 * 1024 * 1024; // 15 MB safety cap on Wi-Fi
  static const int _mobileDailyMediaCap = 10 * 1024 * 1024; // 10 MB/day on Mobile Data!
  static const int _dataSaverImageMaxBytes = 1024 * 1024; // 1 MB max image in Data Saver on mobile
  static const String _kvCacheKey = 'cached_student_ad';
  static bool _checkedThisSession = false;

  /// Egyptian Limited-Internet Data Saver (ON by default!):
  ///   - On **Wi-Fi / Ethernet**: open media (images + ≤10s videos cache smoothly).
  ///   - On **Mobile Data**: strict **10 MB/day** media cap (protects 400 MB / 25 EGP bundles),
  ///     and when [dataSaver] is ON, video ads are skipped cleanly.
  ///   - Attendance, grades, alerts, and notes NEVER use this cap (< 50 KB/hour!).
  static bool dataSaver = true;

  static Future<bool> isOnWifi() async {
    try {
      final results = await Connectivity().checkConnectivity();
      return results.contains(ConnectivityResult.wifi) || results.contains(ConnectivityResult.ethernet);
    } catch (_) {
      return false;
    }
  }

  static String _todayQuotaKey() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return 'mobile_media_bytes_${now.year}$m$d';
  }

  static Future<int> mobileBytesUsedToday() async {
    try {
      return int.tryParse((await LocalDb.getKv(_todayQuotaKey())) ?? '0') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> _recordMobileBytes(int bytes) async {
    if (bytes <= 0) return;
    try {
      final used = await mobileBytesUsedToday();
      await LocalDb.setKv(_todayQuotaKey(), '${used + bytes}');
    } catch (_) {}
  }

  static Future<Directory> _cacheDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'ads_cache'));
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  static Future<void> clearCache({bool keepDismissals = true}) async {
    try {
      await LocalDb.removeKv(_kvCacheKey);
      final dir = await _cacheDir();
      if (dir.existsSync()) {
        for (final f in dir.listSync()) {
          try {
            f.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
      if (!keepDismissals) {
        await LocalDb.db.delete('kv', where: "k LIKE 'ad_dismissed_%'");
      }
    } catch (_) {}
  }

  static Future<bool> isDismissed(String id) async {
    return (await LocalDb.getKv('ad_dismissed_$id')) == '1';
  }

  static Future<void> dismiss(String id) async {
    await LocalDb.setKv('ad_dismissed_$id', '1');
  }

  static Future<bool> openLink(String url) async {
    final trimmed = url.trim();
    if (!trimmed.toLowerCase().startsWith('http://') && !trimmed.toLowerCase().startsWith('https://')) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('openLink error: $e');
      return false;
    }
  }

  /// Syncs the current student ad from Supabase and returns it ONLY if it is:
  ///   1. Enabled by admin
  ///   2. Not expired
  ///   3. Not dismissed by this student
  ///   4. Ready locally (image/video cached on disk!)
  static Future<SajjilAd?> fetchReadyAd({bool forceCheck = false}) async {
    if (_checkedThisSession && !forceCheck) return null;
    _checkedThisSession = true;

    final savedPref = await LocalDb.getKv('data_saver');
    if (savedPref != null) dataSaver = savedPref == '1';

    SajjilAd? candidate;
    try {
      final cfg = await SupabaseService.fetchAppConfig();
      if (cfg != null) {
        final stu = cfg['student'];
        final adsRaw = (stu is Map) ? stu['ads'] : null;
          if (adsRaw is Map) {
            final enabled = adsRaw['enabled'] == true;
            if (!enabled) {
              await clearCache();
              return null;
            }
            candidate = SajjilAd.fromJson(Map<String, dynamic>.from(adsRaw));
            if (candidate == null || candidate.isExpired) {
              await clearCache();
              return null;
            }
            if (candidate.type == 'text' && candidate.text.isEmpty) {
              await clearCache();
              return null;
            }
            if ((candidate.type == 'image' || candidate.type == 'video') && candidate.mediaUrl.isEmpty) {
              if (candidate.text.isEmpty) return null;
              candidate = SajjilAd(
                id: candidate.id,
                type: 'text',
                text: candidate.text,
                mediaUrl: '',
                linkUrl: candidate.linkUrl,
                expiresAtMs: candidate.expiresAtMs,
                maxSec: candidate.maxSec,
              );
            }
          } else {
            await clearCache();
            return null;
          }
      }
    } catch (_) {}

    // Fallback to previously downloaded offline cache if server unreachable
    if (candidate == null) {
      try {
        final raw = await LocalDb.getKv(_kvCacheKey);
        if (raw != null && raw.isNotEmpty) {
          final m = jsonDecode(raw);
          if (m is Map) {
            candidate = SajjilAd.fromJson(Map<String, dynamic>.from(m));
          }
        }
      } catch (_) {}
    }

    if (candidate == null || candidate.isExpired) {
      await clearCache();
      return null;
    }

    if (await isDismissed(candidate.id)) return null;

    // Cache media file locally so it plays instantly & works offline!
    final onWifi = await isOnWifi();
    String localPath = candidate.localPath;
    if (!onWifi && candidate.type == 'video' && dataSaver) {
      // On Mobile Data + Data Saver: protect Egyptian bundles (skip video download, keep text/link!)
      if (candidate.text.isEmpty) return null;
      return SajjilAd(
        id: candidate.id,
        type: 'text',
        text: candidate.text,
        mediaUrl: '',
        linkUrl: candidate.linkUrl,
        expiresAtMs: candidate.expiresAtMs,
        maxSec: candidate.maxSec,
      );
    }
    if (candidate.type == 'image' || candidate.type == 'video') {
      final alreadyOk = localPath.isNotEmpty && File(localPath).existsSync();
      if (!alreadyOk) {
        localPath = await _downloadMedia(candidate, onWifi: onWifi);
      }
      if (localPath.isEmpty) {
        // If media couldn't download and no text fallback, skip silently (never annoy user!)
        if (candidate.text.isEmpty) return null;
        return SajjilAd(
          id: candidate.id,
          type: 'text',
          text: candidate.text,
          mediaUrl: '',
          linkUrl: candidate.linkUrl,
          expiresAtMs: candidate.expiresAtMs,
          maxSec: candidate.maxSec,
        );
      }
    }

    final finalAd = SajjilAd(
      id: candidate.id,
      type: candidate.type,
      text: candidate.text,
      mediaUrl: candidate.mediaUrl,
      linkUrl: candidate.linkUrl,
      expiresAtMs: candidate.expiresAtMs,
      maxSec: candidate.maxSec,
      localPath: localPath,
    );
    await LocalDb.setKv(_kvCacheKey, jsonEncode(finalAd.toJson()));
    return finalAd;
  }

  static Future<String> _downloadMedia(SajjilAd ad, {required bool onWifi}) async {
    final uri = Uri.tryParse(ad.mediaUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return '';
    try {
      final dir = await _cacheDir();
      final ext = _guessExt(uri.path, ad.type);
      final safeId = ad.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final target = File(p.join(dir.path, 'ad_$safeId$ext'));
      if (target.existsSync() && target.lengthSync() > 0) return target.path;

      // Enforce 10 MB/day Mobile Data media ceiling (Wi-Fi stays open!)
      int remainingMobile = _mobileDailyMediaCap;
      if (!onWifi) {
        final usedToday = await mobileBytesUsedToday();
        remainingMobile = _mobileDailyMediaCap - usedToday;
        if (remainingMobile <= 0) return '';
      }

      // Clean older cached files before downloading the new campaign
      for (final f in dir.listSync()) {
        try {
          if (f.path != target.path) f.deleteSync(recursive: true);
        } catch (_) {}
      }

      final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      try {
        final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
        final res = await req.close().timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) return '';
        int cap = _maxBytes;
        if (!onWifi) {
          cap = remainingMobile < _maxBytes ? remainingMobile : _maxBytes;
          if (dataSaver && ad.type == 'image' && _dataSaverImageMaxBytes < cap) {
            cap = _dataSaverImageMaxBytes;
          }
        }
        if (res.contentLength > cap) return '';

        final sink = target.openWrite();
        int total = 0;
        await for (final chunk in res) {
          total += chunk.length;
          if (total > cap) {
            await sink.close();
            if (target.existsSync()) target.deleteSync();
            return '';
          }
          sink.add(chunk);
        }
        await sink.flush();
        await sink.close();
        if (!onWifi) await _recordMobileBytes(total);
        return target.lengthSync() > 0 ? target.path : '';
      } finally {
        client.close();
      }
    } catch (e) {
      debugPrint('Ad media cache failed: $e');
      return '';
    }
  }

  static String _guessExt(String pathStr, String type) {
    final lower = pathStr.toLowerCase();
    for (final e in ['.mp4', '.mov', '.webm', '.png', '.jpg', '.jpeg', '.webp', '.gif']) {
      if (lower.endsWith(e)) return e;
    }
    return type == 'video' ? '.mp4' : '.jpg';
  }
}
