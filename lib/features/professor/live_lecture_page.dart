import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/ble_service.dart';
import '../../services/report_service.dart';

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
  Timer? _qrTimer;
  int _secLeft = SajjilSecurity.qrWindowSeconds;
  String _qrData = '';

  bool _scanning = false;
  final List<int> _recentSignals = [];
  final List<String> _alerts = [];
  final Map<String, String> _deviceToStudent = {};

  List<StudentRecord> _students = [];
  Map<String, AttendanceEntry> _presentMap = {};
  late final TextEditingController _noteCtrl;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _noteCtrl = TextEditingController(text: widget.session.note);
    _refreshQr();
    _qrTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = SajjilSecurity.secondsLeftInSlot();
      if (left >= _secLeft || _qrData.isEmpty) {
        _refreshQr();
      }
      if (mounted) setState(() => _secLeft = left);
    });
    _reloadData();
    WakelockPlus.enable().catchError((_) {});
  }

  @override
  void dispose() {
    _qrTimer?.cancel();
    _tabs.dispose();
    _noteCtrl.dispose();
    BleService.stopProfessorScan();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  void _refreshQr() {
    _qrData = SajjilSecurity.buildQrPayload(
      sessionId: widget.session.id,
      subjectName: widget.subject.name,
      code: widget.session.code,
      secret: widget.session.secret,
    );
  }

  Future<void> _reloadData() async {
    final students = await LocalDb.getStudents(widget.subject.id);
    final att = await LocalDb.getAttendance(widget.session.id);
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
        _presentMap = map;
      });
    }
  }

  Future<void> _toggleScan() async {
    if (_scanning) {
      await BleService.stopProfessorScan();
      if (mounted) setState(() => _scanning = false);
      return;
    }
    if (!BleService.isMobile) {
      _pushAlert('BLE requires Android/iOS — use Dynamic QR tab on desktop.');
      return;
    }
    final okPerm = await BleService.requestPermissions();
    if (!okPerm) {
      _pushAlert('Bluetooth permission denied.');
      return;
    }
    final btOn = await BleService.isBluetoothOn();
    if (!btOn) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('bt_off'))));
      }
      return;
    }

    setState(() => _scanning = true);
    await BleService.startProfessorScan(
      onSignal: (code, studentId, deviceTag, _) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        _recentSignals.add(nowMs);
        _recentSignals.removeWhere((t) => nowMs - t > 10000);

        if (code != widget.session.code) {
          _pushAlert('${tr('wrong_code')}: $studentId ($code)');
          return;
        }

        final student = _students.where((s) => s.studentId == studentId).firstOrNull;
        if (student == null) {
          _pushAlert('${tr('unknown_student')}: $studentId');
          return;
        }

        // Anti-buddy-punching: flag same physical device trying two IDs in one session
        final prevId = _deviceToStudent[deviceTag];
        if (prevId != null && prevId != studentId) {
          _pushAlert('${tr('duplicate_device')}: $deviceTag ($prevId & $studentId)');
          return;
        }

        if (!_presentMap.containsKey(studentId)) {
          _deviceToStudent[deviceTag] = studentId;
          await LocalDb.markPresent(
            sessionId: widget.session.id,
            studentId: studentId,
            method: 'ble',
            deviceTag: deviceTag,
          );
          if (student.boundDeviceTag.isEmpty) {
            await LocalDb.bindDeviceTag(widget.subject.id, studentId, deviceTag);
          }
          await _reloadData();
        } else if (mounted) {
          setState(() {});
        }
      },
    );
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

  Future<void> _exportPdf() async {
    try {
      await ReportService.shareSessionPdf(subject: widget.subject, session: widget.session);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${tr('err_generic')}: $e')));
      }
    }
  }

  Future<void> _saveNote() async {
    await LocalDb.updateSessionNote(widget.session.id, _noteCtrl.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('save'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final presentStudents = _students.where((s) => _presentMap.containsKey(s.studentId)).toList();
    final absentStudents = _students.where((s) => !_presentMap.containsKey(s.studentId)).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.subject.name} • ${widget.session.code}'),
        actions: [
          IconButton(
            tooltip: tr('share_pdf'),
            onPressed: _exportPdf,
            icon: const Icon(Icons.picture_as_pdf_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: SajjilTheme.emerald,
          unselectedLabelColor: Colors.white70,
          indicatorColor: SajjilTheme.emerald,
          isScrollable: true,
          tabs: [
            Tab(icon: const Icon(Icons.qr_code_2_rounded), text: tr('qr_tab')),
            Tab(icon: const Icon(Icons.radar_rounded), text: tr('ble_tab')),
            Tab(text: '${tr('present')} (${presentStudents.length})'),
            Tab(text: '${tr('absent')} (${absentStudents.length})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _buildQrTab(),
          _buildBleTab(),
          _buildListTab(presentStudents, isPresent: true),
          _buildListTab(absentStudents, isPresent: false),
        ],
      ),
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
                        widget.session.code,
                        style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w900, letterSpacing: 6),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: SajjilTheme.emerald, width: 3),
                        ),
                        child: QrImageView(
                          data: _qrData,
                          version: QrVersions.auto,
                          size: 240,
                        ),
                      ),
                      const SizedBox(height: 14),
                      LinearProgressIndicator(
                        value: _secLeft / SajjilSecurity.qrWindowSeconds,
                        color: SajjilTheme.emerald,
                        minHeight: 7,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${tr('qr_rotates')} ($_secLeft s)',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('note_next'), style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _noteCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton.tonalIcon(
                          onPressed: _saveNote,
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

  Widget _buildBleTab() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final last10 = _recentSignals.where((t) => nowMs - t <= 10000).length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text(
                  widget.session.code,
                  style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w900, letterSpacing: 6),
                ),
                const SizedBox(height: 8),
                Text(
                  '${tr('signals')}: $last10',
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _toggleScan,
                  style: FilledButton.styleFrom(
                    backgroundColor: _scanning ? SajjilTheme.crimson : SajjilTheme.emeraldDark,
                    foregroundColor: Colors.white,
                  ),
                  icon: Icon(_scanning ? Icons.stop_rounded : Icons.radar_rounded),
                  label: Text(_scanning ? tr('stop_scan') : tr('start_scan')),
                ),
                if (_scanning) ...[
                  const SizedBox(height: 12),
                  Text(tr('scanning'), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '${tr('alerts')} (${_alerts.length})',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        if (_alerts.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '—',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          )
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

  Widget _buildListTab(List<StudentRecord> list, {required bool isPresent}) {
    if (list.isEmpty) {
      return Center(
        child: Text(
          isPresent ? '0' : tr('ok'),
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final st = list[i];
        final entry = _presentMap[st.studentId];
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: (isPresent ? SajjilTheme.emerald : SajjilTheme.crimson).withValues(alpha: 0.15),
              child: Icon(
                isPresent ? Icons.check_rounded : Icons.close_rounded,
                color: isPresent ? SajjilTheme.emeraldDark : SajjilTheme.crimson,
              ),
            ),
            title: Text(st.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
              isPresent && entry != null
                  ? '${st.studentId} • ${entry.method.toUpperCase()}'
                  : st.studentId,
            ),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (dCtx) => AlertDialog(
                  content: Text(isPresent ? tr('remove_attendance') : tr('mark_manual')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(tr('cancel'))),
                    FilledButton(onPressed: () => Navigator.pop(dCtx, true), child: Text(tr('confirm'))),
                  ],
                ),
              );
              if (ok != true) return;
              if (isPresent) {
                await LocalDb.unmarkPresent(widget.session.id, st.studentId);
              } else {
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
    );
  }
}
