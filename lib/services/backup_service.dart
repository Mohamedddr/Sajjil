import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import '../data/local_db.dart';
import 'supabase_service.dart';

class BackupResult {
  final bool ok;
  final String message;
  final int bytes;
  final Map<String, int> counts;

  const BackupResult({
    required this.ok,
    required this.message,
    this.bytes = 0,
    this.counts = const {},
  });
}

/// Complete Doctor Backup & Restore Engine for Sajjil:
///   - Tiny local compressed backup (`.json.gz` -> usually 5–150 KB!) saved to Phone / Google Drive
///   - Self-service Cloud Backup & Restore inside `public.archives` (latest 5 snapshots per doctor)
///   - Supports restoring:
///       1) Sajjil local `.json.gz` or `.json` backups
///       2) Sajjil Cloud snapshots
///       3) Admin exports (`admin_export_doctor_bundle` JSON files from Sajjil OS)
///   - Safe merge inside a SQLite transaction — NEVER crashes on duplicates or missing tables!
class BackupService {
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static Future<List<Map<String, Object?>>> _safeQuery(String table) async {
    try {
      return await LocalDb.db.query(table);
    } catch (_) {
      return [];
    }
  }

  /// Builds a clean, portable JSON snapshot of the doctor's entire local workspace.
  static Future<Map<String, dynamic>> buildBundle() async {
    final unis = await _safeQuery('universities');
    final subs = await _safeQuery('subjects');
    final secs = await _safeQuery('sections');
    final stus = await _safeQuery('students');
    final sess = await _safeQuery('sessions');
    final att = await _safeQuery('attendance');
    final adjs = await _safeQuery('adjustments');
    final notes = await _safeQuery('student_notes');
    final aiMsgs = await _safeQuery('ai_messages');

    final kvSafe = <String, String>{};
    for (final k in const ['prof_name', 'prof_uni', 'prof_fac', 'tx_power', 'last_mode']) {
      final v = await LocalDb.getKv(k);
      if (v != null && v.isNotEmpty) kvSafe[k] = v;
    }

    return {
      'app': 'sajjil_backup',
      'v': 2,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'counts': {
        'universities': unis.length,
        'subjects': subs.length,
        'sections': secs.length,
        'students': stus.length,
        'sessions': sess.length,
        'attendance': att.length,
        'adjustments': adjs.length,
        'ai_messages': aiMsgs.length,
      },
      'data': {
        'kv': kvSafe,
        'universities': unis,
        'subjects': subs,
        'sections': secs,
        'students': stus,
        'sessions': sess,
        'attendance': att,
        'adjustments': adjs,
        'student_notes': notes,
        'ai_messages': aiMsgs,
      },
    };
  }

  /// Estimates the real compressed backup size on disk / cloud.
  static Future<int> estimateCompressedBytes() async {
    final bundle = await buildBundle();
    final raw = utf8.encode(jsonEncode(bundle));
    return gzip.encode(raw).length;
  }

  /// Exports a tiny compressed `.json.gz` file and opens the share sheet (save to Google Drive / Files / WhatsApp).
  static Future<BackupResult> exportToFile({bool ar = true}) async {
    final bundle = await buildBundle();
    final raw = utf8.encode(jsonEncode(bundle));
    final compressed = gzip.encode(raw);
    final dir = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now().toIso8601String().sliceSafe(10);
    final filePath = p.join(dir.path, 'sajjil_backup_$stamp.json.gz');
    await File(filePath).writeAsBytes(compressed, flush: true);

    await Share.shareXFiles(
      [XFile(filePath)],
      text: ar
          ? 'نسخة احتياطية مضغوطة لتطبيق سجّل (${formatBytes(compressed.length)})'
          : 'Sajjil backup (${formatBytes(compressed.length)})',
    );
    final counts = Map<String, int>.from((bundle['counts'] as Map).map((k, v) => MapEntry('$k', (v as num).toInt())));
    return BackupResult(
      ok: true,
      bytes: compressed.length,
      counts: counts,
      message: ar
          ? 'تم تجهيز النسخة (${formatBytes(compressed.length)}) — احفظها على Google Drive أو ملفات الجهاز.'
          : 'Backup ready (${formatBytes(compressed.length)}).',
    );
  }

