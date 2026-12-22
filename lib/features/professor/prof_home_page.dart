import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/report_service.dart';
import '../settings/settings_page.dart';
import 'live_lecture_page.dart';

class ProfHomePage extends StatefulWidget {
  final VoidCallback onSwitchRole;
  const ProfHomePage({super.key, required this.onSwitchRole});

  @override
  State<ProfHomePage> createState() => _ProfHomePageState();
}

class _ProfHomePageState extends State<ProfHomePage> {
  List<University> _unis = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await LocalDb.getUniversities();
    if (mounted) setState(() => _unis = rows);
  }

  Future<void> _addUniversity() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('add_university')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('university_name')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('save'))),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    await LocalDb.addUniversity(name);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${tr('app_name')} • ${tr('universities')}'),
        actions: [
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => SettingsPage(onSwitchRole: widget.onSwitchRole)),
            ),
            icon: const Icon(Icons.settings_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addUniversity,
        backgroundColor: SajjilTheme.emeraldDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('add_university')),
      ),
      body: _unis.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(tr('no_universities'), textAlign: TextAlign.center),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _unis.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, i) {
                final u = _unis[i];
                return Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: Color(0x1F0F2544),
                      child: Icon(Icons.account_balance_rounded, color: SajjilTheme.navy),
                    ),
                    title: Text(u.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson),
                          onPressed: () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (dCtx) => AlertDialog(
                                content: Text(tr('confirm_delete')),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(tr('cancel'))),
                                  FilledButton(
                                    style: FilledButton.styleFrom(backgroundColor: SajjilTheme.crimson),
                                    onPressed: () => Navigator.pop(dCtx, true),
                                    child: Text(tr('delete')),
                                  ),
                                ],
                              ),
                            );
                            if (ok == true) {
                              await LocalDb.deleteUniversity(u.id);
                              await _load();
                            }
                          },
                        ),
                        const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                      ],
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => _SubjectsPage(university: u)),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _SubjectsPage extends StatefulWidget {
  final University university;
  const _SubjectsPage({required this.university});

  @override
  State<_SubjectsPage> createState() => _SubjectsPageState();
}

class _SubjectsPageState extends State<_SubjectsPage> {
  List<Subject> _subjects = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await LocalDb.getSubjects(widget.university.id);
    if (mounted) setState(() => _subjects = rows);
  }

  Future<void> _addSubject() async {
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('add_subject')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, autofocus: true, decoration: InputDecoration(labelText: tr('subject_name'))),
            const SizedBox(height: 10),
            TextField(controller: codeCtrl, decoration: InputDecoration(labelText: tr('subject_code'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
        ],
      ),
    );
    if (ok != true || nameCtrl.text.trim().isEmpty || codeCtrl.text.trim().isEmpty) return;
    await LocalDb.addSubject(widget.university.id, nameCtrl.text, codeCtrl.text);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.university.name)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addSubject,
        backgroundColor: SajjilTheme.emeraldDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('add_subject')),
      ),
      body: _subjects.isEmpty
          ? Center(child: Text(tr('no_subjects')))
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _subjects.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, i) {
                final s = _subjects[i];
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                      child: const Icon(Icons.menu_book_rounded, color: SajjilTheme.emeraldDark),
                    ),
                    title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(s.code),
                    trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => _SubjectDetailPage(subject: s)),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _SubjectDetailPage extends StatefulWidget {
  final Subject subject;
  const _SubjectDetailPage({required this.subject});

  @override
  State<_SubjectDetailPage> createState() => _SubjectDetailPageState();
}

