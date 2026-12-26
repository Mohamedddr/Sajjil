import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/signal_v2.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/ad_service.dart';
import '../../services/ble_service.dart';
import '../../services/offline_sync_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/ad_banner_dialog.dart';
import '../../widgets/live_widgets.dart';
import '../profile/profile_page.dart';
import '../settings/settings_page.dart';
import '../shared/surveys_pages.dart';
import 'courses_catalog_page.dart';
import 'student_alerts_page.dart';
import 'student_bonus_page.dart';
import 'student_grades_page.dart';

class StudentHomePage extends StatefulWidget {
  final VoidCallback onSwitchRole;
  const StudentHomePage({super.key, required this.onSwitchRole});

  @override
  State<StudentHomePage> createState() => _StudentHomePageState();
}

class _StudentHomePageState extends State<StudentHomePage> {
  int _tab = 0;
  String _name = '';
  String _studentId = '';
  String _deviceId = '';
  bool _loaded = false;

  // Smart single-code check-in state (auto-detects AT vs BR from code!)
  bool _active = false;
  bool _relaying = false;
  bool _locWarn = false;
  LectureMode _activeMode = LectureMode.unknown;
  DetectedCode _detected = const DetectedCode(
    mode: LectureMode.unknown,
    normalizedCode: '',
    maxHops: 0,
    isValid: false,
  );
  int _secondsLeft = 0;
  int _tick = 0;
  int _capturedHop = -1;
  int _capturedHours = 12;
  String _statusBanner = '';
  Color _statusColor = SajjilTheme.emerald;
  int _pendingProofs = 0;

  // 2-second relay grace buffer (prefers direct hop==0 over relayed hop>0!)
  bool _committed = false;
  int _candHop = 99;
  int _candAcc = 0;
  int _candSlot = 0;
  String _candToken = '';
  int _candRssi = -99;
  Timer? _candTimer;

  Timer? _countdownTimer;
  Timer? _relayStopTimer;
  Timer? _queueRefreshTimer;
  final _codeCtrl = TextEditingController();

  List<StudentCourse> _courses = [];
  List<StudentHistoryItem> _history = [];
  List<StudentExcuse> _excuses = [];
  List<Map<String, dynamic>> _remoteExcuses = [];
  List<Map<String, Object?>> _proofQueue = [];
  int _unreadAlerts = 0;
  bool _syncingProofs = false;
  bool _syncingSubjects = false;
  bool _didAutoSync = false;

