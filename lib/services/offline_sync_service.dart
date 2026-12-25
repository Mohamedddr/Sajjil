import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

import '../core/i18n.dart';
import '../data/local_db.dart';
import 'supabase_service.dart';

/// Two-Way Offline Sync & Background Reminder Engine for Sajjil:
///
///   1. STUDENT OFFLINE -> ONLINE:
///      - Captures BR proof offline -> saves in `proof_queue` (`pending`)
///      - Schedules local reminder notifications at 6h / 12h / 24h / 48h
///      - Registers Workmanager one-off task (runs automatically once internet returns,
///        EVEN IF THE APP IS CLOSED!)
///      - Uploads via `submit_proof_anywhere`:
///          * If doctor already synced -> `confirmed` (instant notification!)
///          * If doctor was ALSO offline -> `queued_waiting_doctor` (stays alive 14 days!)
///
///   2. DOCTOR OFFLINE -> ONLINE:
///      - Doctor starts BR lecture with ZERO internet -> queued in `offline_sessions` table
///      - Every 45s (and on app resume), tries `sync_offline_session` RPC
///      - Postgres retroactively matches ALL waiting student proofs via HMAC-SHA256,
///        inserts attendance, AND notifies both sides!
///
///   3. STORAGE HYGIENE:
///      - Purges sent proofs older than 30 days locally so phone storage stays tiny.
@pragma('vm:entry-point')
void sajjilBgDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      await LocalDb.init();
      await SupabaseService.init();

      if (task == 'sajjil_sync_proofs') {
        final sent = await OfflineSyncService.flushStudentProofs();
        if (sent > 0) await OfflineSyncService.notifyProofSent(sent);
        final left = await OfflineSyncService.pendingProofCount();
        return left == 0;
      }
      if (task == 'sajjil_sync_doctor') {
        final synced = await OfflineSyncService.flushDoctorOfflineSessions();
        if (synced > 0) await OfflineSyncService.notifyDoctorMatched(synced);
        return true;
      }
      return true;
    } catch (_) {
      return false;
    }
  });
}

class OfflineSyncService {
  static final FlutterLocalNotificationsPlugin _notif = FlutterLocalNotificationsPlugin();
  static bool _notifReady = false;
  static bool _bgReady = false;
  static bool _flushingStudent = false;
  static bool _flushingDoctor = false;
  static Timer? _autoTimer;

  static const List<int> _reminderHours = [6, 12, 24, 48];

  static Future<void> init() async {
    await ensureLocalTables();
    await _initNotifications();
    await _initBackground();
    startForegroundAutoSync();
  }