  /// Uploads a snapshot to Supabase `public.archives` scoped strictly to the signed-in doctor.
  static Future<BackupResult> saveToCloud({String label = '', bool ar = true}) async {
    if (!SupabaseService.isSignedIn) {
      return BackupResult(
        ok: false,
        message: ar ? 'سجّل دخول الأول عشان ترفع نسخة على السحابة.' : 'Sign in first.',
      );
    }
    final bundle = await buildBundle();
    final res = await SupabaseService.saveDoctorCloudBackup(label: label, payload: bundle);
    if (res == null || res['ok'] != true) {
      final err = '${res?['error'] ?? ''}';
      return BackupResult(
        ok: false,
        message: err == 'too_large'
            ? (ar ? 'حجم النسخة أكبر من الحد السحابي (5 MB) — نزّلها كملف محلي على Drive.' : 'Backup too large for cloud.')
            : (ar ? 'تعذّر الحفظ على السحابة — تأكد من الإنترنت.' : 'Cloud upload failed.'),
      );
    }
    final bytes = (res['bytes'] as num?)?.toInt() ?? 0;
    final counts = Map<String, int>.from((bundle['counts'] as Map).map((k, v) => MapEntry('$k', (v as num).toInt())));
    return BackupResult(
      ok: true,
      bytes: bytes,
      counts: counts,
      message: ar
          ? 'تم حفظ النسخة الاحتياطية على السحابة بنجاح ✓ (${formatBytes(bytes)})'
          : 'Cloud backup saved (${formatBytes(bytes)}) ✓',
    );
  }

  /// Opens file picker and restores a `.json.gz`, `.gz`, or `.json` backup safely.
  static Future<BackupResult> restoreFromFile({bool ar = true}) async {
    final pick = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (pick == null || pick.files.isEmpty) {
      return BackupResult(ok: false, message: ar ? 'تم إلغاء الاختيار.' : 'Cancelled.');
    }
    final file = pick.files.first;
    final bytes = file.bytes ?? (file.path != null ? await File(file.path!).readAsBytes() : null);
    if (bytes == null || bytes.isEmpty) {
      return BackupResult(ok: false, message: ar ? 'الملف فاضي أو غير قابل للقراءة.' : 'Empty or unreadable file.');
    }
    try {
      String text;
      final isGzip = bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B;
      if (isGzip || file.name.toLowerCase().endsWith('.gz')) {
        text = utf8.decode(gzip.decode(bytes));
      } else {
        text = utf8.decode(bytes);
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map) throw const FormatException('Not a JSON object');
      return await restoreBundle(Map<String, dynamic>.from(decoded), ar: ar);
    } catch (e) {
      return BackupResult(
        ok: false,
        message: ar ? 'الملف مش نسخة احتياطية صالحة لتطبيق سجّل.' : 'Invalid Sajjil backup file: $e',
      );
    }
  }

  /// Restores a cloud snapshot by ID from `public.archives`.
  static Future<BackupResult> restoreFromCloud(String backupId, {bool ar = true}) async {
    final row = await SupabaseService.getDoctorCloudBackup(backupId);
    final payload = row?['payload'];
    if (payload is! Map) {
      return BackupResult(
        ok: false,
        message: ar ? 'تعذّر تحميل النسخة من السحابة — تأكد من الإنترنت.' : 'Failed to load backup.',
      );
    }
    return restoreBundle(Map<String, dynamic>.from(payload), ar: ar);
  }

