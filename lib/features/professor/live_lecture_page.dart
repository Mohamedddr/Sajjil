import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/signal_v2.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/ble_service.dart';
import '../../services/offline_sync_service.dart';
import '../../services/report_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/live_widgets.dart';

/// Sajjil's beloved 5-tab Live Lecture layout:
///   [1. بث BR]  [2. QR متغيّر]  [3. رادار AT]  [4. الحاضرين (n)]  [5. الغائبين (n)]
///
/// Powered by ALL battle-tested tricks from mawgood-merged-main:
///   - BR 17-byte `0xFFFF` + iOS `SigV2` 128-bit UUID CRC8 packet with embedded `accIndex`
///   - 30s advertise auto-refresh + 5s `isAdvertising` watchdog
///   - 20s scan auto-restart + 8s stale watchdog + live 10s hit counter (`_hits10`)
///   - Android GPS/Location OFF warning banner
///   - 4-level persistent TxPower (`tx_power`) updated live mid-broadcast
///   - Source tagging (`direct` / `relay` / `late` / `qr` / `manual`)
///   - Unknown student one-tap **`أضفه للمادة`** button in Alerts
///   - Confirmation Rounds modal + **"اعتماد كمحاضرة واحدة"** (`all` vs `any`)
///   - Removed-attendance blacklist so deleted students never re-appear
///   - Native Android "Turn on Bluetooth?" prompt + live pulsing radar!
class LiveLecturePage extends StatefulWidget {
  final Subject subject;
  final LectureSession session;

  const LiveLecturePage({
    super.key,
    required this.subject,
    required this.session,
  });

  @override
  State<LiveLecturePage> createState() => _LiveLecturePageState();
}

