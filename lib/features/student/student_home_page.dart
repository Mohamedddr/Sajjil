import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/ble_service.dart';
import '../settings/settings_page.dart';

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

  bool _broadcasting = false;
  final _codeCtrl = TextEditingController();

  List<StudentCourse> _courses = [];
  List<StudentHistoryItem> _history = [];
  List<StudentExcuse> _excuses = [];

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    BleService.stopStudentBroadcast();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  Future<void> _init() async {
    final name = await LocalDb.getKv('stu_name') ?? '';
    final sid = await LocalDb.getKv('stu_id') ?? '';
    final dev = await LocalDb.getOrCreateDeviceId();
    final courses = await LocalDb.getStudentCourses();
    final history = await LocalDb.getStudentHistory();
    final excuses = await LocalDb.getExcuses();
    if (mounted) {
      setState(() {
        _name = name;
        _studentId = sid;
        _deviceId = dev;
        _courses = courses;
        _history = history;
        _excuses = excuses;
        _loaded = true;
      });
    }
  }

  Future<void> _saveProfile(String name, String id) async {
    await LocalDb.setKv('stu_name', name.trim());
    await LocalDb.setKv('stu_id', id.trim());
    await LocalDb.setKv('stu_saved_at', DateTime.now().millisecondsSinceEpoch.toString());
    await _init();
  }

  Future<void> _toggleBroadcast() async {
    if (_broadcasting) {
      await BleService.stopStudentBroadcast();
      await WakelockPlus.disable().catchError((_) {});
      if (mounted) setState(() => _broadcasting = false);
      return;
    }
    final code = normalizeDigits(_codeCtrl.text).trim();
    if (!RegExp(r'^\d{4}$').hasMatch(code)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('err_code'))));
      return;
    }
    if (!BleService.isMobile) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Use QR mode on desktop.')));
      return;
    }
    final perm = await BleService.requestPermissions();
    if (!perm) return;
    final btOn = await BleService.isBluetoothOn();
    if (!btOn) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('bt_off'))));
      return;
    }
    await WakelockPlus.enable().catchError((_) {});
    await BleService.startStudentBroadcast(code: code, studentId: _studentId, deviceId: _deviceId);
    await LocalDb.addStudentHistory('BLE Lecture', code, 'ble');
    await _init();
    if (mounted) setState(() => _broadcasting = true);
  }

  Future<void> _openQrScanner() async {
    final res = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(builder: (_) => const _QrScannerPage()),
    );
    if (res == null) return;
    await LocalDb.addStudentHistory(
      (res['sub'] as String?) ?? 'Lecture',
      (res['code'] as String?) ?? '----',
      'qr',
    );
    await _init();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('qr_verified'))));
    }
  }

  Future<void> _showEditProfileDialog() async {
    final lastSaved = int.tryParse(await LocalDb.getKv('stu_saved_at') ?? '') ?? 0;
    final elapsed = DateTime.now().millisecondsSinceEpoch - lastSaved;
    if (lastSaved > 0 && elapsed < SajjilSecurity.editCooldownMs) {
      final leftSec = ((SajjilSecurity.editCooldownMs - elapsed) / 1000).ceil();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${tr('cooldown_msg')} ${leftSec}s')),
        );
      }
      return;
    }
    final nameCtrl = TextEditingController(text: _name);
    final idCtrl = TextEditingController(text: _studentId);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('change_info')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: InputDecoration(labelText: tr('name'))),
            const SizedBox(height: 10),
            TextField(controller: idCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('student_id'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
        ],
      ),
    );
    if (ok != true) return;
    final cleanId = normalizeDigits(idCtrl.text).replaceAll(RegExp(r'\D'), '');
    if (nameCtrl.text.trim().isEmpty || cleanId.length < 4 || cleanId.length > 20) return;
    await _saveProfile(nameCtrl.text, cleanId);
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
        title: Text(tr('app_name')),
        actions: [
          IconButton(
            tooltip: tr('change_info'),
            onPressed: _showEditProfileDialog,
            icon: const Icon(Icons.badge_outlined),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => SettingsPage(onSwitchRole: widget.onSwitchRole)),
            ),
            icon: const Icon(Icons.settings_rounded),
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
    final tag = SajjilSecurity.shortDeviceTag(_deviceId);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
              child: const Icon(Icons.person_rounded, color: SajjilTheme.emeraldDark),
            ),
            title: Text(_name, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('ID: $_studentId • Device: $tag'),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _codeCtrl,
                  enabled: !_broadcasting,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 10),
                  decoration: InputDecoration(labelText: tr('enter_code'), counterText: ''),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _toggleBroadcast,
                  style: FilledButton.styleFrom(
                    backgroundColor: _broadcasting ? SajjilTheme.crimson : SajjilTheme.emeraldDark,
                    foregroundColor: Colors.white,
                  ),
                  icon: Icon(_broadcasting ? Icons.stop_rounded : Icons.bluetooth_searching_rounded),
                  label: Text(_broadcasting ? tr('stop') : tr('mark_ble')),
                ),
                if (_broadcasting) ...[
                  const SizedBox(height: 10),
                  Text(tr('broadcasting'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(tr('keep_open'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
                ],
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _openQrScanner,
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: Text(tr('scan_qr')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCoursesTab() {
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          final nameCtrl = TextEditingController();
          final hallCtrl = TextEditingController();
          int day = 0;
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setD) => AlertDialog(
                title: Text(tr('add_subject')),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: nameCtrl, decoration: InputDecoration(labelText: tr('subject_name'))),
                    const SizedBox(height: 8),
                    TextField(controller: hallCtrl, decoration: InputDecoration(labelText: tr('hall'))),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      value: day,
                      decoration: InputDecoration(labelText: tr('day')),
                      items: List.generate(7, (i) => DropdownMenuItem(value: i, child: Text(tr('d$i')))),
                      onChanged: (v) => setD(() => day = v ?? 0),
                    ),
                  ],
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
                ],
              ),
            ),
          );
          if (ok == true && nameCtrl.text.trim().isNotEmpty) {
            await LocalDb.addStudentCourse(nameCtrl.text, hallCtrl.text, day, -1);
            await _init();
          }
        },
        child: const Icon(Icons.add_rounded),
      ),
      body: _courses.isEmpty
          ? Center(child: Text(tr('no_subjects')))
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _courses.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final c = _courses[i];
                final dayTxt = c.day >= 0 && c.day <= 6 ? tr('d${c.day}') : '';
                return Card(
                  child: ListTile(
                    title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text([dayTxt, c.hall].where((e) => e.isNotEmpty).join(' • ')),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson),
                      onPressed: () async {
                        await LocalDb.deleteStudentCourse(c.id);
                        await _init();
                      },
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildHistoryTab() {
    if (_history.isEmpty) return Center(child: Text(tr('no_history')));
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _history.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final h = _history[i];
        return Card(
          child: ListTile(
            leading: Icon(
              h.method == 'qr' ? Icons.qr_code_2_rounded : Icons.bluetooth_connected_rounded,
              color: SajjilTheme.emeraldDark,
            ),
            title: Text(h.subjectName, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${h.lectureCode} • ${fmtDateTime(h.checkedAt)} • ${h.method.toUpperCase()}'),
          ),
        );
      },
    );
  }

  Widget _buildExcusesTab() {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final subCtrl = TextEditingController();
          final detCtrl = TextEditingController();
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(tr('add_excuse')),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: subCtrl, decoration: InputDecoration(labelText: tr('excuse_subject'))),
                  const SizedBox(height: 8),
                  TextField(controller: detCtrl, maxLines: 3, decoration: InputDecoration(labelText: tr('excuse_note'))),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
              ],
            ),
          );
          if (ok == true && subCtrl.text.trim().isNotEmpty && detCtrl.text.trim().isNotEmpty) {
            await LocalDb.addExcuse(subCtrl.text, detCtrl.text);
            await _init();
          }
        },
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('add_excuse')),
      ),
      body: _excuses.isEmpty
          ? Center(child: Text(tr('no_excuses')))
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _excuses.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final ex = _excuses[i];
                return Card(
                  child: ListTile(
                    title: Text(ex.subjectName, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${ex.details}\n${tr('pending_sync')}'),
                  ),
                );
              },
            ),
    );
  }
}