  static Future<void> ensureLocalTables() async {
    await LocalDb.db.execute('''
      CREATE TABLE IF NOT EXISTS offline_sessions (
        local_session_id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL,
        remote_subject_id TEXT NOT NULL DEFAULT '',
        code TEXT NOT NULL,
        secret TEXT NOT NULL,
        started_at INTEGER NOT NULL,
        ended_at INTEGER NOT NULL DEFAULT 0,
        max_hops INTEGER NOT NULL DEFAULT 2,
        window_hours INTEGER NOT NULL DEFAULT 12,
        synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await LocalDbSignalV2.ensureV2Tables();
  }

  static Future<void> _initNotifications() async {
    if (_notifReady || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      tzdata.initializeTimeZones();
      await _notif.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      _notifReady = true;
    } catch (_) {}
  }

  static Future<void> askNotificationPermission() async {
    await _initNotifications();
    if (!_notifReady) return;
    try {
      await _notif
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      await _notif
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } catch (_) {}
  }

  static Future<void> _initBackground() async {
    if (_bgReady || !Platform.isAndroid) return;
    try {
      await Workmanager().initialize(sajjilBgDispatcher);
      _bgReady = true;
    } catch (_) {}
  }

  static void startForegroundAutoSync() {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(seconds: 45), (_) async {
      await flushStudentProofs();
      await flushDoctorOfflineSessions();
    });
  }

  static Future<void> scheduleProofReminders(String code, int windowHours) async {
    await askNotificationPermission();
    if (!_notifReady) return;
    final base = (int.tryParse(code) ?? 1000) * 10;
    final ar = appLang.value == 'ar';
    for (var i = 0; i < _reminderHours.length; i++) {
      final h = _reminderHours[i];
      if (h > windowHours) continue;
      try {
        await _notif.zonedSchedule(
          base + i,
          ar ? 'تذكير تسجيل الحضور' : 'Attendance Reminder',
          ar
              ? 'افتح الإنترنت عشان إثبات المحاضرة ($code) يوصل للدكتور تلقائيًا!'
              : 'Connect to the internet so proof ($code) reaches your professor!',
          tz.TZDateTime.now(tz.local).add(Duration(hours: h)),
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'sajjil_proofs',
              'Attendance Sync',
              importance: Importance.high,
              priority: Priority.high,
            ),
            iOS: DarwinNotificationDetails(),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        );
      } catch (_) {}
    }
  }

  static Future<void> cancelProofReminders(String code) async {
    if (!_notifReady) return;
    final base = (int.tryParse(code) ?? 1000) * 10;
    for (var i = 0; i < _reminderHours.length; i++) {
      try {
        await _notif.cancel(base + i);
      } catch (_) {}
    }
  }

  static Future<void> notifyProofSent(int count) async {
    await _initNotifications();
    if (!_notifReady) return;
    final ar = appLang.value == 'ar';
    try {
      await _notif.show(
        901,
        ar ? 'تم إرسال إثبات حضورك ✓' : 'Attendance proof sent ✓',
        ar ? 'وصلت $count إثباتات للسيرفر بنجاح.' : '$count proof(s) synced safely.',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'sajjil_proofs',
            'Attendance Sync',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
      );
    } catch (_) {}
  }

  static Future<void> notifyDoctorMatched(int matchedTotal) async {
    await _initNotifications();
    if (!_notifReady) return;
    final ar = appLang.value == 'ar';
    try {
      await _notif.show(
        902,
        ar ? 'تمت مزامنة محاضرتك الأوفلاين ✓' : 'Offline lecture synced ✓',
        ar ? 'تم ربط $matchedTotal طالب كان عندهم الإثبات!' : 'Matched $matchedTotal waiting student proof(s)!',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'sajjil_proofs',
            'Attendance Sync',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
      );
    } catch (_) {}
  }

  /// Fires a crisp local phone notification for student updates (new bonus/minus, grade, lecture alert, excuse reply!).
  static Future<void> notifyStudentUpdate({
    required String title,
    required String body,
    int notifId = 950,
  }) async {
    await _initNotifications();
    if (!_notifReady) return;
    try {
      await _notif.show(
        notifId,
        title.trim(),
        body.trim(),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'sajjil_student_alerts',
            'Student Alerts',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
      );
    } catch (_) {}
  }

  /// Schedules a real local notification reminder on the doctor's phone (used by AI Pro `schedule_reminder`!).
  static Future<bool> scheduleCustomReminder({
    required String title,
    required String body,
    required int delayMinutes,
  }) async {
    await askNotificationPermission();
    if (!_notifReady) return false;
    final mins = delayMinutes.clamp(1, 60 * 24 * 30);
    final id = 2000 + (DateTime.now().millisecondsSinceEpoch % 50000);
    try {
      await _notif.zonedSchedule(
        id,
        title.trim(),
        body.trim(),
        tz.TZDateTime.now(tz.local).add(Duration(minutes: mins)),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'sajjil_reminders',
            'Doctor Reminders',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> scheduleBgProofUpload() async {
    if (!Platform.isAndroid || !_bgReady) return;
    try {
      await Workmanager().registerOneOffTask(
        'sajjil_sync_proofs',
        'sajjil_sync_proofs',
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.replace,
      );
    } catch (_) {}
  }

  static Future<void> scheduleBgDoctorSync() async {
    if (!Platform.isAndroid || !_bgReady) return;
    try {
      await Workmanager().registerOneOffTask(
        'sajjil_sync_doctor',
        'sajjil_sync_doctor',
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.replace,
      );
    } catch (_) {}
  }

  static Future<int> pendingProofCount() async {
    await ensureLocalTables();
    final rows = await LocalDb.db.query(
      'proof_queue',
      where: "status IN ('pending','waiting_doctor')",
    );
    return rows.length;
  }

  static Future<int> unsyncedDoctorSessionCount() async {
    await ensureLocalTables();
    final rows = await LocalDb.db.query('offline_sessions', where: 'synced = 0');
    return rows.length;
  }

  /// Flushes every queued student BR proof to Supabase.
  /// Returns number of newly confirmed proofs!
  static Future<int> flushStudentProofs() async {
    if (_flushingStudent) return 0;
    _flushingStudent = true;
    int confirmedNow = 0;
    try {
      await ensureLocalTables();
      final rows = await LocalDb.db.query(
        'proof_queue',
        where: "status IN ('pending','waiting_doctor')",
      );
      if (rows.isEmpty) return 0;
      final name = (await LocalDb.getKv('stu_name')) ?? '';
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      for (final r in rows) {
        final code = r['lecture_code'] as String;
        final sid = r['student_id'] as String;
        final tag = (r['device_tag'] as String?) ?? '';
        final hop = (r['hop'] as int?) ?? 0;
        final slot = (r['slot'] as int?) ?? 0;
        final token = r['token'] as String;
        final capturedAt = (r['captured_at'] as int?) ?? nowMs;

        // Expire proofs older than 14 days cleanly so DB stays lean
        if (nowMs - capturedAt > 14 * 86400 * 1000) {
          await LocalDb.db.update('proof_queue', {'status': 'expired'}, where: 'id = ?', whereArgs: [r['id']]);
          continue;
        }

        final res = await SupabaseService.submitProofAnywhere(
          lectureCode: code,
          studentId: sid,
          studentName: name,
          slot: slot,
          token: token,
          hop: hop,
          deviceTag: tag,
        );
        if (res == null) continue;
        final state = res['state'] as String?;
        if (state == 'confirmed') {
          await LocalDb.db.update('proof_queue', {'status': 'sent'}, where: 'id = ?', whereArgs: [r['id']]);
          await cancelProofReminders(code);
          confirmedNow++;
        } else if (state == 'queued_waiting_doctor') {
          await LocalDb.db.update('proof_queue', {'status': 'waiting_doctor'}, where: 'id = ?', whereArgs: [r['id']]);
        } else if (state == 'rejected') {
          final reason = '${res['reason'] ?? ''}'.trim();
          await LocalDb.db.update(
            'proof_queue',
            {'status': 'rejected', 'reject_reason': reason},
            where: 'id = ?',
            whereArgs: [r['id']],
          );
          await cancelProofReminders(code);
        }
      }

      // Local storage hygiene: remove confirmed proofs older than 30 days
      await LocalDb.db.delete(
        'proof_queue',
        where: "status IN ('sent','rejected','expired') AND captured_at < ?",
        whereArgs: [nowMs - 30 * 86400 * 1000],
      );
    } catch (_) {
    } finally {
      _flushingStudent = false;
    }
    return confirmedNow;
  }

  /// Queues a doctor's offline BR session so it syncs & matches waiting student proofs automatically!
  static Future<void> queueDoctorOfflineSession({
    required String localSessionId,
    required String subjectId,
    required String code,
    required String secret,
    required int startedAt,
    required int maxHops,
    required int windowHours,
    String remoteSubjectId = '',
  }) async {
    await ensureLocalTables();
    await LocalDb.db.insert(
      'offline_sessions',
      {
        'local_session_id': localSessionId,
        'subject_id': subjectId,
        'remote_subject_id': remoteSubjectId,
        'code': code,
        'secret': secret,
        'started_at': startedAt,
        'ended_at': 0,
        'max_hops': maxHops,
        'window_hours': windowHours,
        'synced': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await scheduleBgDoctorSync();
  }

  static Future<void> markDoctorSessionEnded(String localSessionId) async {
    await ensureLocalTables();
    await LocalDb.db.update(
      'offline_sessions',
      {'ended_at': DateTime.now().millisecondsSinceEpoch},
      where: 'local_session_id = ?',
      whereArgs: [localSessionId],
    );
    await flushDoctorOfflineSessions();
  }

  /// Flushes every unsynced doctor offline BR session -> Postgres matches ALL waiting student proofs!
  static Future<int> flushDoctorOfflineSessions() async {
    if (_flushingDoctor || !SupabaseService.isSignedIn) return 0;
    _flushingDoctor = true;
    int totalMatched = 0;
    try {
      await ensureLocalTables();
      final rows = await LocalDb.db.query('offline_sessions', where: 'synced = 0');
      for (final r in rows) {
        final localSessionId = (r['local_session_id'] as String?) ?? '';
        final subjectId = (r['subject_id'] as String?) ?? '';
        final remoteSubId = (r['remote_subject_id'] as String?) ?? '';
        final effectiveSubjectId = remoteSubId.isNotEmpty ? remoteSubId : subjectId;
        if (localSessionId.isEmpty || effectiveSubjectId.isEmpty) continue;

        String subjectName = '';
        String subjectCode = '';
        try {
          final sRows = await LocalDb.db.query(
            'subjects',
            columns: ['name', 'code'],
            where: 'id = ?',
            whereArgs: [effectiveSubjectId],
            limit: 1,
          );
          if (sRows.isNotEmpty) {
            subjectName = (sRows.first['name'] as String?) ?? '';
            subjectCode = (sRows.first['code'] as String?) ?? '';
          }
        } catch (_) {}

        final startedMs = (r['started_at'] as int?) ?? DateTime.now().millisecondsSinceEpoch;
        final endedMs = (r['ended_at'] as int?) ?? 0;
        final res = await SupabaseService.upsertLiveSession(
          sessionId: localSessionId,
          subjectId: effectiveSubjectId,
          subjectName: subjectName.isNotEmpty ? subjectName : 'مادة',
          subjectCode: subjectCode,
          code: r['code'] as String,
          secret: r['secret'] as String,
          startedAt: DateTime.fromMillisecondsSinceEpoch(startedMs),
          endedAt: endedMs > 0 ? DateTime.fromMillisecondsSinceEpoch(endedMs) : null,
          maxHops: (r['max_hops'] as int?) ?? 2,
          windowHours: (r['window_hours'] as int?) ?? 12,
          liveActive: endedMs == 0,
        );
        if (res != null && res['ok'] == true) {
          totalMatched += (res['matched_proofs'] as int?) ?? 0;
          await LocalDb.db.update(
            'offline_sessions',
            {'synced': 1},
            where: 'local_session_id = ?',
            whereArgs: [localSessionId],
          );
        }
      }
    } catch (_) {
    } finally {
      _flushingDoctor = false;
    }
    return totalMatched;
  }
}