class _SubjectDetailPageState extends State<_SubjectDetailPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  List<StudentRecord> _students = [];
  List<LectureSession> _sessions = [];
  Map<String, int> _counts = {};
  Map<String, int> _bonus = {};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final students = await LocalDb.getStudents(widget.subject.id);
    final sessions = await LocalDb.getSessions(widget.subject.id);
    final counts = await LocalDb.getPresentCounts(widget.subject.id);
    final bonus = await LocalDb.getAdjustmentTotals(widget.subject.id);
    if (mounted) {
      setState(() {
        _students = students;
        _sessions = sessions;
        _counts = counts;
        _bonus = bonus;
      });
    }
  }

  Future<void> _startNewLecture() async {
    final prevNote = _sessions.isNotEmpty ? _sessions.first.note : '';
    if (prevNote.isNotEmpty && mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('prev_note')),
          content: Text(prevNote),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ok')))],
        ),
      );
    }
    final s = await LocalDb.createSession(
      subjectId: widget.subject.id,
      code: SajjilSecurity.generateLectureCode(),
      secret: SajjilSecurity.generateSessionSecret(),
    );
    await _load();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => LiveLecturePage(subject: widget.subject, session: s)),
    );
    await _load();
  }

  Future<void> _addStudent() async {
    final nameCtrl = TextEditingController();
    final idCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('add_student')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, autofocus: true, decoration: InputDecoration(labelText: tr('name'))),
            const SizedBox(height: 10),
            TextField(
              controller: idCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('student_id'), helperText: tr('student_id_hint')),
            ),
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
    if (nameCtrl.text.trim().isEmpty || cleanId.length < 4 || cleanId.length > 20) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('err_id'))));
      }
      return;
    }
    await LocalDb.upsertStudent(widget.subject.id, cleanId, nameCtrl.text);
    await _load();
  }

  Future<void> _importExcel() async {
    try {
      final table = await ReportService.pickSpreadsheet();
      if (table == null || !mounted) return;
      final colCount = table.rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
      int idCol = 0;
      int nameCol = colCount > 1 ? 1 : 0;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setD) {
            final cols = List<int>.generate(colCount, (i) => i);
            return AlertDialog(
              title: Text(tr('map_columns')),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    value: idCol,
                    decoration: InputDecoration(labelText: tr('col_id')),
                    items: cols.map((c) => DropdownMenuItem(value: c, child: Text('${c + 1}: ${table.rows.first.length > c ? table.rows.first[c] : ""}'))).toList(),
                    onChanged: (v) => setD(() => idCol = v ?? 0),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    value: nameCol,
                    decoration: InputDecoration(labelText: tr('col_name')),
                    items: cols.map((c) => DropdownMenuItem(value: c, child: Text('${c + 1}: ${table.rows.first.length > c ? table.rows.first[c] : ""}'))).toList(),
                    onChanged: (v) => setD(() => nameCol = v ?? 0),
                  ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('import_btn'))),
              ],
            );
          },
        ),
      );

      if (confirmed != true) return;
      int imported = 0;
      for (final row in table.rows) {
        if (row.length <= idCol || row.length <= nameCol) continue;
        final cleanId = normalizeDigits(row[idCol]).replaceAll(RegExp(r'\D'), '');
        final name = row[nameCol].trim();
        if (cleanId.length >= 4 && cleanId.length <= 20 && name.isNotEmpty) {
          await LocalDb.upsertStudent(widget.subject.id, cleanId, name);
          imported++;
        }
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(imported > 0 ? tr('import_done').replaceAll('{n}', '$imported') : tr('import_none'))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${tr('err_generic')}: $e')));
      }
    }
  }

  Future<void> _addBonus(StudentRecord st) async {
    final ptsCtrl = TextEditingController();
    final rsnCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${tr('bonus')} • ${st.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ptsCtrl,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              decoration: InputDecoration(labelText: tr('bonus_hint')),
            ),
            const SizedBox(height: 10),
            TextField(controller: rsnCtrl, decoration: InputDecoration(labelText: tr('reason'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
        ],
      ),
    );
    if (ok != true) return;
    final pts = int.tryParse(normalizeDigits(ptsCtrl.text).trim()) ?? 0;
    if (pts == 0) return;
    await LocalDb.addAdjustment(
      subjectId: widget.subject.id,
      studentId: st.studentId,
      points: pts,
      reason: rsnCtrl.text,
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.subject.name} (${widget.subject.code})'),
        actions: [
          IconButton(
            tooltip: tr('export_excel'),
            onPressed: () async {
              try {
                await ReportService.exportSubjectExcel(widget.subject);
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                }
              }
            },
            icon: const Icon(Icons.download_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: SajjilTheme.emerald,
          unselectedLabelColor: Colors.white70,
          indicatorColor: SajjilTheme.emerald,
          tabs: [
            Tab(text: '${tr('lectures')} (${_sessions.length})'),
            Tab(text: '${tr('students')} (${_students.length})'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _startNewLecture,
        backgroundColor: SajjilTheme.emeraldDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.play_arrow_rounded),
        label: Text(tr('new_lecture')),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _sessions.isEmpty
              ? Center(child: Text(tr('no_lectures')))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _sessions.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final s = _sessions[i];
                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          backgroundColor: Color(0x1F10B981),
                          child: Icon(Icons.qr_code_2_rounded, color: SajjilTheme.emeraldDark),
                        ),
                        title: Text('${tr('lecture_code')}: ${s.code}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(fmtDateTime(s.startedAt)),
                        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => LiveLecturePage(subject: widget.subject, session: s)),
                          );
                          await _load();
                        },
                      ),
                    );
                  },
                ),
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _addStudent,
                        icon: const Icon(Icons.person_add_rounded),
                        label: Text(tr('add_student')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _importExcel,
                        icon: const Icon(Icons.upload_file_rounded),
                        label: Text(tr('import_excel')),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _students.isEmpty
                    ? Center(child: Text(tr('no_students')))
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _students.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final st = _students[i];
                          final c = _counts[st.studentId] ?? 0;
                          final b = _bonus[st.studentId] ?? 0;
                          return Card(
                            child: ListTile(
                              title: Text(st.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(
                                '${st.studentId} • ${tr('total_present')}: $c/${_sessions.length}'
                                '${b != 0 ? ' • ${b > 0 ? '+$b' : '$b'} pts' : ''}',
                              ),
                              trailing: IconButton(
                                tooltip: tr('bonus'),
                                icon: const Icon(Icons.star_outline_rounded, color: SajjilTheme.amber),
                                onPressed: () => _addBonus(st),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