class _LiveLecturePageState extends State<LiveLecturePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  int _activeMethod = 0; // 0=BR, 1=QR, 2=AT
  Timer? _qrTimer;
  Timer? _brTimer;
  Timer? _watchTimer;
  Timer? _pullTimer;

  int _qrSecLeft = SajjilSecurity.qrWindowSeconds;
  String _qrData = '';

  // BR Broadcast state
  bool _brActive = false;
  bool _brAdvOk = true;
  int _brTick = 0;
  int _brCurWin = -1;
  int _brSecLeft = SignalV2.rotationSeconds;
  String _brToken = '';
  int _maxHops = 2;
  int _windowHours = 12;
  BlePowerLevel _txPower = BlePowerLevel.high;
  late String _brCode;
  late String _brSessionId;
  late int _brSessionStartedAt;

  // 3-Scenario Live Sync state
  String _syncState = 'signed_out'; // 'live' | 'offline' | 'connecting' | 'signed_out'
  DateTime? _lastPullAt;
  int _matchedOfflineCount = 0;
  bool _pulling = false;
  int _pullTicks = 0;
  int _lastUiSec = 0;

  // AT Radar Scan state
  bool _scanning = false;
  bool _locWarn = false;
  int _scanTick = 0;
  DateTime? _lastHitAt;
  DateTime _lastRestart = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, DateTime> _lastTs = {};
  final List<DateTime> _hits = [];
  int _hits10 = 0;
  late String _atCode;

  // Alerts, Unknown Students & Device Binding
  final List<String> _alerts = [];
  final Map<String, String> _unknownStudents = {}; // studentId -> label
  final Map<String, String> _deviceToStudent = {};

  // Data
  List<StudentRecord> _students = [];
  Map<String, SubjectSection> _sectionById = {};
  SubjectSection? _currentSection;
  final Map<String, StudentRecord> _pendingGuests = {}; // studentId -> guest awaiting TA approval
  Map<String, AttendanceEntry> _presentMap = {};
  Map<String, String> _altWeekAttendance = {}; // studentId -> alternative section name in same week
  List<LectureSession> _rounds = [];
  String _search = '';
  String _prevNote = '';
  String _sessionTitle = '';
  late final TextEditingController _noteCtrl;

  LectureSession get _effectiveSession => LectureSession(
        id: widget.session.id,
        subjectId: widget.session.subjectId,
        code: widget.session.code,
        title: _sessionTitle,
        secret: widget.session.secret,
        startedAt: widget.session.startedAt,
        note: _noteCtrl.text.trim(),
        mode: widget.session.mode,
        maxHops: widget.session.maxHops,
        windowHours: widget.session.windowHours,
        parentSessionId: widget.session.parentSessionId,
        roundNumber: widget.session.roundNumber,
        confirmPolicy: widget.session.confirmPolicy,
        sectionId: widget.session.sectionId,
        weekNumber: widget.session.weekNumber,
        updatedAt: widget.session.updatedAt,
      );

  Future<void> _renameCurrentLecture() async {
    final ar = appLang.value == 'ar';
    final ctrl = TextEditingController(text: _sessionTitle);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'تسمية المحاضرة' : 'Rename Lecture'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            labelText: ar ? 'اسم المحاضرة (اختياري)' : 'Lecture name (optional)',
            hintText: ar ? 'مثال: محاضرة 5 — مراجعة' : 'e.g. Lecture 5 — Review',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
        ],
      ),
    );
    if (ok == true) {
      await LocalDb.updateSessionTitle(widget.session.id, ctrl.text);
      if (mounted) {
        setState(() => _sessionTitle = ctrl.text.trim());
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _brCode = widget.session.mode == 'br' ? widget.session.code : SignalV2.generateBrCode(maxHops: widget.session.maxHops);
    _brSessionId = widget.session.id;
    _brSessionStartedAt = widget.session.startedAt;
    _atCode = widget.session.mode == 'at' ? widget.session.code : SignalV2.generateAtCode();
    _maxHops = widget.session.maxHops;
    _windowHours = widget.session.windowHours;

    // Ultra-clean 3-tab layout: [التحضير (BR|QR|AT)] | [الحاضرين (n)] | [الغائبين (n)]
    // Present & Absent are literally 1 tap / 1 swipe away from broadcast!
    _activeMethod = widget.session.mode == 'at' ? 2 : 0;
    _tabs = TabController(
      length: 3,
      initialIndex: 0,
      vsync: this,
    );
    _sessionTitle = widget.session.title;
    _noteCtrl = TextEditingController(text: widget.session.note);

    LocalDb.getKv('tx_power').then((v) {
      final n = int.tryParse(v ?? '');
      if (n != null && n >= 0 && n <= 3 && mounted) {
        setState(() => _txPower = BlePowerLevel.values[n]);
      }
    });

    _refreshQr();
    _qrTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = SajjilSecurity.secondsLeftInSlot();
      if (left >= _qrSecLeft || _qrData.isEmpty) _refreshQr();
      final ago = _lastPullAt == null ? 0 : DateTime.now().difference(_lastPullAt!).inSeconds;
      if (mounted) {
        setState(() {
          _qrSecLeft = left;
          _lastUiSec = ago;
        });
      }
    });

    _syncState = SupabaseService.isSignedIn ? 'connecting' : 'signed_out';
    LocalDb.getPreviousLectureNote(widget.subject.id, widget.session.id).then((n) {
      if (mounted && n.isNotEmpty) setState(() => _prevNote = n);
    });
    _reloadData().then((_) {
      if (widget.session.mode == 'br' && SupabaseService.isSignedIn && mounted) {
        _pullLiveProofsOnce();
        _startPullLoop();
      }
    });
    WakelockPlus.enable().catchError((_) {});
  }

  @override
  void dispose() {
    _qrTimer?.cancel();
    _brTimer?.cancel();
    _watchTimer?.cancel();
    _pullTimer?.cancel();
    _tabs.dispose();
    _noteCtrl.dispose();
    BleService.stopScan();
    BleService.stopBroadcast();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  void _refreshQr() {
    final qrCode = widget.session.mode == 'br' ? _brCode : widget.session.code;
    _qrData = SajjilSecurity.buildQrPayload(
      sessionId: _brSessionId,
      subjectName: widget.subject.name,
      code: qrCode,
      secret: widget.session.secret,
    );
  }

  Future<void> _reloadData() async {
    final students = await LocalDb.getStudentsForSession(widget.subject.id, widget.session.id);
    final sections = await LocalDb.getSections(widget.subject.id);
    final secMap = {for (final sec in sections) sec.id: sec};
    final curSec = widget.session.sectionId.isNotEmpty ? secMap[widget.session.sectionId] : null;
    final att = await LocalDb.getAttendance(widget.session.id);
    final rounds = await LocalDb.getConfirmationRounds(widget.session.id);
    final altWeek = curSec != null
        ? await LocalDb.getAlternativeSectionAttendanceInWeek(
            subjectId: widget.subject.id,
            weekNumber: widget.session.weekNumber,
            excludeSessionId: widget.session.id,
          )
        : <String, String>{};
    final map = <String, AttendanceEntry>{};
    for (final e in att) {
      map[e.studentId] = e;
      if (e.deviceTag.isNotEmpty) {
        _deviceToStudent[e.deviceTag] = e.studentId;
      }
    }
    if (mounted) {
      setState(() {
        _students = students;
        _sectionById = secMap;
        _currentSection = curSec;
        _presentMap = map;
        _altWeekAttendance = altWeek;
        _rounds = rounds;
      });
    }
  }

  /// Checks cross-section guest rule when running a specific Section/Lab session.
  /// Returns: `null` = deny, `''` = regular student, or `homeSectionId` = allowed guest!
  String? _resolveGuestCheck(StudentRecord student) {
    final cur = _currentSection;
    if (cur == null) return '';
    if (student.homeSectionId.isEmpty || student.homeSectionId == cur.id) return '';
    final homeName = _sectionById[student.homeSectionId]?.name ?? 'سكشن آخر';
    final ar = appLang.value == 'ar';
    if (cur.guestPolicy == 'deny') {
      _pushAlert(ar ? 'مخالف لميعاد السكشن: ${student.name} ($homeName)' : 'Wrong section: ${student.name} ($homeName)');
      return null;
    }
    if (cur.guestPolicy == 'pending') {
      if (!_pendingGuests.containsKey(student.studentId)) {
        if (mounted) setState(() => _pendingGuests[student.studentId] = student);
        _pushAlert(ar ? 'طلب حضور ضيف: ${student.name} (من $homeName)' : 'Guest request: ${student.name} ($homeName)');
      }
      return null;
    }
    // allow_flag (default)
    _pushAlert(ar ? 'حضر ضيف: ${student.name} (من $homeName)' : 'Guest checked in: ${student.name} ($homeName)');
    return student.homeSectionId;
  }

  Future<void> _pushBrFrame() async {
    final win = SignalV2.currentSlot();
    final tok = SignalV2.signToken(secret: widget.session.secret, slot: win);
    final accIdx = SignalV2.accIndexForHours(_windowHours);
    _brToken = tok;
    _brCurWin = win;
    await BleService.startBrBroadcast(
      code: _brCode,
      hop: 0,
      accIndex: accIdx,
      tokenHex8: tok,
      power: _txPower,
    );
  }

  void _startPullLoop() {
    _pullTimer?.cancel();
    _pullTicks = 0;
    // Adaptive Egyptian Data-Saver interval: every 8s while live (cuts data & DB hits by 62%!)
    _pullTimer = Timer.periodic(const Duration(seconds: 8), (_) async {
      if (!mounted || !SupabaseService.isSignedIn) return;
      _pullTicks++;
      if (_syncState == 'offline' && _pullTicks % 2 == 0 && _brActive) {
        await _syncBrSession(liveActive: true);
      }
      await _pullLiveProofsOnce();
    });
  }

  Future<void> _syncBrSession({required bool liveActive, DateTime? endedAt}) async {
    if (!SupabaseService.isSignedIn) {
      if (mounted) setState(() => _syncState = 'signed_out');
      return;
    }
    final res = await SupabaseService.upsertLiveSession(
      sessionId: _brSessionId,
      subjectId: widget.subject.id,
      subjectName: widget.subject.name,
      subjectCode: widget.subject.code,
      code: _brCode,
      secret: widget.session.secret,
      startedAt: DateTime.fromMillisecondsSinceEpoch(_brSessionStartedAt),
      endedAt: endedAt,
      maxHops: _maxHops,
      windowHours: _windowHours,
      liveActive: liveActive,
    );
    if (!mounted) return;
    if (res != null && res['ok'] == true) {
      final matched = (res['matched_proofs'] as int?) ?? 0;
      try {
        await LocalDb.db.update(
          'offline_sessions',
          {'synced': 1},
          where: 'local_session_id = ?',
          whereArgs: [_brSessionId],
        );
      } catch (_) {}
      setState(() {
        _syncState = 'live';
        _lastPullAt = DateTime.now();
        _lastUiSec = 0;
        _matchedOfflineCount += matched;
      });
      if (matched > 0) {
        HapticFeedback.mediumImpact();
        final ar = appLang.value == 'ar';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: SajjilTheme.emeraldDark,
            content: Text(
              ar
                  ? 'تم ربط $matched طالب كانوا مسجلين أوفلاين بنجاح!'
                  : 'Matched $matched waiting offline proof(s)!',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
        );
      }
      await _pullLiveProofsOnce();
    } else {
      setState(() => _syncState = 'offline');
    }
  }

  Future<void> _pullLiveProofsOnce() async {
    if (_pulling || !SupabaseService.isSignedIn || !mounted) return;
    _pulling = true;
    try {
      final rows = await SupabaseService.pullLiveProofs(_brSessionId);
      if (!mounted) return;
      if (rows == null) {
        setState(() => _syncState = 'offline');
        return;
      }
      var allOk = true;
      final merged = <Map<String, dynamic>>[...rows];
      final pulledIds = <String>{_brSessionId};
      if (pulledIds.add(widget.session.id)) {
        final r1 = await SupabaseService.pullLiveProofs(widget.session.id);
        if (r1 != null) {
          merged.addAll(r1);
        } else {
          allOk = false;
        }
      }
      for (final rnd in _rounds) {
        if (pulledIds.add(rnd.id)) {
          final rr = await SupabaseService.pullLiveProofs(rnd.id);
          if (rr != null) {
            merged.addAll(rr);
          } else {
            allOk = false;
          }
        }
      }

      final newlyAdded = <String>[];
      var addedUnknown = false;

      for (final r in merged) {
        final sid = '${r['student_id'] ?? ''}'.trim();
        if (sid.isEmpty) continue;
        final sname = '${r['student_name'] ?? sid}'.trim();
        final tag = '${r['device_tag'] ?? ''}'.trim();
        final hop = (r['hop'] as int?) ?? 0;
        final isLate = r['is_late'] == true;

        if (await LocalDbSignalV2.isBlacklisted(widget.session.id, sid)) continue;
        if (_presentMap.containsKey(sid)) continue;

        final student = _students.where((s) => s.studentId == sid).firstOrNull;
        if (student == null) {
          if (!_unknownStudents.containsKey(sid)) {
            _unknownStudents[sid] = sname.isNotEmpty ? sname : sid;
            addedUnknown = true;
            _pushAlert('${tr('unknown_student')}: $sid (${sname.isNotEmpty ? sname : sid})');
          }
          continue;
        }

        // Anti-proxy check: one student ID <-> one device tag!
        if (tag.isNotEmpty) {
          if (student.boundDeviceTag.isEmpty) {
            await LocalDb.bindDeviceTag(widget.subject.id, sid, tag);
          } else if (student.boundDeviceTag != tag) {
            final ar = appLang.value == 'ar';
            _pushAlert(
              ar
                  ? 'تغيير جهاز: ${student.name} (متوقّع ${student.boundDeviceTag}، وصل من $tag)'
                  : 'Device changed: ${student.name} (expected ${student.boundDeviceTag}, got $tag)',
            );
          }
          final prevOwner = _deviceToStudent[tag];
          if (prevOwner != null && prevOwner != sid) {
            final ar = appLang.value == 'ar';
            _pushAlert(
              ar
                  ? 'جهاز مكرر ($tag): $prevOwner & $sid'
                  : 'Duplicate device ($tag): $prevOwner & $sid',
            );
          }
        }

        final guestFrom = _resolveGuestCheck(student);
        if (guestFrom == null) continue;
        final method = isLate ? 'late' : (hop == 0 ? 'direct' : 'relay');
        await LocalDb.markPresent(
          sessionId: widget.session.id,
          studentId: sid,
          method: method,
          deviceTag: tag,
          guestFromSectionId: guestFrom,
        );
        newlyAdded.add(student.name);
      }

      setState(() {
        _syncState = allOk ? 'live' : 'offline';
        _lastPullAt = DateTime.now();
        _lastUiSec = 0;
      });

      if (newlyAdded.isNotEmpty || addedUnknown) {
        await _reloadData();
      }
      if (newlyAdded.isNotEmpty && mounted) {
        HapticFeedback.lightImpact();
        final ar = appLang.value == 'ar';
        final msg = newlyAdded.length == 1
            ? (ar ? 'سجّل حضوره الآن: ${newlyAdded.first}' : 'Checked in live: ${newlyAdded.first}')
            : (ar ? 'وصل ${newlyAdded.length} طلاب جدد لايف' : '${newlyAdded.length} students checked in live');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
            backgroundColor: SajjilTheme.emeraldDark,
            content: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ),
        );
      }
    } catch (_) {
    } finally {
      _pulling = false;
    }
  }

  Future<void> _toggleBr() async {
    HapticFeedback.mediumImpact();
    if (_brActive) {
      _brTimer?.cancel();
      _brTimer = null;
      await BleService.stopBroadcast();
      final now = DateTime.now();
      if (mounted) setState(() => _brActive = false);
      await LocalDb.db.update(
        'offline_sessions',
        {'ended_at': now.millisecondsSinceEpoch},
        where: 'local_session_id = ?',
        whereArgs: [_brSessionId],
      ).catchError((_) => 0);
      unawaited(_syncBrSession(liveActive: false, endedAt: now));
      return;
    }
    final ready = await BleService.ensureBluetoothReady(autoTurnOn: true);
    if (!ready.ok) {
      _showHardwareError(ready);
      return;
    }
    if (_scanning) await _stopScan();

    // Queue locally IMMEDIATELY using `_brSessionId` (fixes Confirmation Round 2 mismatch!)
    await OfflineSyncService.queueDoctorOfflineSession(
      localSessionId: _brSessionId,
      subjectId: widget.subject.id,
      remoteSubjectId: widget.subject.id,
      code: _brCode,
      secret: widget.session.secret,
      startedAt: _brSessionStartedAt,
      maxHops: _maxHops,
      windowHours: _windowHours,
    );

    setState(() {
      _brActive = true;
      _brAdvOk = true;
      _brTick = 0;
      _brSecLeft = SignalV2.secondsLeftInSlot();
      _syncState = SupabaseService.isSignedIn ? 'connecting' : 'signed_out';
    });
    await _pushBrFrame();

    // Sync live session in background & start 3s live student arrival polling!
    unawaited(_syncBrSession(liveActive: true));
    _startPullLoop();

    // 12s token rotation + 5s `isAdvertising` watchdog
    _brTimer?.cancel();
    _brTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!_brActive || !mounted) return;
      _brTick++;
      final win = SignalV2.currentSlot();
      final left = SignalV2.secondsLeftInSlot();
      if (win != _brCurWin) {
        await _pushBrFrame();
      } else if (_brTick % 5 == 0) {
        final adv = await BleService.isAdvertising();
        if (mounted && adv != _brAdvOk) setState(() => _brAdvOk = adv);
        if (!adv && _brActive) await _pushBrFrame();
      }
      if (mounted) setState(() => _brSecLeft = left);
    });
  }

  Future<void> _stopScan() async {
    _watchTimer?.cancel();
    _watchTimer = null;
    await BleService.stopScan();
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _toggleScan() async {
    HapticFeedback.mediumImpact();
    if (_scanning) {
      await _stopScan();
      return;
    }
    final ready = await BleService.ensureBluetoothReady(autoTurnOn: true);
    if (!ready.ok) {
      _showHardwareError(ready);
      return;
    }
    if (_brActive) {
      _brTimer?.cancel();
      await BleService.stopBroadcast();
      setState(() => _brActive = false);
    }

    final locOff = await BleService.isLocationServiceOff();
    setState(() {
      _scanning = true;
      _locWarn = locOff;
      _scanTick = 0;
      _hits.clear();
      _lastTs.clear();
      _lastHitAt = null;
      _hits10 = 0;
    });

    await BleService.startProfessorScan(
      onSignal: (code, studentId, deviceTag, remoteId, ts, _) async {
        // Real-time 10s signal hit counter (mawgood-merged-main!)
        final prevTs = _lastTs[remoteId];
        if (prevTs == null || ts.isAfter(prevTs)) {
          _lastTs[remoteId] = ts;
          _lastHitAt = DateTime.now();
          _hits.add(_lastHitAt!);
        }

        if (code != _atCode && code != widget.session.code) {
          _pushAlert('${tr('wrong_code')}: $studentId ($code)');
          return;
        }
        if (await LocalDbSignalV2.isBlacklisted(widget.session.id, studentId)) return;

        final student = _students.where((s) => s.studentId == studentId).firstOrNull;
        if (student == null) {
          if (!_unknownStudents.containsKey(studentId)) {
            setState(() => _unknownStudents[studentId] = studentId);
            _pushAlert('${tr('unknown_student')}: $studentId');
          }
          return;
        }

        final prevId = _deviceToStudent[deviceTag];
        if (prevId != null && prevId != studentId) {
          _pushAlert('${tr('duplicate_device')}: $deviceTag ($prevId & $studentId)');
          return;
        }

        // Cross-session device binding alert in AT mode too (matches BR mode!)
        if (deviceTag.isNotEmpty && student.boundDeviceTag.isNotEmpty && student.boundDeviceTag != deviceTag) {
          final ar = appLang.value == 'ar';
          _pushAlert(
            ar
                ? 'تغيير جهاز: ${student.name} (متوقّع ${student.boundDeviceTag}، وصل من $deviceTag)'
                : 'Device changed: ${student.name} (expected ${student.boundDeviceTag}, got $deviceTag)',
          );
        }

        if (!_presentMap.containsKey(studentId)) {
          final guestFrom = _resolveGuestCheck(student);
          if (guestFrom == null) return;
          HapticFeedback.lightImpact();
          _deviceToStudent[deviceTag] = studentId;
          await LocalDb.markPresent(
            sessionId: widget.session.id,
            studentId: studentId,
            method: 'direct',
            deviceTag: deviceTag,
            guestFromSectionId: guestFrom,
          );
          if (student.boundDeviceTag.isEmpty) {
            await LocalDb.bindDeviceTag(widget.subject.id, studentId, deviceTag);
          }
          await _reloadData();
        }
      },
    );

    // Safe BLE scan watchdog — strictly respects Android's 5-scans-per-30s OS throttle!
    _watchTimer?.cancel();
    _watchTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!_scanning || !mounted) return;
      final now = DateTime.now();
      _scanTick++;
      _hits.removeWhere((t) => now.difference(t).inSeconds >= 10);
      final sinceRestart = now.difference(_lastRestart).inSeconds;
      final stale = _lastHitAt != null &&
          now.difference(_lastHitAt!).inSeconds >= 15 &&
          sinceRestart >= 12;
      if ((_scanTick % 30 == 0 && sinceRestart >= 12) || stale) {
        _lastRestart = now;
        await BleService.restartRawScan();
      }
      if (mounted) setState(() => _hits10 = _hits.length);
    });
  }

  void _showHardwareError(HardwareCheckResult res) {
    if (!mounted) return;
    final ar = appLang.value == 'ar';
    if (res.permanentlyDenied) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ar ? 'مطلوب إذن البلوتوث' : 'Bluetooth permission'),
          content: Text(res.message),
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
    }
  }

  void _pushAlert(String msg) {
    final stamp = fmtDateTime(DateTime.now().millisecondsSinceEpoch).substring(11);
    final entry = '[$stamp] $msg';
    if (_alerts.isNotEmpty && _alerts.first.endsWith(msg)) return;
    if (mounted) {
      setState(() {
        _alerts.insert(0, entry);
        if (_alerts.length > 50) _alerts.removeLast();
      });
    }
  }

  Future<void> _addUnknownStudent(String id) async {
    final label = _unknownStudents[id] ?? id;
    await LocalDb.upsertStudent(widget.subject.id, id, label);
    await LocalDb.markPresent(sessionId: widget.session.id, studentId: id, method: 'manual');
    if (SupabaseService.isSignedIn) {
      unawaited(SupabaseService.pushEnrollment(subjectId: widget.subject.id, studentId: id, name: label));
    }
    setState(() => _unknownStudents.remove(id));
    await _reloadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(appLang.value == 'ar' ? 'تمت إضافة الطالب وتسجيل حضوره!' : 'Student added & marked present!')),
      );
    }
  }

  Future<void> _showLectureNotesDigest() async {
    final ar = appLang.value == 'ar';
    final digest = await SupabaseService.fetchLectureNotesDigest(_brCode);
    if (!mounted) return;
    final notes = (digest?['notes'] is List) ? (digest!['notes'] as List).map((e) => '$e').toList() : <String>[];
    final total = (digest?['total'] as int?) ?? 0;
    final filtered = (digest?['filtered_out'] as int?) ?? 0;

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(ar ? 'معلومات الطلاب عن المحاضرة ($_brCode)' : 'Lecture Info Notes ($_brCode)',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(
                ar
                    ? 'إجمالي المساهمات: $total • تم إخفاء رسائل غير لائقة تلقائيًا: $filtered'
                    : 'Total: $total • Filtered: $filtered',
                style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              if (notes.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(ar ? 'لا توجد ملاحظات نظيفة مرسلة لهذه المحاضرة بعد.' : 'No notes yet.', textAlign: TextAlign.center),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: notes.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      leading: const Icon(Icons.auto_awesome_rounded, color: SajjilTheme.emerald, size: 18),
                      title: Text(notes[i], style: const TextStyle(fontSize: 13.5)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openRoundsSheet() async {
    final ar = appLang.value == 'ar';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(ar ? 'جولات التأكيد (${_rounds.length + 1})' : 'Confirmation Rounds (${_rounds.length + 1})',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final newCode = SignalV2.generateBrCode(maxHops: _maxHops);
                  final roundSession = await LocalDb.createSession(
                    subjectId: widget.subject.id,
                    code: newCode,
                    secret: widget.session.secret,
                    mode: 'br',
                    maxHops: _maxHops,
                    windowHours: _windowHours,
                    parentSessionId: widget.session.id,
                    roundNumber: _rounds.length + 2,
                  );
                  await _reloadData();
                  setState(() {
                    _brCode = newCode;
                    _brSessionId = roundSession.id;
                    _brSessionStartedAt = roundSession.startedAt;
                  });
                  if (_brActive) {
                    await _pushBrFrame();
                    unawaited(_syncBrSession(liveActive: true));
                  }
                },
                icon: const Icon(Icons.add_circle_outline_rounded),
                label: Text(ar ? 'بدء جولة تأكيد جديدة بكود جديد' : 'Start new confirmation round'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final chosen = await showDialog<String>(
                    context: context,
                    builder: (dCtx) => AlertDialog(
                      title: Text(ar ? 'اعتماد الحضور كمحاضرة واحدة' : 'Finalize as one lecture'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton(
                            onPressed: () => Navigator.pop(dCtx, 'all'),
                            child: Text(ar ? 'اللي أكد كل الجولات بس' : 'Only students in ALL rounds'),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.tonal(
                            onPressed: () => Navigator.pop(dCtx, 'any'),
                            child: Text(ar ? 'أي حد أكد مرة على الأقل' : 'Anyone in at least ONE round'),
                          ),
                        ],
                      ),
                    ),
                  );
                  if (chosen != null) {
                    await LocalDb.setConfirmPolicy(widget.session.id, chosen);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(chosen == 'all' ? (ar ? 'تم الاعتماد: كل الجولات' : 'Saved: ALL') : (ar ? 'تم الاعتماد: مرة على الأقل' : 'Saved: ANY'))),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.verified_outlined),
                label: Text(ar ? 'اعتماد كمحاضرة واحدة' : 'Finalize as one lecture'),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(Icons.sync_rounded, color: SajjilTheme.emerald),
                title: Text(ar ? 'جولة 1 (الأساسية)' : 'Round 1'),
                subtitle: Text('${widget.session.code}'),
              ),
              ..._rounds.map(
                (r) => ListTile(
                  leading: const Icon(Icons.sync_rounded, color: SajjilTheme.cobaltSky),
                  title: Text(ar ? 'جولة ${r.roundNumber}' : 'Round ${r.roundNumber}'),
                  subtitle: Text(r.code),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.toLowerCase();
    final hasAssignedInCur = _currentSection != null && _students.any((s) => s.homeSectionId == _currentSection!.id);
    final presentAll = _students.where((s) => _presentMap.containsKey(s.studentId)).toList();
    final absentAll = _students.where((s) {
      if (_presentMap.containsKey(s.studentId)) return false;
      if (!hasAssignedInCur) return true;
      return s.homeSectionId == _currentSection!.id || s.homeSectionId.isEmpty;
    }).toList();
    final presentStudents = presentAll
        .where((s) => q.isEmpty || s.name.toLowerCase().contains(q) || s.studentId.contains(q))
        .toList();
    final absentStudents = absentAll
        .where((s) => q.isEmpty || s.name.toLowerCase().contains(q) || s.studentId.contains(q))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: _renameCurrentLecture,
          child: Row(
            children: [
              Flexible(
                child: Text(
                  _sessionTitle.isNotEmpty
                      ? '$_sessionTitle • ${_activeMethod == 0 ? _brCode : widget.session.code}'
                      : '${widget.subject.name} • ${_activeMethod == 0 ? _brCode : widget.session.code}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.edit_rounded, size: 15, color: Colors.white60),
              if (widget.session.mode == 'br') ...[
                const SizedBox(width: 6),
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _syncState == 'live'
                        ? SajjilTheme.emerald
                        : (_syncState == 'offline' ? SajjilTheme.amber : Colors.blueGrey),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: appLang.value == 'ar' ? 'تسمية المحاضرة' : 'Rename lecture',
            onPressed: _renameCurrentLecture,
            icon: const Icon(Icons.drive_file_rename_outline_rounded),
          ),
          IconButton(
            tooltip: appLang.value == 'ar' ? 'معلومات الطلاب عن المحاضرة' : 'Student notes digest',
            onPressed: _showLectureNotesDigest,
            icon: const Icon(Icons.auto_awesome_rounded),
          ),
          IconButton(
            tooltip: appLang.value == 'ar' ? 'جولات التأكيد' : 'Rounds',
            onPressed: _openRoundsSheet,
            icon: const Icon(Icons.sync_rounded),
          ),
          IconButton(
            tooltip: appLang.value == 'ar' ? 'تصدير Excel (عربي)' : 'Export Excel',
            onPressed: () async {
              try {
                await ReportService.exportSessionExcel(subject: widget.subject, session: _effectiveSession);
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
              }
            },
            icon: const Icon(Icons.table_view_rounded),
          ),
          IconButton(
            tooltip: tr('share_pdf'),
            onPressed: () async {
              try {
                await ReportService.shareSessionPdf(subject: widget.subject, session: _effectiveSession);
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
              }
            },
            icon: const Icon(Icons.picture_as_pdf_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: SajjilTheme.emerald,
          unselectedLabelColor: Colors.white70,
          indicatorColor: SajjilTheme.emerald,
          tabs: [
            Tab(
              icon: const Icon(Icons.cell_tower_rounded),
              text: appLang.value == 'ar' ? 'التحضير' : 'Take',
            ),
            Tab(
              icon: const Icon(Icons.check_circle_outline_rounded),
              text: '${tr('present')} (${_presentMap.length})',
            ),
            Tab(
              icon: const Icon(Icons.cancel_outlined),
              text: '${tr('absent')} (${absentAll.length})',
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _buildTakeAttendanceTab(),
          _buildListTab(presentStudents, isPresent: true),
          _buildListTab(absentStudents, isPresent: false),
        ],
      ),
    );
  }

  Widget _buildTakeAttendanceTab() {
    final ar = appLang.value == 'ar';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SegmentedButton<int>(
            segments: [
              ButtonSegment(
                value: 0,
                icon: const Icon(Icons.cell_tower_rounded, size: 17),
                label: Text(ar ? 'بث BR' : 'BR', style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              ButtonSegment(
                value: 1,
                icon: const Icon(Icons.qr_code_2_rounded, size: 17),
                label: const Text('QR', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              ButtonSegment(
                value: 2,
                icon: const Icon(Icons.radar_rounded, size: 17),
                label: Text(ar ? 'رادار AT' : 'AT', style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
            selected: {_activeMethod},
            showSelectedIcon: false,
            onSelectionChanged: (s) {
              final next = s.first;
              setState(() {
                _activeMethod = next;
                if (next == 1) _refreshQr();
              });
              // Auto-sync session when doctor opens QR tab so scanned students appear LIVE!
              if (next == 1 && SupabaseService.isSignedIn) {
                unawaited(_syncBrSession(liveActive: true));
                _startPullLoop();
              }
            },
          ),
        ),
        if (_currentSection != null)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: SajjilTheme.cobaltSky.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: SajjilTheme.cobaltSky.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                const Icon(Icons.groups_rounded, color: SajjilTheme.cobaltSky, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_currentSection!.name} • ${ar ? "أسبوع" : "Week"} ${widget.session.weekNumber} • ${_currentSection!.startTime}–${_currentSection!.endTime}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: SajjilTheme.cobaltSky),
                  ),
                ),
              ],
            ),
          ),
        if (_pendingGuests.isNotEmpty)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: SajjilTheme.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: SajjilTheme.amber.withValues(alpha: 0.5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ar ? 'ضيوف بانتظار موافقتك (${_pendingGuests.length})' : 'Guests awaiting approval (${_pendingGuests.length})',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: SajjilTheme.amber),
                ),
                ..._pendingGuests.values.map((gst) {
                  final fromName = _sectionById[gst.homeSectionId]?.name ?? 'سكشن آخر';
                  return Row(
                    children: [
                      Expanded(child: Text('${gst.name} ($fromName)', style: const TextStyle(fontSize: 12))),
                      TextButton(
                        onPressed: () async {
                          await LocalDb.markPresent(
                            sessionId: widget.session.id,
                            studentId: gst.studentId,
                            method: 'manual',
                            guestFromSectionId: gst.homeSectionId,
                          );
                          setState(() => _pendingGuests.remove(gst.studentId));
                          await _reloadData();
                        },
                        child: Text(ar ? 'قبول كضيف' : 'Accept'),
                      ),
                    ],
                  );
                }),
              ],
            ),
          ),
        if (_prevNote.isNotEmpty)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: SajjilTheme.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: SajjilTheme.amber.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                const Icon(Icons.sticky_note_2_rounded, color: SajjilTheme.amber, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${ar ? "من المحاضرة السابقة:" : "Last lecture note:"} $_prevNote',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: const Icon(Icons.close_rounded, size: 16),
                  onPressed: () => setState(() => _prevNote = ''),
                ),
              ],
            ),
          ),
        Expanded(
          child: IndexedStack(
            index: _activeMethod,
            children: [
              _buildBrTab(),
              _buildQrTab(),
              _buildAtRadarTab(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSyncStatusStrip() {
    final ar = appLang.value == 'ar';
    final winLabel = _windowHours <= 48 ? '$_windowHours ${ar ? "ساعة" : "h"}' : '${_windowHours ~/ 24} ${ar ? "أيام" : "d"}';

    Color accent;
    IconData icon;
    String title;
    switch (_syncState) {
      case 'live':
        accent = SajjilTheme.emerald;
        icon = Icons.cloud_done_rounded;
        title = ar ? 'متزامن لايف' : 'Live Synced';
        break;
      case 'offline':
        accent = SajjilTheme.amber;
        icon = Icons.cloud_off_rounded;
        title = ar ? 'أوفلاين (محلي)' : 'Offline Local';
        break;
      case 'connecting':
        accent = SajjilTheme.cobaltSky;
        icon = Icons.sync_rounded;
        title = ar ? 'جاري التحديث...' : 'Syncing...';
        break;
      default:
        accent = Colors.blueGrey;
        icon = Icons.offline_bolt_rounded;
        title = ar ? 'محلي فقط' : 'Local Only';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, color: accent, size: 17),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '$title • ${ar ? "حاضر" : "Present"}: ${_presentMap.length}${_matchedOfflineCount > 0 ? " (+$_matchedOfflineCount)" : ""} • $winLabel',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: 12),
            ),
          ),
          if (SupabaseService.isSignedIn)
            InkWell(
              borderRadius: BorderRadius.circular(99),
              onTap: () async {
                await _syncBrSession(liveActive: _brActive);
                await _pullLiveProofsOnce();
              },
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.refresh_rounded, color: accent, size: 18),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openBroadcastSettingsSheet() async {
    final ar = appLang.value == 'ar';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ar ? 'إعدادات القاعة والإشارة' : 'Hall & Signal Settings',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: _maxHops,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: tr('max_hops'),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: [
                          DropdownMenuItem(value: 0, child: Text(ar ? '0 (مباشر)' : '0 hops', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 1, child: Text(ar ? '1 قفزة' : '1 hop', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 2, child: Text(ar ? '2 قفزة' : '2 hops', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 3, child: Text(ar ? '3 قفزات' : '3 hops', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 5, child: Text(ar ? '5 قفزات' : '5 hops', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 9, child: Text(ar ? 'بلا حد' : 'Max', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: _brActive
                            ? null
                            : (v) {
                                final h = v ?? 2;
                                setState(() {
                                  _maxHops = h;
                                  _brCode = SignalV2.generateBrCode(maxHops: h);
                                });
                                setS(() {});
                              },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: _windowHours,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: tr('proof_window'),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: SignalV2.windowOptionsHours
                            .map((h) => DropdownMenuItem(value: h, child: Text(h <= 48 ? '$h ${ar ? "ساعة" : "h"}' : '${h ~/ 24} ${ar ? "أيام" : "d"}', overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: _brActive
                            ? null
                            : (v) {
                                setState(() => _windowHours = v ?? 12);
                                setS(() {});
                              },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(ar ? 'قوة الإشارة' : 'TX Power', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                SegmentedButton<BlePowerLevel>(
                  segments: [
                    ButtonSegment(value: BlePowerLevel.high, label: Text(ar ? 'قوية' : 'High', style: const TextStyle(fontSize: 12))),
                    ButtonSegment(value: BlePowerLevel.medium, label: Text(ar ? 'متوسطة' : 'Med', style: const TextStyle(fontSize: 12))),
                    ButtonSegment(value: BlePowerLevel.low, label: Text(ar ? 'ضعيفة' : 'Low', style: const TextStyle(fontSize: 12))),
                    ButtonSegment(value: BlePowerLevel.veryLow, label: Text(ar ? 'أدنى' : 'Ultra', style: const TextStyle(fontSize: 12))),
                  ],
                  selected: {_txPower},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) async {
                    final v = s.first;
                    setState(() => _txPower = v);
                    setS(() {});
                    await LocalDb.setKv('tx_power', '${v.index}');
                    if (_brActive) await _pushBrFrame();
                  },
                ),
                if (_brActive && _lastPullAt != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    ar ? 'آخر تحديث من السيرفر: منذ $_lastUiSec ث' : 'Synced ${_lastUiSec}s ago',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrTab() {
    final ar = appLang.value == 'ar';
    final txLabel = switch (_txPower) {
      BlePowerLevel.high => ar ? 'عالية' : 'High',
      BlePowerLevel.medium => ar ? 'متوسطة' : 'Med',
      BlePowerLevel.low => ar ? 'ضعيفة' : 'Low',
      BlePowerLevel.veryLow => ar ? 'أدنى' : 'Min',
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSyncStatusStrip(),
                const SizedBox(height: 14),
                Row(
                  children: [
                    LivePulseRadar(
                      active: _brActive,
                      color: _brAdvOk ? SajjilTheme.emerald : SajjilTheme.amber,
                      icon: Icons.cell_tower_rounded,
                      size: 74,
                      badge: _brActive ? '${_brSecLeft}s' : null,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ar ? 'كود البث الحالي' : 'Broadcast Code',
                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                          Text(
                            _brCode.split('').join(' '),
                            style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 2),
                          ),
                          Text(
                            _brActive
                                ? (_brAdvOk ? (ar ? 'البث شغال ✓ • $_brSecLeft ث' : 'Live ✓') : (ar ? 'إعادة تشغيل البث...' : 'Restarting...'))
                                : (ar ? 'اضغط ابدأ — الطلاب يلقطوا حتى بدون نت' : 'Tap Start — works offline too'),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _brActive ? (_brAdvOk ? SajjilTheme.emerald : SajjilTheme.amber) : Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_brActive) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: _brSecLeft / SignalV2.rotationSeconds,
                    color: SajjilTheme.emerald,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: _toggleBr,
                    style: FilledButton.styleFrom(
                      backgroundColor: _brActive ? SajjilTheme.crimson : SajjilTheme.emeraldDark,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: Icon(_brActive ? Icons.stop_rounded : Icons.cell_tower_rounded, size: 22),
                    label: Text(
                      _brActive ? tr('br_stop') : (ar ? 'ابدأ بث المحاضرة (BR)' : tr('br_start')),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: OutlinedButton.icon(
                          onPressed: _openRoundsSheet,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: SajjilTheme.cobaltSky,
                            side: BorderSide(color: SajjilTheme.cobaltSky.withValues(alpha: 0.45)),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.verified_user_outlined, size: 17),
                          label: Text(
                            ar ? 'تأكيد (${_rounds.length + 1})' : 'Round (${_rounds.length + 1})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: OutlinedButton.icon(
                          onPressed: _openBroadcastSettingsSheet,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.tune_rounded, size: 17),
                          label: Text(
                            ar ? '$txLabel • $_maxHops قفزة' : '$txLabel • $_maxHops hops',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        if (_unknownStudents.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: SajjilTheme.amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: SajjilTheme.amber.withValues(alpha: 0.5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ar
                      ? 'طلاب غير مسجلين حاولوا يسجلوا (${_unknownStudents.length})'
                      : 'Unregistered students detected (${_unknownStudents.length})',
                  style: const TextStyle(color: SajjilTheme.amber, fontWeight: FontWeight.w800, fontSize: 13),
                ),
                const SizedBox(height: 6),
                ..._unknownStudents.entries.map(
                  (e) => Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.value == e.key ? e.key : '${e.value} (${e.key})',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      SizedBox(
                        height: 36,
                        child: FilledButton.tonal(
                          onPressed: () => _addUnknownStudent(e.key),
                          child: Text(ar ? 'أضفه للمادة' : 'Add'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildQrTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Text(tr('lecture_code'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 4),
                      Text(
                        widget.session.mode == 'br' ? _brCode : widget.session.code,
                        style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w900, letterSpacing: 6),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: SajjilTheme.emerald, width: 3),
                        ),
                        child: QrImageView(data: _qrData, version: QrVersions.auto, size: 235),
                      ),
                      const SizedBox(height: 14),
                      LinearProgressIndicator(
                        value: _qrSecLeft / SajjilSecurity.qrWindowSeconds,
                        color: SajjilTheme.emerald,
                        minHeight: 7,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${tr('qr_rotates')} ($_qrSecLeft s)',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('note_next'), style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      TextField(controller: _noteCtrl, maxLines: 2),
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton.tonalIcon(
                          onPressed: () async {
                            await LocalDb.updateSessionNote(widget.session.id, _noteCtrl.text);
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('save'))));
                          },
                          icon: const Icon(Icons.save_rounded),
                          label: Text(tr('save')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAtRadarTab() {
    final ar = appLang.value == 'ar';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_locWarn)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: SajjilTheme.amber.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: SajjilTheme.amber),
            ),
            child: Text(
              ar ? 'تنبيه: شغّل الموقع (GPS) على الموبايل لو المسح مش بيلقط إشارات.' : 'Tip: enable Location (GPS) if scanning returns no results.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: SajjilTheme.amber, fontWeight: FontWeight.w700, fontSize: 12.5),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                LivePulseRadar(
                  active: _scanning,
                  color: SajjilTheme.cobaltSky,
                  icon: Icons.radar_rounded,
                  size: _scanning ? 128 : 94,
                  badge: _scanning ? '$_hits10' : null,
                ),
                const SizedBox(height: 10),
                Text(
                  _atCode,
                  style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w900, letterSpacing: 6),
                ),
                const SizedBox(height: 6),
                Text(
                  '${tr('signals')}: $_hits10',
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 52,
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _toggleScan,
                    style: FilledButton.styleFrom(
                      backgroundColor: _scanning ? SajjilTheme.crimson : SajjilTheme.emeraldDark,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: Icon(_scanning ? Icons.stop_rounded : Icons.radar_rounded, size: 22),
                    label: Text(
                      _scanning ? tr('stop_scan') : tr('start_scan'),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
                if (_scanning) ...[
                  const SizedBox(height: 10),
                  Text(tr('scanning'), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
        ),
        if (_unknownStudents.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(ar ? 'طلاب غير مسجلين (${_unknownStudents.length})' : 'Unknown students (${_unknownStudents.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 8),
          ..._unknownStudents.keys.map(
            (id) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.person_add_alt_1_rounded, color: SajjilTheme.amber),
                title: Text(id, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(tr('unknown_student')),
                trailing: FilledButton.tonal(
                  onPressed: () => _addUnknownStudent(id),
                  child: Text(ar ? 'أضفه للمادة' : 'Add'),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text('${tr('alerts')} (${_alerts.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 8),
        if (_alerts.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('—', textAlign: TextAlign.center)))
        else
          ..._alerts.map(
            (a) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.warning_amber_rounded, color: SajjilTheme.amber),
                title: Text(a, style: const TextStyle(fontSize: 13)),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _bulkAdjustGroup({required bool isPresent}) async {
    final ar = appLang.value == 'ar';
    final targets = _students
        .where((s) => isPresent ? _presentMap.containsKey(s.studentId) : !_presentMap.containsKey(s.studentId))
        .toList();
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isPresent
                ? (ar ? 'لا يوجد طلاب حاضرين بعد.' : 'No present students yet.')
                : (ar ? 'ممتاز — لا يوجد غائبين!' : 'No absent students!'),
          ),
        ),
      );
      return;
    }

    int pts = isPresent ? 1 : -1;
    final ptsCtrl = TextEditingController(text: isPresent ? '1' : '-1');
    final rsnCtrl = TextEditingController(
      text: isPresent
          ? (ar ? 'بونص حضور محاضرة ${widget.session.code}' : 'Attendance bonus (${widget.session.code})')
          : (ar ? 'غياب محاضرة ${widget.session.code}' : 'Absent (${widget.session.code})'),
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            isPresent
                ? (ar ? 'بونص / ماينص لكل الحاضرين (${targets.length})' : 'Adjust all present (${targets.length})')
                : (ar ? 'ماينص / بونص لكل الغائبين (${targets.length})' : 'Adjust all absent (${targets.length})'),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ar
                      ? 'اختياري بالكامل — هيتم تطبيق النقاط دي على ${targets.length} طالب ${isPresent ? "حاضر" : "غائب"} فقط.'
                      : 'Optional — applies only to these ${targets.length} students.',
                  style: const TextStyle(fontSize: 12.5, height: 1.4),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [-5, -2, -1, 1, 2, 5].map((v) {
                    final sel = pts == v;
                    final c = v > 0 ? SajjilTheme.emerald : SajjilTheme.crimson;
                    return ChoiceChip(
                      label: Text(v > 0 ? '+$v' : '$v', style: TextStyle(fontWeight: FontWeight.w800, color: sel ? Colors.white : c)),
                      selected: sel,
                      selectedColor: c,
                      onSelected: (_) => setD(() {
                        pts = v;
                        ptsCtrl.text = '$v';
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ptsCtrl,
                  keyboardType: const TextInputType.numberWithOptions(signed: true),
                  decoration: InputDecoration(labelText: ar ? 'قيمة النقاط (موجب بونص / سالب ماينص)' : 'Points (+ bonus / - minus)'),
                  onChanged: (v) => pts = int.tryParse(normalizeDigits(v).trim()) ?? pts,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: rsnCtrl,
                  decoration: InputDecoration(labelText: tr('reason')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: pts >= 0 ? SajjilTheme.emeraldDark : SajjilTheme.crimson,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(ar ? 'تطبيق على ${targets.length} طالب' : 'Apply to ${targets.length}'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final cleanPts = int.tryParse(normalizeDigits(ptsCtrl.text).trim()) ?? 0;
    if (cleanPts == 0) return;

    final reason = rsnCtrl.text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final items = <Map<String, dynamic>>[];
    final batch = LocalDb.db.batch();
    for (final st in targets) {
      final newId = LocalDb.newId();
      batch.insert('adjustments', {
        'id': newId,
        'subject_id': widget.subject.id,
        'student_id': st.studentId,
        'points': cleanPts,
        'reason': reason,
        'created_at': now,
        'updated_at': now,
        'deleted': 0,
      });
      items.add({
        'id': newId,
        'student_id': st.studentId,
        'points': cleanPts,
        'reason': reason,
      });
    }
    await batch.commit(noResult: true);

    int synced = 0;
    if (SupabaseService.isSignedIn && items.isNotEmpty) {
      synced = await SupabaseService.pushAdjustmentsBulk(
        subjectId: widget.subject.id,
        subjectName: widget.subject.name,
        subjectCode: widget.subject.code,
        items: items,
      );
    }

    if (!mounted) return;
    final tag = cleanPts > 0 ? '+$cleanPts' : '$cleanPts';
    _pushAlert(
      ar
          ? 'تعديل جماعي ($tag) لـ ${targets.length} ${isPresent ? "حاضر" : "غائب"}: $reason'
          : 'Bulk $tag for ${targets.length} ${isPresent ? "present" : "absent"}',
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: cleanPts > 0 ? SajjilTheme.emeraldDark : SajjilTheme.crimson,
        content: Text(
          ar
              ? 'تم تطبيق $tag نقطة على ${targets.length} ${isPresent ? "حاضر" : "غائب"} ✓${SupabaseService.isSignedIn ? " (اترفعت: $synced)" : " (محلي)"}'
              : 'Applied $tag pts to ${targets.length} student(s) ✓',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _buildListTab(List<StudentRecord> list, {required bool isPresent}) {
    final ar = appLang.value == 'ar';
    final totalInGroup = _students
        .where((s) => isPresent ? _presentMap.containsKey(s.studentId) : !_presentMap.containsKey(s.studentId))
        .length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: ar ? 'ابحث بالاسم أو الرقم' : 'Search by name or ID',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _search = v.trim()),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 46,
                child: FilledButton.tonalIcon(
                  onPressed: totalInGroup == 0 ? null : () => _bulkAdjustGroup(isPresent: isPresent),
                  style: FilledButton.styleFrom(
                    backgroundColor: (isPresent ? SajjilTheme.emerald : SajjilTheme.crimson).withValues(alpha: 0.16),
                    foregroundColor: isPresent ? SajjilTheme.emerald : SajjilTheme.crimson,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: Icon(isPresent ? Icons.stars_rounded : Icons.remove_circle_outline_rounded, size: 18),
                  label: Text(
                    isPresent ? (ar ? 'بونص للكل' : 'Bonus All') : (ar ? 'ماينص للكل' : 'Adjust All'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(child: Text(isPresent ? '0' : tr('ok')))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final st = list[i];
                    final entry = _presentMap[st.studentId];
                    final src = entry?.method ?? '';
                    final isRelayOrLate = src == 'relay' || src == 'late';
                    final isGuest = isPresent && (entry?.guestFromSectionId.isNotEmpty ?? false);
                    final guestFromName = isGuest ? (_sectionById[entry!.guestFromSectionId]?.name ?? 'سكشن آخر') : '';
                    final altSectionName = !isPresent ? (_altWeekAttendance[st.studentId] ?? '') : '';
                    final hasAlt = altSectionName.isNotEmpty;
                    final color = !isPresent
                        ? (hasAlt ? SajjilTheme.cobaltSky : SajjilTheme.crimson)
                        : ((isRelayOrLate || isGuest) ? SajjilTheme.amber : SajjilTheme.emerald);
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: color.withValues(alpha: 0.16),
                          child: Icon(
                            isPresent
                                ? Icons.check_rounded
                                : (hasAlt ? Icons.swap_horiz_rounded : Icons.close_rounded),
                            color: color,
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(child: Text(st.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                            if (isGuest)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: SajjilTheme.amber.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  ar ? 'ضيف من $guestFromName' : 'Guest ($guestFromName)',
                                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: SajjilTheme.amber),
                                ),
                              )
                            else if (hasAlt)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: SajjilTheme.cobaltSky.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  ar ? 'حضر بديل ($altSectionName)' : 'Attended $altSectionName',
                                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: SajjilTheme.cobaltSky),
                                ),
                              ),
                          ],
                        ),
                        subtitle: Text(
                          isPresent && entry != null ? '${st.studentId} • ${src.toUpperCase()}' : st.studentId,
                        ),
                        onTap: () async {
                          final ar = appLang.value == 'ar';
                          if (isPresent) {
                            final reasons = ar
                                ? ['انصرف مبكرًا', 'تسجيل لزميل', 'خطأ في التسجيل', 'بدون سبب']
                                : ['Left early', 'Proxy check-in', 'Marked by mistake', 'No reason'];
                            final chosen = await showDialog<String>(
                              context: context,
                              builder: (dCtx) => SimpleDialog(
                                title: Text(tr('remove_attendance')),
                                children: reasons
                                    .map(
                                      (reason) => SimpleDialogOption(
                                        onPressed: () => Navigator.pop(dCtx, reason),
                                        child: Text(reason, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                                      ),
                                    )
                                    .toList(),
                              ),
                            );
                            if (chosen == null) return;
                            await LocalDb.unmarkPresent(widget.session.id, st.studentId);
                            await LocalDbSignalV2.blacklistStudent(widget.session.id, st.studentId);
                            if (SupabaseService.isSignedIn) {
                              unawaited(SupabaseService.pushRemovedAttendance(sessionId: widget.session.id, studentId: st.studentId));
                            }
                            _pushAlert(ar ? 'حذف حضور ${st.name}: $chosen' : 'Removed ${st.name}: $chosen');
                          } else {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (dCtx) => AlertDialog(
                                content: Text(tr('mark_manual')),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(tr('cancel'))),
                                  FilledButton(onPressed: () => Navigator.pop(dCtx, true), child: Text(tr('confirm'))),
                                ],
                              ),
                            );
                            if (ok != true) return;
                            await LocalDb.markPresent(
                              sessionId: widget.session.id,
                              studentId: st.studentId,
                              method: 'manual',
                            );
                          }
                          await _reloadData();
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