class _StudentRegistrationView extends StatefulWidget {
  final Future<void> Function(String name, String id) onSave;
  const _StudentRegistrationView({required this.onSave});

  @override
  State<_StudentRegistrationView> createState() => _StudentRegistrationViewState();
}

class _StudentRegistrationViewState extends State<_StudentRegistrationView> {
  final _nameCtrl = TextEditingController();
  final _idCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _idCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
                    const SizedBox(height: 16),
                    TextField(controller: _nameCtrl, decoration: InputDecoration(labelText: tr('name'))),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _idCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: tr('student_id'), helperText: tr('student_id_hint')),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: () {
                        final cleanId = normalizeDigits(_idCtrl.text).replaceAll(RegExp(r'\D'), '');
                        if (_nameCtrl.text.trim().isEmpty || cleanId.length < 4 || cleanId.length > 20) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('err_id'))));
                          return;
                        }
                        widget.onSave(_nameCtrl.text, cleanId);
                      },
                      child: Text(tr('save')),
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

class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('scan_qr'))),
      body: MobileScanner(
        onDetect: (capture) {
          if (_handled) return;
          for (final code in capture.barcodes) {
            final raw = code.rawValue;
            if (raw == null) continue;
            final parsed = SajjilSecurity.parseQrPayload(raw);
            if (parsed != null) {
              _handled = true;
              Navigator.of(context).pop(parsed);
              return;
            }
          }
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('qr_invalid'))));
        },
      ),
    );
  }
}