  /// Merges ANY supported backup format into local SQLite inside one atomic transaction.
  static Future<BackupResult> restoreBundle(Map<String, dynamic> bundle, {bool ar = true}) async {
    final isSajjilV2 = bundle['app'] == 'sajjil_backup' && bundle['data'] is Map;
    final isAdminExport = bundle['subjects'] is List && bundle['exported_at'] != null;

    if (!isSajjilV2 && !isAdminExport) {
      return BackupResult(
        ok: false,
        message: ar ? 'صيغة النسخة الاحتياطية غير مدعومة.' : 'Unsupported backup format.',
      );
    }

    int restUnis = 0, restSubs = 0, restStu = 0, restSess = 0, restAtt = 0, restAdj = 0, restSec = 0;

    await LocalDb.db.transaction((txn) async {
      if (isSajjilV2) {
        final d = Map<String, dynamic>.from(bundle['data'] as Map);

        if (d['kv'] is Map) {
          final kv = Map<String, dynamic>.from(d['kv'] as Map);
          for (final e in kv.entries) {
            await txn.insert('kv', {'k': e.key, 'v': '${e.value}'}, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
        Future<int> putAll(String table, dynamic rows, Set<String> cols) async {
          if (rows is! List) return 0;
          int n = 0;
          for (final raw in rows) {
            if (raw is! Map) continue;
            final filtered = <String, Object?>{};
            for (final c in cols) {
              if (raw.containsKey(c)) filtered[c] = raw[c];
            }
            if (filtered.isEmpty) continue;
            await txn.insert(table, filtered, conflictAlgorithm: ConflictAlgorithm.replace);
            n++;
          }
          return n;
        }

        restUnis = await putAll('universities', d['universities'], {'id', 'name', 'updated_at', 'deleted'});
        restSubs = await putAll('subjects', d['subjects'], {'id', 'university_id', 'name', 'code', 'updated_at', 'deleted'});
        restSec = await putAll('sections', d['sections'], {
          'id', 'subject_id', 'name', 'kind', 'day_of_week', 'start_time', 'end_time', 'room', 'guest_policy', 'updated_at', 'deleted',
        });
        restStu = await putAll('students', d['students'], {
          'subject_id', 'student_id', 'name', 'bound_device_tag', 'home_section_id', 'updated_at', 'deleted',
        });
        restSess = await putAll('sessions', d['sessions'], {
          'id', 'subject_id', 'code', 'secret', 'started_at', 'note', 'mode', 'max_hops', 'window_hours',
          'parent_session_id', 'round_number', 'confirm_policy', 'section_id', 'week_number', 'updated_at', 'deleted',
        });
        restAtt = await putAll('attendance', d['attendance'], {
          'session_id', 'student_id', 'marked_at', 'method', 'device_tag', 'guest_from_section_id', 'updated_at',
        });
        restAdj = await putAll('adjustments', d['adjustments'], {
          'id', 'subject_id', 'student_id', 'points', 'reason', 'created_at', 'updated_at', 'deleted',
        });
        await txn.execute('''
          CREATE TABLE IF NOT EXISTS student_notes (
            id TEXT PRIMARY KEY,
            student_id TEXT NOT NULL,
            subject_id TEXT NOT NULL DEFAULT '',
            text TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
        await putAll('student_notes', d['student_notes'], {'id', 'student_id', 'subject_id', 'text', 'created_at'});
        await txn.execute('''
          CREATE TABLE IF NOT EXISTS ai_messages (
            id TEXT PRIMARY KEY,
            from_user INTEGER NOT NULL,
            text TEXT NOT NULL,
            credits_used INTEGER,
            created_at INTEGER NOT NULL
          )
        ''');
        await putAll('ai_messages', d['ai_messages'], {'id', 'from_user', 'text', 'credits_used', 'created_at'});
      } else {
        // Admin export (`admin_export_doctor_bundle`) compatibility!
        final now = DateTime.now().millisecondsSinceEpoch;
        const fallbackUniId = 'restored-default-uni';
        await txn.insert(
          'universities',
          {'id': fallbackUniId, 'name': ar ? 'الجامعة المستعادة' : 'Restored University', 'updated_at': now, 'deleted': 0},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        restUnis = 1;
        for (final s in (bundle['subjects'] as List? ?? [])) {
          if (s is! Map) continue;
          await txn.insert(
            'subjects',
            {
              'id': '${s['id']}',
              'university_id': fallbackUniId,
              'name': '${s['name'] ?? 'مادة'}',
              'code': '${s['code'] ?? ''}',
              'updated_at': now,
              'deleted': (s['deleted'] == true) ? 1 : 0,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          restSubs++;
        }
        for (final e in (bundle['enrollments'] as List? ?? [])) {
          if (e is! Map) continue;
          await txn.insert(
            'students',
            {
              'subject_id': '${e['subject_id']}',
              'student_id': '${e['student_id']}',
              'name': '${e['name'] ?? e['student_id']}',
              'bound_device_tag': '',
              'home_section_id': '',
              'updated_at': now,
              'deleted': (e['deleted'] == true) ? 1 : 0,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          restStu++;
        }
        for (final ss in (bundle['sessions'] as List? ?? [])) {
          if (ss is! Map) continue;
          final ms = DateTime.tryParse('${ss['started_at'] ?? ''}')?.millisecondsSinceEpoch ?? now;
          await txn.insert(
            'sessions',
            {
              'id': '${ss['id']}',
              'subject_id': '${ss['subject_id']}',
              'code': '${ss['code'] ?? ''}',
              'secret': '${ss['secret'] ?? ''}',
              'started_at': ms,
              'note': '${ss['note'] ?? ''}',
              'mode': '${ss['mode'] ?? 'br'}',
              'max_hops': (ss['max_hops'] as num?)?.toInt() ?? 2,
              'window_hours': (ss['proof_window_hours'] as num?)?.toInt() ?? 12,
              'parent_session_id': '',
              'round_number': 1,
              'confirm_policy': '',
              'section_id': '',
              'week_number': 1,
              'updated_at': now,
              'deleted': (ss['deleted'] == true) ? 1 : 0,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          restSess++;
        }
        for (final a in (bundle['attendance'] as List? ?? [])) {
          if (a is! Map) continue;
          final ms = DateTime.tryParse('${a['marked_at'] ?? ''}')?.millisecondsSinceEpoch ?? now;
          await txn.insert(
            'attendance',
            {
              'session_id': '${a['session_id']}',
              'student_id': '${a['student_id']}',
              'marked_at': ms,
              'method': '${a['method'] ?? 'direct'}',
              'device_tag': '${a['device_tag'] ?? ''}',
              'guest_from_section_id': '',
              'updated_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          restAtt++;
        }
        for (final ad in (bundle['adjustments'] as List? ?? [])) {
          if (ad is! Map) continue;
          await txn.insert(
            'adjustments',
            {
              'id': '${ad['id']}',
              'subject_id': '${ad['subject_id']}',
              'student_id': '${ad['student_id']}',
              'points': (ad['points'] as num?)?.toInt() ?? 0,
              'reason': '${ad['reason'] ?? ''}',
              'created_at': now,
              'updated_at': now,
              'deleted': (ad['deleted'] == true) ? 1 : 0,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          restAdj++;
        }
      }
    });

    return BackupResult(
      ok: true,
      counts: {
        'universities': restUnis,
        'subjects': restSubs,
        'sections': restSec,
        'students': restStu,
        'sessions': restSess,
        'attendance': restAtt,
        'adjustments': restAdj,
      },
      message: ar
          ? 'تمت الاستعادة بنجاح ✓ ($restSubs مواد • $restStu طالب • $restSess محاضرة • $restAtt حضور)'
          : 'Restored ✓ ($restSubs subjects • $restStu students • $restSess lectures)',
    );
  }
}

extension _SliceSafe on String {
  String sliceSafe(int n) => length <= n ? this : substring(0, n);
}