  @override
  void initState() {
    super.initState();
    _codeCtrl.addListener(_onCodeChanged);
    _init();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _relayStopTimer?.cancel();
    _queueRefreshTimer?.cancel();
    _candTimer?.cancel();
    _codeCtrl.dispose();
    BleService.stopBroadcast();
    BleService.stopScan();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  void _syncQueueRefreshLoop() {
    if (_pendingProofs > 0) {
      _queueRefreshTimer ??= Timer.periodic(const Duration(seconds: 12), (_) async {
        if (!mounted) return;
        final proofs = await LocalDbSignalV2.getProofQueue();
        final pending = proofs.where((r) => r['status'] == 'pending' || r['status'] == 'waiting_doctor').length;
        if (mounted && (pending != _pendingProofs || proofs.length != _proofQueue.length)) {
          setState(() {
            _proofQueue = proofs;
            _pendingProofs = pending;
          });
        }
        if (pending == 0) {
          _queueRefreshTimer?.cancel();
          _queueRefreshTimer = null;
        }
      });
    } else {
      _queueRefreshTimer?.cancel();
      _queueRefreshTimer = null;
    }
  }

  void _onCodeChanged() {
    final normalized = normalizeDigits(_codeCtrl.text).replaceAll(RegExp(r'\D'), '');
    final d = SignalV2.detectFromCode(normalized);
    if (d.mode != _detected.mode ||
        d.isValid != _detected.isValid ||
        d.maxHops != _detected.maxHops ||
        d.normalizedCode != _detected.normalizedCode) {
      setState(() => _detected = d);
    }
  }

  Future<void> _init() async {
    final name = await LocalDb.getKv('stu_name') ?? '';
    final sid = await LocalDb.getKv('stu_id') ?? '';
    final dev = await LocalDb.getOrCreateDeviceId();
    final courses = await LocalDb.getStudentCourses();
    final history = await LocalDb.getStudentHistory();
    final excuses = await LocalDb.getExcuses();
    final proofs = await LocalDbSignalV2.getProofQueue();
    final sigV2Pref = await LocalDb.getKv('sig_v2');
    if (sigV2Pref != null) BleService.sigV2Enabled = sigV2Pref == '1';

    if (mounted) {
      setState(() {
        _name = name;
        _studentId = sid;
        _deviceId = dev;
        _courses = courses;
        _history = history;
        _excuses = excuses;
        _proofQueue = proofs;
        _pendingProofs = proofs.where((r) => r['status'] == 'pending' || r['status'] == 'waiting_doctor').length;
        _loaded = true;
      });
      _syncQueueRefreshLoop();
    }

    if (!_didAutoSync && sid.isNotEmpty) {
      _didAutoSync = true;
      // Silently link subjects enrolled by University ID + check new Bonus/Grade/Lecture alerts + ad!
      _syncEnrolledSubjects(silent: true);
      _refreshAlerts(notifyPhone: true);
      _maybeShowGentleAd();
    }
  }

  Future<void> _refreshAlerts({bool notifyPhone = false}) async {
    if (_studentId.length < 4) return;
    try {
      final res = await StudentAlertsEngine.check(studentId: _studentId, notifyPhone: notifyPhone);
      final rex = await SupabaseService.fetchStudentMyExcuses(_studentId);
      if (mounted) {
        setState(() {
          _unreadAlerts = res.unreadCount;
          _remoteExcuses = rex;
        });
      }
    } catch (_) {}
  }

  Future<void> _maybeShowGentleAd() async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (!mounted || _active || _relaying) return;
      final ad = await AdService.fetchReadyAd();
      if (ad == null || !mounted || _active || _relaying) return;
      await showNonIntrusiveAd(context, ad);
    } catch (_) {}
  }

  Future<int> _syncEnrolledSubjects({bool silent = false}) async {
    if (_syncingSubjects || _studentId.length < 4) return 0;
    if (!silent && mounted) setState(() => _syncingSubjects = true);
    int added = 0;
    try {
      final rows = await SupabaseService.fetchStudentEnrolledSubjects(_studentId);
      if (rows.isNotEmpty) {
        final existing = await LocalDb.getStudentCourses();
        final existingKeys = <String>{
          for (final c in existing) c.hall.trim().toUpperCase(),
          for (final c in existing) c.name.trim().toLowerCase(),
        };
        for (final r in rows) {
          final subName = '${r['subject_name'] ?? ''}'.trim();
          final shareCode = '${r['share_code'] ?? r['subject_code'] ?? ''}'.trim();
          if (subName.isEmpty) continue;
          if (existingKeys.contains(shareCode.toUpperCase()) ||
              existingKeys.contains(subName.toLowerCase())) {
            continue;
          }
          await LocalDb.addStudentCourse(subName, shareCode, -1, -1);
          existingKeys.add(shareCode.toUpperCase());
          existingKeys.add(subName.toLowerCase());
          added++;
        }
        if (added > 0 && mounted) {
          final fresh = await LocalDb.getStudentCourses();
          setState(() => _courses = fresh);
        }
      }
      if (!silent && mounted) {
        final ar = appLang.value == 'ar';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              added > 0
                  ? (ar ? 'تمت إضافة $added مواد مربوطة برقمك الجامعي ✓' : 'Added $added linked course(s) ✓')
                  : (ar ? 'كل موادك المربوطة برقمك الجامعي محدّثة بالفعل ✓' : 'All linked courses up to date ✓'),
            ),
          ),
        );
      }
    } catch (_) {
    } finally {
      if (!silent && mounted) setState(() => _syncingSubjects = false);
    }
    return added;
  }

  Future<void> _syncProofsNow() async {
    final ar = appLang.value == 'ar';
    if (_syncingProofs) return;
    HapticFeedback.lightImpact();
    setState(() => _syncingProofs = true);
    try {
      final confirmed = await OfflineSyncService.flushStudentProofs();
      await _init();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              confirmed > 0
                  ? (ar ? 'تم تأكيد $confirmed إثبات على السيرفر ✓' : '$confirmed proof(s) confirmed ✓')
                  : (_pendingProofs > 0
                      ? (ar ? 'لسه في $_pendingProofs إثبات مستني النت أو اتصال الدكتور.' : '$_pendingProofs proof(s) still waiting.')
                      : (ar ? 'كل إثباتاتك متزامنة تمامًا ✓' : 'All proofs synced ✓')),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncingProofs = false);
    }
  }

  Future<bool> _saveProfile(String name, String id) async {
    final cleanName = name.trim();
    final cleanId = id.trim();
    final deviceTag = await LocalDb.getOrCreateDeviceId();
    final lockRes = await SupabaseService.registerStudentDevice(
      studentId: cleanId,
      deviceTag: deviceTag,
    );
    if (lockRes != null && lockRes['ok'] != true) {
      if (mounted) {
        final ar = appLang.value == 'ar';
        final msg = SupabaseService.friendlyProofRejectReason(
          '${lockRes['reason'] ?? ''}',
          ar: ar,
        );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: SajjilTheme.crimson,
            content: Text(msg),
          ),
        );
      }
      return false;
    }
    await LocalDb.setKv('stu_name', cleanName);
    await LocalDb.setKv('stu_id', cleanId);
    await _init();
    return true;
  }

  Future<void> _stopAll() async {
    _countdownTimer?.cancel();
    _relayStopTimer?.cancel();
    _candTimer?.cancel();
    _candTimer = null;
    await BleService.stopBroadcast();
    await BleService.stopScan();
    await WakelockPlus.disable().catchError((_) {});
    if (mounted) {
      setState(() {
        _active = false;
        _relaying = false;
        _secondsLeft = 0;
        _tick = 0;
      });
    }
  }

  Future<void> _toggleSmartCheckIn() async {
    HapticFeedback.mediumImpact();
    if (_active || _relaying) {
      await _stopAll();
      return;
    }

    final ar = appLang.value == 'ar';
    final raw = normalizeDigits(_codeCtrl.text).trim();
    final detected = SignalV2.detectFromCode(raw);

    if (!detected.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ar
                ? 'اكتب كود المحاضرة: 4 أرقام (1000–4999) لبث الطالب أو 5 أرقام (30000–89999) لبث الدكتور'
                : 'Enter 4-digit AT (1000–4999) or 5-digit BR (30000–89999) code',
          ),
        ),
      );
      return;
    }

    final ready = await BleService.ensureBluetoothReady(autoTurnOn: true);
    if (!ready.ok) {
      if (!mounted) return;
      if (ready.permanentlyDenied) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(ar ? 'مطلوب إذن البلوتوث' : 'Bluetooth permission'),
            content: Text(ready.message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  BleService.openSettings();
                },
                child: Text(ar ? 'افتح الإعدادات' : 'Open Settings'),
              ),
            ],
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ready.message)));
      }
      return;
    }

    await WakelockPlus.enable().catchError((_) {});

    if (detected.mode == LectureMode.at) {
      // === MODE 1: AT (Student -> Doctor offline broadcast, 4 digits 1000..4999) ===
      await BleService.startStudentBroadcast(
        code: detected.normalizedCode,
        studentId: _studentId,
        deviceId: _deviceId,
      );
      await LocalDb.addStudentHistory('AT Lecture', detected.normalizedCode, 'at');
      await _init();

      setState(() {
        _active = true;
        _locWarn = false;
        _activeMode = LectureMode.at;
        _tick = 0;
        _secondsLeft = SignalV2.studentBroadcastMinutes * 60;
        _statusColor = SajjilTheme.emerald;
        _statusBanner = ar
            ? 'شغّال بث حضورك للدكتور (أوفلاين) — خلّي الشاشة مفتوحة'
            : 'Broadcasting your ID to the professor offline — keep screen open';
      });

      // 30s auto-refresh + 5s watchdog (battle-tested trick from mawgood-merged-main!)
      _countdownTimer?.cancel();
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
        if (!mounted) {
          t.cancel();
          return;
        }
        _tick++;
        _secondsLeft--;
        if (_tick % 30 == 0 && _secondsLeft > 0) {
          try {
            await BleService.startStudentBroadcast(
              code: detected.normalizedCode,
              studentId: _studentId,
              deviceId: _deviceId,
            );
          } catch (_) {}
        } else if (_tick % 5 == 0 && _secondsLeft > 0) {
          if (!await BleService.isAdvertising()) {
            try {
              await BleService.startStudentBroadcast(
                code: detected.normalizedCode,
                studentId: _studentId,
                deviceId: _deviceId,
              );
            } catch (_) {}
          }
        }
        if (_secondsLeft <= 0) {
          t.cancel();
          await _stopAll();
        } else if (mounted) {
          setState(() {});
        }
      });
    } else {
      // === MODE 2: BR (Doctor -> Students rotating 12s signal, 5 digits 30000..89999) ===
      final locOff = await BleService.isLocationServiceOff();
      _committed = false;
      _candHop = 99;
      _candAcc = 0;
      _candSlot = 0;
      _candToken = '';
      _candTimer?.cancel();
      _candTimer = null;

      setState(() {
        _active = true;
        _locWarn = locOff;
        _activeMode = LectureMode.br;
        _capturedHop = -1;
        _tick = 0;
        _secondsLeft = 300;
        _statusColor = SajjilTheme.cobaltSky;
        _statusBanner = ar
            ? 'جاري التقاط إشارة الدكتور للكود ${detected.normalizedCode}...'
            : 'Listening for professor signal (${detected.normalizedCode})...';
      });

      await BleService.startStudentBrScan(
        targetCode: detected.normalizedCode,
        onBrSignal: (code, hop, accIndex, tokenHex8, rssi) {
          if (_committed) return;
          if (hop < _candHop) {
            _candHop = hop;
            _candAcc = accIndex;
            _candSlot = SignalV2.currentSlot();
            _candToken = tokenHex8;
            _candRssi = rssi;
          }
          if (hop == 0) {
            // Direct signal from doctor — commit immediately!
            _commitBrProof(detected);
          } else {
            // Relayed signal — wait 2 seconds in case direct hop==0 arrives!
            _candTimer ??= Timer(const Duration(seconds: 2), () => _commitBrProof(detected));
          }
        },
      );

      // 20s scan auto-restart watchdog (prevents Android BLE throttling!)
      _countdownTimer?.cancel();
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
        if (!mounted) {
          t.cancel();
          return;
        }
        _tick++;
        _secondsLeft--;
        if (_active && !_committed && _tick % 20 == 0) {
          await BleService.restartRawScan();
        }
        if (_secondsLeft <= 0) {
          t.cancel();
          await _stopAll();
        } else if (mounted) {
          setState(() {});
        }
      });
    }
  }

  Future<void> _commitBrProof(DetectedCode detected) async {
    if (_committed || _candToken.isEmpty || !mounted) return;
    _committed = true;
    _candTimer?.cancel();
    _candTimer = null;
    _countdownTimer?.cancel();

    final ar = appLang.value == 'ar';
    final hop = _candHop;
    final accHours = SignalV2.hoursForAccIndex(_candAcc);
    final tag = SajjilSecurity.shortDeviceTag(_deviceId);

    HapticFeedback.heavyImpact();
    await LocalDbSignalV2.enqueueProof(
      lectureCode: detected.normalizedCode,
      studentId: _studentId,
      deviceTag: tag,
      hop: hop,
      slot: _candSlot,
      token: _candToken,
      windowHours: accHours,
    );
    await LocalDb.addStudentHistory(
      'BR Lecture',
      detected.normalizedCode,
      hop == 0 ? 'direct' : 'relay',
    );
    await BleService.stopScan();

    final maxHops = detected.maxHops;
    if (hop < maxHops) {
      setState(() {
        _active = false;
        _relaying = true;
        _capturedHop = hop;
        _capturedHours = accHours;
        _secondsLeft = SignalV2.relayDurationSeconds;
        _statusColor = SajjilTheme.emerald;
        _statusBanner = ar
            ? 'لقطنا إشارة المحاضرة (قفزة $hop • $_candRssi dBm)!\nبنعيد بثّها لزمايلك 60 ثانية. افتح النت خلال $accHours ساعة عشان تتبعت تلقائياً.'
            : 'Captured (hop $hop • $_candRssi dBm)! Relaying 60s for classmates. Connect within ${accHours}h.';
      });
      await BleService.startBrBroadcast(
        code: detected.normalizedCode,
        hop: hop + 1,
        accIndex: _candAcc,
        tokenHex8: _candToken,
        power: BlePowerLevel.low,
      );
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        if (_secondsLeft <= 1) {
          t.cancel();
        } else {
          setState(() => _secondsLeft--);
        }
      });
      _relayStopTimer?.cancel();
      _relayStopTimer = Timer(const Duration(seconds: SignalV2.relayDurationSeconds), () async {
        await BleService.stopBroadcast();
        await WakelockPlus.disable().catchError((_) {});
        if (mounted) {
          setState(() {
            _relaying = false;
            _secondsLeft = 0;
            _statusColor = SajjilTheme.amber;
            _statusBanner = tr('proof_offline').replaceAll('{h}', '$accHours');
          });
        }
      });
    } else {
      await WakelockPlus.disable().catchError((_) {});
      setState(() {
        _active = false;
        _relaying = false;
        _capturedHop = hop;
        _capturedHours = accHours;
        _secondsLeft = 0;
        _statusColor = SajjilTheme.emerald;
        _statusBanner = '${tr('proof_captured')}\n${tr('proof_offline').replaceAll('{h}', '$accHours')}';
      });
    }
    await _init();
    // Schedule 6/12/24/48h local reminders + Workmanager background upload (works even if closed!)
    await OfflineSyncService.scheduleProofReminders(detected.normalizedCode, accHours);
    await OfflineSyncService.scheduleBgProofUpload();
    // Try uploading immediately to live Sajjil Supabase!
    final uploadRes = await SupabaseService.submitProofAnywhere(
      lectureCode: detected.normalizedCode,
      studentId: _studentId,
      studentName: _name,
      slot: _candSlot,
      token: _candToken,
      hop: hop,
      deviceTag: tag,
    );
    if (uploadRes != null && mounted) {
      final state = '${uploadRes['state'] ?? ''}';
      if (uploadRes['ok'] == true && state == 'confirmed') {
        await OfflineSyncService.cancelProofReminders(detected.normalizedCode);
        await LocalDb.db.update(
          'proof_queue',
          {'status': 'sent', 'reject_reason': ''},
          where: 'lecture_code = ? AND slot = ?',
          whereArgs: [detected.normalizedCode, _candSlot],
        );
        setState(() {
          _statusColor = SajjilTheme.emerald;
          _statusBanner = tr('proof_confirmed');
        });
        await _init();
      } else if (uploadRes['ok'] == true && state == 'queued_waiting_doctor') {
        await LocalDb.db.update(
          'proof_queue',
          {'status': 'waiting_doctor', 'reject_reason': ''},
          where: 'lecture_code = ? AND slot = ?',
          whereArgs: [detected.normalizedCode, _candSlot],
        );
        setState(() {
          _statusColor = SajjilTheme.amber;
          _statusBanner = tr('proof_wait_doc');
        });
        await _init();
      } else if (state == 'rejected') {
        final reasonCode = '${uploadRes['reason'] ?? ''}';
        await OfflineSyncService.cancelProofReminders(detected.normalizedCode);
        await LocalDb.db.update(
          'proof_queue',
          {'status': 'rejected', 'reject_reason': reasonCode},
          where: 'lecture_code = ? AND slot = ?',
          whereArgs: [detected.normalizedCode, _candSlot],
        );
        final msg = SupabaseService.friendlyProofRejectReason(
          reasonCode,
          ar: appLang.value == 'ar',
        );
        setState(() {
          _statusColor = SajjilTheme.crimson;
          _statusBanner = msg;
        });
        await _init();
      }
    }
  }

  Future<void> _openQrScanner() async {
    HapticFeedback.lightImpact();
    final res = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(builder: (_) => const LiveQrScannerPage()),
    );
    if (res == null || !mounted) return;
    final ar = appLang.value == 'ar';

    if (res['app'] == 'sajjil_sub') {
      final subName = (res['name'] as String?) ?? 'Subject';
      final shareCode = (res['code'] as String?) ?? '';
      await LocalDb.addStudentCourse(subName, shareCode, -1, -1);
      final joined = shareCode.isNotEmpty
          ? await SupabaseService.joinSubjectByShareCode(
              shareCode: shareCode,
              studentId: _studentId,
              studentName: _name,
            )
          : null;
      await _init();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              joined != null && joined['ok'] == true
                  ? (ar ? 'تم الانضمام لمادة "$subName" على السيرفر ✓' : 'Joined "$subName" live ✓')
                  : (ar ? 'تمت إضافة مادة "$subName" لجدولك محليًا!' : 'Added "$subName" locally!'),
            ),
          ),
        );
      }
      return;
    }

    final qCode = (res['code'] as String?) ?? '----';
    final qSub = (res['sub'] as String?) ?? 'Lecture';
    final bslot = (res['bslot'] as num?)?.toInt() ?? 0;
    final btok = '${res['btok'] ?? ''}'.trim();
    await LocalDb.addStudentHistory(qSub, qCode, 'qr');

    // Upload QR attendance directly to Supabase (or queue offline if no internet!)
    String qrMsg = tr('qr_verified');
    Color qrColor = SajjilTheme.emerald;
    if (bslot > 0 && btok.length >= 8 && RegExp(r'^\d{4,5}$').hasMatch(qCode)) {
      final tag = SajjilSecurity.shortDeviceTag(_deviceId);
      await LocalDbSignalV2.enqueueProof(
        lectureCode: qCode,
        studentId: _studentId,
        deviceTag: tag,
        hop: 0,
        slot: bslot,
        token: btok,
        windowHours: 24,
      );
      final up = await SupabaseService.submitProofAnywhere(
        lectureCode: qCode,
        studentId: _studentId,
        studentName: _name,
        slot: bslot,
        token: btok,
        hop: 0,
        deviceTag: tag,
      );
      if (up != null && up['ok'] == true) {
        final st = '${up['state'] ?? ''}';
        if (st == 'confirmed') {
          await LocalDb.db.update(
            'proof_queue',
            {'status': 'sent', 'reject_reason': ''},
            where: 'lecture_code = ? AND slot = ?',
            whereArgs: [qCode, bslot],
          );
          qrMsg = ar ? 'تم تأكيد حضورك بالـ QR عند الدكتور فورًا ✓ ($qCode)' : 'QR confirmed live ✓ ($qCode)';
        } else if (st == 'queued_waiting_doctor') {
          await LocalDb.db.update(
            'proof_queue',
            {'status': 'waiting_doctor', 'reject_reason': ''},
            where: 'lecture_code = ? AND slot = ?',
            whereArgs: [qCode, bslot],
          );
          qrColor = SajjilTheme.cobaltSky;
          qrMsg = ar ? 'اتسجّل الـ QR على السيرفر وبانتظار اتصال الدكتور ($qCode)' : 'QR queued waiting for professor';
        }
      } else if (up != null && '${up['state'] ?? ''}' == 'rejected') {
        final reasonCode = '${up['reason'] ?? ''}';
        await LocalDb.db.update(
          'proof_queue',
          {'status': 'rejected', 'reject_reason': reasonCode},
          where: 'lecture_code = ? AND slot = ?',
          whereArgs: [qCode, bslot],
        );
        qrColor = SajjilTheme.crimson;
        qrMsg = SupabaseService.friendlyProofRejectReason(reasonCode, ar: ar);
      } else {
        await OfflineSyncService.scheduleBgProofUpload();
        qrColor = SajjilTheme.amber;
        qrMsg = ar ? 'اتحفظ الـ QR محليًا وهيتبعت تلقائيًا أول ما النت يرجع ($qCode)' : 'QR saved offline — will sync automatically';
      }
    }

    await _init();
    if (mounted) {
      setState(() {
        _statusColor = qrColor;
        _statusBanner = qrMsg;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(qrMsg)));
    }
  }

  Future<void> _openEditInfoPage() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _EditInfoCooldownPage(
          currentName: _name,
          currentId: _studentId,
          onSave: _saveProfile,
        ),
      ),
    );
  }

  String _formatTimer(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_name.isEmpty || _studentId.isEmpty) {
      return _StudentRegistrationView(onSave: _saveProfile);
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: SajjilTheme.emerald.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.radar_rounded, color: SajjilTheme.emerald, size: 19),
            ),
            const SizedBox(width: 9),
            Text(tr('app_name'), style: const TextStyle(fontWeight: FontWeight.w900)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: appLang.value == 'ar' ? 'التنبيهات والإشعارات' : 'Notifications',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => StudentAlertsPage(studentId: _studentId)),
              );
              await _refreshAlerts(notifyPhone: false);
            },
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.notifications_none_rounded),
                if (_unreadAlerts > 0)
                  Positioned(
                    top: -4,
                    right: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: SajjilTheme.crimson,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        _unreadAlerts > 9 ? '9+' : '$_unreadAlerts',
                        style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: tr('change_info'),
            onPressed: _openEditInfoPage,
            icon: const Icon(Icons.badge_outlined),
          ),
          IconButton(
            tooltip: tr('settings'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => SettingsPage(onSwitchRole: widget.onSwitchRole)),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(icon: const Icon(Icons.radar_rounded), label: tr('app_name')),
          NavigationDestination(icon: const Icon(Icons.calendar_month_rounded), label: tr('my_subjects')),
          NavigationDestination(icon: const Icon(Icons.history_rounded), label: tr('history')),
          NavigationDestination(icon: const Icon(Icons.mail_outline_rounded), label: tr('excuses')),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          _buildCheckInTab(),
          _buildCoursesTab(),
          _buildHistoryTab(),
          _buildExcusesTab(),
        ],
      ),
    );
  }

  Widget _buildCheckInTab() {
    final ar = appLang.value == 'ar';
    final isRunning = _active || _relaying;

    final String detectedHint;
    final Color detectedColor;
    if (!_detected.isValid) {
      detectedHint = ar
          ? 'اكتب الكود (4 أرقام أو 5 أرقام) — التطبيق بيفهم الطريقة تلقائياً'
          : 'Enter 4- or 5-digit code — mode auto-detected';
      detectedColor = Theme.of(context).colorScheme.onSurfaceVariant;
    } else if (_detected.mode == LectureMode.at) {
      detectedHint = ar
          ? 'وضع AT: بث من موبايلك للدكتور (أوفلاين)'
          : 'AT mode: your phone broadcasts to professor';
      detectedColor = SajjilTheme.emerald;
    } else {
      final hopTxt = _detected.maxHops >= 9
          ? (ar ? 'بلا حد' : 'unlimited')
          : (_detected.maxHops == 0
              ? (ar ? 'مباشر' : 'direct')
              : (ar ? 'حتى ${_detected.maxHops} قفزات' : 'up to ${_detected.maxHops} hops'));
      detectedHint = ar
          ? 'وضع BR: التقاط بث الدكتور ($hopTxt)'
          : 'BR mode: listen for professor ($hopTxt)';
      detectedColor = SajjilTheme.cobaltSky;
    }

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        // 1. Curved Header Backdrop + Clean Student Identity Card
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              height: 46,
              decoration: const BoxDecoration(
                color: SajjilTheme.slate,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(99),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(builder: (_) => ProfilePage(role: 'student', onSwitchRole: widget.onSwitchRole)),
                            ),
                            child: Stack(
                              children: [
                                CircleAvatar(
                                  radius: 24,
                                  backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                                  child: const Icon(Icons.school_rounded, color: SajjilTheme.emerald, size: 24),
                                ),
                                Positioned(
                                  bottom: 0,
                                  right: 0,
                                  child: Container(
                                    width: 11,
                                    height: 11,
                                    decoration: BoxDecoration(
                                      color: _pendingProofs > 0 ? SajjilTheme.amber : SajjilTheme.emerald,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Theme.of(context).cardColor, width: 2),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: InkWell(
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => ProfilePage(role: 'student', onSwitchRole: widget.onSwitchRole)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                                  const SizedBox(height: 2),
                                  Text(
                                    ar ? '$_studentId • ${_courses.length} مواد' : '$_studentId • ${_courses.length} courses',
                                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: (_pendingProofs > 0 ? SajjilTheme.amber : SajjilTheme.emerald).withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              _pendingProofs > 0 ? '$_pendingProofs ${ar ? "معلّق" : "queued"}' : (ar ? 'جاهز' : 'Ready'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: _pendingProofs > 0 ? SajjilTheme.amber : SajjilTheme.emerald,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_pendingProofs > 0) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: SajjilTheme.amber.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.cloud_upload_rounded, color: SajjilTheme.amber, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  ar ? '$_pendingProofs إثبات بانتظار المزامنة' : '$_pendingProofs proof(s) waiting',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                ),
                              ),
                              SizedBox(
                                height: 32,
                                child: TextButton(
                                  onPressed: _syncingProofs ? null : _syncProofsNow,
                                  child: Text(_syncingProofs ? '...' : (ar ? 'إرسال الآن' : 'Send')),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),

        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 2. Clean Quick Shortcuts Section
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 46,
                              child: FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: SajjilTheme.amber.withValues(alpha: 0.14),
                                  foregroundColor: SajjilTheme.amber,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => StudentBonusPage(studentId: _studentId)),
                                ),
                                icon: const Icon(Icons.stars_rounded, size: 18),
                                label: Text(ar ? 'البونص والماينص' : 'Bonus', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SizedBox(
                              height: 46,
                              child: FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: SajjilTheme.violet.withValues(alpha: 0.14),
                                  foregroundColor: SajjilTheme.violet,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => StudentSurveysPage(studentId: _studentId)),
                                ),
                                icon: const Icon(Icons.poll_rounded, size: 18),
                                label: Text(ar ? 'الاستبيانات' : 'Surveys', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.14),
                            foregroundColor: SajjilTheme.emerald,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => StudentGradesPage(studentId: _studentId)),
                          ),
                          icon: const Icon(Icons.lock_outline_rounded, size: 18),
                          label: Text(
                            ar ? 'درجاتي الخاصة وإشعارات المحاضرات' : 'My Private Grades & Alerts',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const HardwareStatusBar(showCamera: true),
              if (_locWarn) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: SajjilTheme.amber.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: SajjilTheme.amber),
                  ),
                  child: Text(
                    ar
                        ? 'ملاحظة: شغّل الموقع (GPS) على موبايلك لو البلوتوث مش لاقط إشارة الدكتور.'
                        : 'Tip: turn on Location (GPS) if BLE scanning finds no signal.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: SajjilTheme.amber, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
              const SizedBox(height: 12),

              // 3. Focused Check-In Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: LivePulseRadar(
                          active: isRunning,
                          color: _relaying
                              ? SajjilTheme.emerald
                              : (_activeMode == LectureMode.br ? SajjilTheme.cobaltSky : SajjilTheme.mint),
                          icon: _relaying
                              ? Icons.wifi_tethering_rounded
                              : (_detected.mode == LectureMode.br
                                  ? Icons.cell_tower_rounded
                                  : Icons.bluetooth_searching_rounded),
                          size: isRunning ? 136 : 98,
                          badge: isRunning ? _formatTimer(_secondsLeft) : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _codeCtrl,
                        enabled: !isRunning,
                        keyboardType: TextInputType.number,
                        maxLength: 5,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 10),
                        decoration: InputDecoration(
                          labelText: ar ? 'كود المحاضرة' : 'Lecture Code',
                          hintText: '• • • • •',
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: detectedColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: detectedColor.withValues(alpha: 0.4)),
                        ),
                        child: Text(
                          detectedHint,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: detectedColor),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 52,
                        child: FilledButton.icon(
                          onPressed: _toggleSmartCheckIn,
                          style: FilledButton.styleFrom(
                            backgroundColor: isRunning ? SajjilTheme.crimson : SajjilTheme.cobaltDeep,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: Icon(isRunning ? Icons.stop_rounded : Icons.bolt_rounded, size: 22),
                          label: Text(
                            isRunning ? tr('stop') : (ar ? 'سجّل حضوري بالبلوتوث' : 'Check in via Bluetooth'),
                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: _openQrScanner,
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
                          label: Text(tr('scan_qr'), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                      if (_statusBanner.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: _statusColor.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _statusColor.withValues(alpha: 0.45)),
                          ),
                          child: Column(
                            children: [
                              Text(
                                _statusBanner,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontWeight: FontWeight.w700, color: _statusColor, height: 1.4),
                              ),
                              if (_detected.normalizedCode.length >= 4) ...[
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  onPressed: () async {
                                    final c = TextEditingController();
                                    final txt = await showDialog<String>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: Text(ar ? 'معلومة عن المحاضرة (اختياري)' : 'Quick lecture note (optional)'),
                                        content: TextField(
                                          controller: c,
                                          maxLength: 280,
                                          maxLines: 3,
                                          decoration: InputDecoration(
                                            hintText: ar ? 'اكتب للغايبين المحاضرة اتكلمت عن إيه...' : 'What did today\'s lecture cover?',
                                          ),
                                        ),
                                        actions: [
                                          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
                                          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(ar ? 'إرسال' : 'Share')),
                                        ],
                                      ),
                                    );
                                    if (txt == null || txt.trim().length < 2) return;
                                    final ok = await SupabaseService.submitLectureNote(
                                      lectureCode: _detected.normalizedCode,
                                      studentId: _studentId,
                                      body: txt.trim(),
                                    );
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            ok
                                                ? (ar ? 'شكرًا! معلومتك وصلت بأمان (بعد الفلترة التلقائية) ✓' : 'Shared safely ✓')
                                                : (ar ? 'تعذّر الإرسال الآن' : 'Could not send'),
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                  icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                                  label: Text(ar ? 'شارك معلومة عن المحاضرة للغايبين' : 'Share quick lecture info'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (_capturedHop >= 0) ...[
                        const SizedBox(height: 6),
                        Text(
                          ar
                              ? 'تم حفظ إشارة الحضور بنجاح • مهلة الرفع: $_capturedHours ساعة'
                              : 'Check-in saved • upload window: ${_capturedHours}h',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatCourseTime(int minutes, bool ar) {
    if (minutes < 0 || minutes >= 24 * 60) return '';
    final h24 = minutes ~/ 60;
    final m = (minutes % 60).toString().padLeft(2, '0');
    final isPm = h24 >= 12;
    final h12 = (h24 % 12 == 0) ? 12 : (h24 % 12);
    return '$h12:$m ${isPm ? (ar ? "م" : "PM") : (ar ? "ص" : "AM")}';
  }

  Future<void> _showManualCourseDialog({StudentCourse? existing}) async {
    final ar = appLang.value == 'ar';
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final hallCtrl = TextEditingController(text: existing?.hall ?? '');
    int day = existing != null && existing.day >= 0 && existing.day <= 6 ? existing.day : 0;
    int minutes = existing?.minutes ?? -1;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(existing == null ? (ar ? 'إضافة مادة يدويًا' : 'Add Subject Manually') : (ar ? 'تعديل المادة' : 'Edit Subject')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: InputDecoration(labelText: tr('subject_name')),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: hallCtrl,
                  decoration: InputDecoration(labelText: ar ? 'القاعة / المدرج أو الكود (اختياري)' : 'Hall / Room or Code (optional)'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  initialValue: day,
                  decoration: InputDecoration(labelText: tr('day')),
                  items: List.generate(7, (i) => DropdownMenuItem(value: i, child: Text(tr('d$i')))),
                  onChanged: (v) => setD(() => day = v ?? 0),
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.schedule_rounded, color: SajjilTheme.cobaltSky),
                  title: Text(ar ? 'وقت المحاضرة' : 'Lecture Time', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    minutes >= 0 ? _formatCourseTime(minutes, ar) : (ar ? 'غير محدد (اضغط للاختيار)' : 'Not set (tap to pick)'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: minutes >= 0
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () => setD(() => minutes = -1),
                        )
                      : null,
                  onTap: () async {
                    final initial = minutes >= 0
                        ? TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60)
                        : const TimeOfDay(hour: 9, minute: 0);
                    final picked = await showTimePicker(context: ctx, initialTime: initial);
                    if (picked != null) {
                      setD(() => minutes = picked.hour * 60 + picked.minute);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: SajjilTheme.emeraldDark, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('save')),
            ),
          ],
        ),
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      if (existing == null) {
        await LocalDb.addStudentCourse(nameCtrl.text, hallCtrl.text, day, minutes);
      } else {
        await LocalDb.updateStudentCourse(existing.id, nameCtrl.text, hallCtrl.text, day, minutes);
      }
      await _init();
    }
  }

  Widget _buildCoursesTab() {
    final ar = appLang.value == 'ar';
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showManualCourseDialog(),
        backgroundColor: SajjilTheme.emeraldDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(ar ? 'إضافة مادة يدويًا' : 'Add Subject'),
      ),
      body: RefreshIndicator(
        onRefresh: () => _syncEnrolledSubjects(silent: false),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: SajjilTheme.cobalt.withValues(alpha: 0.14),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0x2838BDF8),
                  child: Icon(Icons.explore_rounded, color: SajjilTheme.cobaltSky),
                ),
                title: Text(
                  ar ? 'استكشف الكورسات والتدريب' : 'Explore Courses & Training',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: Text(
                  ar
                      ? 'ابحث عن كورس سايبر سيكيورتي، برمجة، ذكاء اصطناعي أو لغات'
                      : 'Browse Cyber Security, Coding, AI & partner courses',
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15, color: SajjilTheme.cobaltSky),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const CoursesCatalogPage()),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0x222DD4BF),
                  child: Icon(Icons.badge_rounded, color: SajjilTheme.mint),
                ),
                title: Text(
                  ar ? 'الربط التلقائي بالرقم الجامعي' : 'Auto-link by University ID',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: Text(
                  ar
                      ? 'أي مادة يضيفك فيها الدكتور بالرقم $_studentId بتظهر هنا تلقائيًا'
                      : 'Courses where a professor enrolled $_studentId appear here automatically',
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: FilledButton.tonal(
                  onPressed: _syncingSubjects ? null : () => _syncEnrolledSubjects(silent: false),
                  child: Text(_syncingSubjects ? '...' : (ar ? 'تحديث' : 'Sync')),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    ar ? 'موادي وجدولي (${_courses.length})' : 'My Subjects (${_courses.length})',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showManualCourseDialog(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(ar ? 'مادة يدوية' : 'Add manually'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_courses.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Text(tr('no_subjects'), textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: () => _showManualCourseDialog(),
                        icon: const Icon(Icons.add_rounded),
                        label: Text(ar ? 'إضافة مادة يدويًا' : 'Add subject manually'),
                      ),
                    ],
                  ),
                ),
              )
            else
              ..._courses.map((c) {
                final dayTxt = c.day >= 0 && c.day <= 6 ? tr('d${c.day}') : '';
                final timeTxt = _formatCourseTime(c.minutes, ar);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      onTap: () => _showManualCourseDialog(existing: c),
                      leading: const CircleAvatar(
                        backgroundColor: Color(0x1E10B981),
                        child: Icon(Icons.menu_book_rounded, color: SajjilTheme.emerald),
                      ),
                      title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(
                        [
                          dayTxt,
                          if (timeTxt.isNotEmpty) timeTxt,
                          if (c.hall.isNotEmpty) '${ar ? "القاعة/الكود:" : "Hall/Code:"} ${c.hall}',
                        ].where((e) => e.isNotEmpty).join(' • '),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: ar ? 'تعديل' : 'Edit',
                            icon: const Icon(Icons.edit_outlined, color: SajjilTheme.cobaltSky, size: 20),
                            onPressed: () => _showManualCourseDialog(existing: c),
                          ),
                          IconButton(
                            tooltip: tr('delete'),
                            icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson, size: 20),
                            onPressed: () async {
                              await LocalDb.deleteStudentCourse(c.id);
                              await _init();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            const SizedBox(height: 60),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryTab() {
    final ar = appLang.value == 'ar';
    if (_history.isEmpty && _proofQueue.isEmpty) return Center(child: Text(tr('no_history')));
    return RefreshIndicator(
      onRefresh: _syncProofsNow,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_proofQueue.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  ar ? 'حالة إثباتات البث (BR)' : 'BR Proof Status',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
                TextButton.icon(
                  onPressed: _syncingProofs ? null : _syncProofsNow,
                  icon: const Icon(Icons.sync_rounded, size: 17),
                  label: Text(ar ? 'تحديث / إرسال' : 'Sync'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ..._proofQueue.take(12).map((p) {
              final st = (p['status'] as String?) ?? 'pending';
              final code = (p['lecture_code'] as String?) ?? '';
              final win = (p['window_hours'] as int?) ?? 12;
              final cap = (p['captured_at'] as int?) ?? 0;
              final hop = (p['hop'] as int?) ?? 0;
              final rejectReason = (p['reject_reason'] as String?) ?? '';

              String label;
              Color color;
              IconData icon;
              switch (st) {
                case 'sent':
                  label = ar ? 'وصل وتأكد ✓' : 'Confirmed ✓';
                  color = SajjilTheme.emerald;
                  icon = Icons.verified_rounded;
                  break;
                case 'waiting_doctor':
                  label = ar ? 'في السيرفر — بانتظار الدكتور' : 'Waiting for professor';
                  color = SajjilTheme.cobaltSky;
                  icon = Icons.cloud_queue_rounded;
                  break;
                case 'rejected':
                  label = ar ? 'مرفوض' : 'Rejected';
                  color = SajjilTheme.crimson;
                  icon = Icons.cancel_rounded;
                  break;
                case 'expired':
                  label = ar ? 'انتهت المهلة' : 'Expired';
                  color = Colors.grey;
                  icon = Icons.schedule_rounded;
                  break;
                default:
                  label = ar ? 'محفوظ محليًا — بانتظار النت' : 'Saved offline';
                  color = SajjilTheme.amber;
                  icon = Icons.cloud_off_rounded;
              }
              final baseSub =
                  '${fmtDateTime(cap)} • ${ar ? "قفزة $hop" : "hop $hop"} • ${ar ? "مهلة $win س" : "${win}h window"}';
              final reasonText = st == 'rejected'
                  ? SupabaseService.friendlyProofRejectReason(rejectReason, ar: ar)
                  : '';
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: color.withValues(alpha: 0.16),
                      child: Icon(icon, color: color, size: 20),
                    ),
                    title: Text('${ar ? "محاضرة" : "Lecture"} $code • $label', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: color)),
                    subtitle: Text(
                      reasonText.isNotEmpty ? '$baseSub\n$reasonText' : baseSub,
                      style: TextStyle(
                        fontSize: 12,
                        color: st == 'rejected' ? SajjilTheme.crimson : null,
                      ),
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 14),
          ],
          if (_history.isNotEmpty) ...[
            Text(tr('history'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            ..._history.map((h) {
              final isQr = h.method == 'qr';
              final isRelay = h.method == 'relay';
              final color = isQr ? SajjilTheme.cobaltSky : (isRelay ? SajjilTheme.amber : SajjilTheme.mint);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    leading: Icon(
                      isQr ? Icons.qr_code_2_rounded : (isRelay ? Icons.wifi_tethering_rounded : Icons.bluetooth_connected_rounded),
                      color: color,
                    ),
                    title: Text(h.subjectName, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${h.lectureCode} • ${fmtDateTime(h.checkedAt)} • ${h.method.toUpperCase()}'),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  String _friendlyExcuseType(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    final normalized = clean == 'sudden_birth' ? 'family_emergency' : clean;
    final key = normalized.startsWith('ex_') ? normalized : 'ex_$normalized';
    final label = tr(key);
    return label == key ? clean : label;
  }

  Widget _buildExcusesTab() {
    const excuseTypes = [
      'ex_medical',
      'ex_death',
      'ex_military',
      'ex_detention',
      'ex_travel',
      'ex_residency',
      'ex_treatment_abroad',
      'ex_official_activity',
      'ex_accident',
      'ex_family_emergency',
    ];
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final subCtrl = TextEditingController(text: _courses.isNotEmpty ? _courses.first.name : '');
          final detCtrl = TextEditingController();
          String typeKey = excuseTypes.first;
          String? pickedCourse = _courses.isNotEmpty ? _courses.first.name : null;
          DateTime absenceDate = DateTime.now();
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setD) {
                final ar = appLang.value == 'ar';
                final docHintKey = 'exd_${typeKey.replaceFirst('ex_', '')}';
                final docHint = tr(docHintKey);
                final dateStr =
                    '${absenceDate.year}-${absenceDate.month.toString().padLeft(2, '0')}-${absenceDate.day.toString().padLeft(2, '0')}';
                return AlertDialog(
                  title: Text(tr('add_excuse')),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_courses.isNotEmpty) ...[
                          DropdownButtonFormField<String>(
                            initialValue: pickedCourse,
                            decoration: InputDecoration(labelText: ar ? 'اختر المادة من جدولك' : 'Pick enrolled course'),
                            items: _courses
                                .map((c) => DropdownMenuItem(value: c.name, child: Text(c.name, overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (v) => setD(() {
                              pickedCourse = v;
                              if (v != null) subCtrl.text = v;
                            }),
                          ),
                          const SizedBox(height: 8),
                        ],
                        TextField(controller: subCtrl, decoration: InputDecoration(labelText: tr('excuse_subject'))),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: typeKey,
                          decoration: InputDecoration(labelText: ar ? 'نوع العذر' : 'Excuse type'),
                          items: excuseTypes.map((k) => DropdownMenuItem(value: k, child: Text(tr(k)))).toList(),
                          onChanged: (v) => setD(() => typeKey = v ?? excuseTypes.first),
                        ),
                        if (docHint != docHintKey) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: SajjilTheme.cobaltSky.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              ar ? '📄 المستند المطلوب: $docHint' : '📄 Required document: $docHint',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SajjilTheme.cobaltSky),
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: absenceDate,
                              firstDate: DateTime.now().subtract(const Duration(days: 60)),
                              lastDate: DateTime.now().add(const Duration(days: 7)),
                            );
                            if (picked != null) setD(() => absenceDate = picked);
                          },
                          icon: const Icon(Icons.calendar_today_rounded, size: 17),
                          label: Text(ar ? 'تاريخ الغياب: $dateStr' : 'Absence date: $dateStr'),
                        ),
                        const SizedBox(height: 8),
                        TextField(controller: detCtrl, maxLines: 3, decoration: InputDecoration(labelText: tr('excuse_note'))),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
                  ],
                );
              },
            ),
          );
          if (ok == true && subCtrl.text.trim().isNotEmpty && detCtrl.text.trim().isNotEmpty) {
            final ar = appLang.value == 'ar';
            final dateStr =
                '${absenceDate.year}-${absenceDate.month.toString().padLeft(2, '0')}-${absenceDate.day.toString().padLeft(2, '0')}';
            final fullDetails = '($dateStr) ${detCtrl.text.trim()}';
            await LocalDb.addExcuse(subCtrl.text, '[${tr(typeKey)}] $fullDetails');
            final matchCourse = _courses.where((c) => c.name.contains(subCtrl.text.trim()) || c.hall == subCtrl.text.trim()).firstOrNull;
            final shareCode = matchCourse?.hall.trim() ?? subCtrl.text.trim();
            final sent = await SupabaseService.submitStudentExcuse(
              shareCode: shareCode,
              studentId: _studentId,
              studentName: _name,
              excuseType: typeKey.replaceFirst('ex_', ''),
              details: fullDetails,
            );
            if (sent) {
              try {
                final latest = await LocalDb.db.query('student_excuses', orderBy: 'created_at DESC', limit: 1);
                if (latest.isNotEmpty) {
                  await LocalDb.db.update(
                    'student_excuses',
                    {'status': 'sent'},
                    where: 'id = ?',
                    whereArgs: [latest.first['id']],
                  );
                }
              } catch (_) {}
            }
            await _init();
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    sent
                        ? (ar ? 'تم إرسال العذر للدكتور مباشرة على Supabase ✓' : 'Excuse sent to professor ✓')
                        : (ar ? 'اتحفظ العذر محليًا (انضم للمادة بالـ QR للإرسال المباشر)' : 'Saved locally'),
                  ),
                ),
              );
            }
          }
        },
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('add_excuse')),
      ),
      body: (_excuses.isEmpty && _remoteExcuses.isEmpty)
          ? Center(child: Text(tr('no_excuses')))
          : RefreshIndicator(
              onRefresh: () => _refreshAlerts(notifyPhone: false),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_remoteExcuses.isNotEmpty) ...[
                    Text(appLang.value == 'ar' ? 'ردود الدكاترة على الأعذار' : 'Doctor Decisions',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    ..._remoteExcuses.map((rx) {
                      final ar = appLang.value == 'ar';
                      final st = '${rx['status'] ?? 'pending'}';
                      final reply = '${rx['reply'] ?? ''}'.trim();
                      final c = st == 'approved' ? SajjilTheme.emerald : (st == 'rejected' ? SajjilTheme.crimson : SajjilTheme.amber);
                      final lbl = st == 'approved' ? (ar ? 'مقبول ✓' : 'Approved ✓') : (st == 'rejected' ? (ar ? 'مرفوض' : 'Rejected') : (ar ? 'قيد المراجعة' : 'Pending'));
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          title: Row(
                            children: [
                              Expanded(child: Text('${rx['subject_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800))),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
                                child: Text(lbl, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: c)),
                              ),
                            ],
                          ),
                          subtitle: Text('[${_friendlyExcuseType('${rx['excuse_type'] ?? ''}')}] ${rx['details'] ?? ''}${reply.isNotEmpty ? "\n${ar ? "رد الدكتور:" : "Reply:"} $reply" : ""}'),
                        ),
                      );
                    }),
                    const SizedBox(height: 14),
                  ],
                  if (_excuses.isNotEmpty) ...[
                    Text(appLang.value == 'ar' ? 'الأعذار المرسلة من جهازك' : 'Sent from this device',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    ..._excuses.map((ex) {
                      final ar = appLang.value == 'ar';
                      final isSent = ex.status == 'sent';
                      final chipColor = isSent ? SajjilTheme.emerald : SajjilTheme.amber;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          title: Row(
                            children: [
                              Expanded(child: Text(ex.subjectName, style: const TextStyle(fontWeight: FontWeight.w700))),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: chipColor.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
                                child: Text(
                                  isSent ? (ar ? 'اترسل ✓' : 'Sent ✓') : (ar ? 'محلي' : 'Local'),
                                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: chipColor),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(ex.details),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
    );
  }
}

/// Persistent anti-cheat Edit Info page (borrowed straight from mawgood-merged-main!):
/// Minimizing or closing the app PAUSES the 3-minute Stopwatch so students cannot bypass it.
class _EditInfoCooldownPage extends StatefulWidget {
  final String currentName;
  final String currentId;
  final Future<bool> Function(String name, String id) onSave;

  const _EditInfoCooldownPage({
    required this.currentName,
    required this.currentId,
    required this.onSave,
  });

  @override
  State<_EditInfoCooldownPage> createState() => _EditInfoCooldownPageState();
}

class _EditInfoCooldownPageState extends State<_EditInfoCooldownPage>
    with WidgetsBindingObserver {
  static const _kvKey = 'edit_rem_ms';
  late final TextEditingController _nameC;
  late final TextEditingController _idC;
  final Stopwatch _sw = Stopwatch();
  Timer? _timer;
  int _remMs = SajjilSecurity.editCooldownMs;
  int _lastMs = 0;
  int _lastSec = -1;
  bool _ready = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _nameC = TextEditingController(text: widget.currentName);
    _idC = TextEditingController(text: widget.currentId);
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  Future<void> _init() async {
    final saved = int.tryParse(await LocalDb.getKv(_kvKey) ?? '');
    var rem = saved ?? SajjilSecurity.editCooldownMs;
    if (rem < 0) rem = 0;
    if (rem > SajjilSecurity.editCooldownMs) rem = SajjilSecurity.editCooldownMs;
    if (saved == null) await LocalDb.setKv(_kvKey, '$rem');
    if (!mounted) return;
    setState(() {
      _remMs = rem;
      _ready = true;
    });
    _startTicking();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startTicking();
    } else {
      _stopTicking();
      _persist();
    }
  }

  void _accrue() {
    if (!_sw.isRunning) return;
    final now = _sw.elapsedMilliseconds;
    var d = now - _lastMs;
    _lastMs = now;
    if (d < 0) d = 0;
    if (d > 1000) d = 1000;
    _remMs -= d;
    if (_remMs < 0) _remMs = 0;
  }

  void _startTicking() {
    if (!_ready || _remMs <= 0 || _timer != null) return;
    _sw
      ..reset()
      ..start();
    _lastMs = 0;
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      _accrue();
      final sec = (_remMs / 1000).ceil();
      final finished = _remMs <= 0;
      if (finished) _stopTicking();
      if (sec != _lastSec || finished) {
        _lastSec = sec;
        _persist();
      }
      if (mounted) setState(() {});
    });
  }

  void _stopTicking() {
    _accrue();
    _timer?.cancel();
    _timer = null;
    _sw.stop();
  }

  void _persist() {
    if (_done || !_ready) return;
    LocalDb.setKv(_kvKey, '$_remMs');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTicking();
    _persist();
    _nameC.dispose();
    _idC.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final locked = _remMs > 0;
    final secs = (_remMs / 1000).ceil();
    final timeStr = '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';

    return Scaffold(
      appBar: AppBar(title: Text(tr('change_info'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    Text(
                      locked ? tr('cooldown_msg') : tr('can_save'),
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: locked ? null : SajjilTheme.emerald),
                    ),
                    if (locked) ...[
                      const SizedBox(height: 8),
                      Text(timeStr, style: const TextStyle(fontSize: 48, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: 1 - (_remMs / SajjilSecurity.editCooldownMs),
                        color: SajjilTheme.emerald,
                        minHeight: 7,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            TextField(controller: _nameC, decoration: InputDecoration(labelText: tr('name'))),
            const SizedBox(height: 12),
            TextField(
              controller: _idC,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('student_id')),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: (locked || !_ready)
                  ? null
                  : () async {
                      final cleanId = normalizeDigits(_idC.text).replaceAll(RegExp(r'\D'), '');
                      if (_nameC.text.trim().isEmpty || cleanId.length < 4 || cleanId.length > 20) return;
                      _done = true;
                      final ok = await widget.onSave(_nameC.text, cleanId);
                      if (!ok) {
                        _done = false;
                        return;
                      }
                      await LocalDb.removeKv(_kvKey);
                      if (context.mounted) Navigator.pop(context);
                    },
              child: Text(tr('save')),
            ),
            TextButton(
              onPressed: () async {
                _done = true;
                await LocalDb.removeKv(_kvKey);
                if (context.mounted) Navigator.pop(context);
              },
              child: Text(tr('cancel')),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudentRegistrationView extends StatefulWidget {
  final Future<bool> Function(String name, String id) onSave;
  const _StudentRegistrationView({required this.onSave});

  @override
  State<_StudentRegistrationView> createState() => _StudentRegistrationViewState();
}

class _StudentRegistrationViewState extends State<_StudentRegistrationView> {
  final _nameCtrl = TextEditingController();
  final _idCtrl = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _idCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(title: Text(tr('reg_title'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(tr('reg_hint'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: SajjilTheme.amber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: SajjilTheme.amber.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        ar
                            ? 'تنبيه مهم: هذا الهاتف يُربط برقمك الجامعي رسميًا (قفل جهازين لمدة 7 أيام) لمنع تسجيل الحضور بالإنابة لصديق.'
                            : 'Security notice: This phone is bound to your Student ID on the server to prevent proxy attendance.',
                        style: const TextStyle(fontSize: 12, height: 1.4),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(controller: _nameCtrl, decoration: InputDecoration(labelText: tr('name'))),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _idCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: tr('student_id'), helperText: tr('student_id_hint')),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _saving
                          ? null
                          : () async {
                              final cleanId = normalizeDigits(_idCtrl.text).replaceAll(RegExp(r'\D'), '');
                              if (_nameCtrl.text.trim().isEmpty || cleanId.length < 4 || cleanId.length > 20) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('err_id'))));
                                return;
                              }
                              setState(() => _saving = true);
                              await widget.onSave(_nameCtrl.text, cleanId);
                              if (mounted) setState(() => _saving = false);
                            },
                      child: _saving
                          ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(tr('save')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
