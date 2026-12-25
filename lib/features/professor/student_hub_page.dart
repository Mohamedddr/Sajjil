import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/supabase_service.dart';

/// Instant Global Student Finder across ALL universities & subjects!
/// Built so a professor feels the entire college is right in their hand.
class StudentHubPage extends StatefulWidget {
  final String initialQuery;
  const StudentHubPage({super.key, this.initialQuery = ''});

  @override
  State<StudentHubPage> createState() => _StudentHubPageState();
}

class _StudentHubPageState extends State<StudentHubPage> {
  late final TextEditingController _searchC;
  List<Map<String, Object?>> _results = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _searchC = TextEditingController(text: widget.initialQuery);
    _runSearch(widget.initialQuery);
  }

  @override
  void dispose() {
    _searchC.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String q) async {
    final rows = await LocalDb.searchAllStudents(q, limit: 60);
    if (mounted) {
      setState(() {
        _results = rows;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'البحث الشامل عن الطلاب' : 'Global Student Finder'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchC,
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchC.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _searchC.clear();
                          _runSearch('');
                        },
                      )
                    : null,
                hintText: ar ? 'اكتب اسم الطالب أو رقمه الجامعي...' : 'Name or university ID...',
              ),
              onChanged: (v) {
                setState(() {});
                _runSearch(v);
              },
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _results.isEmpty
                    ? Center(
                        child: Text(
                          ar ? 'مفيش طلاب مطابقين للبحث' : 'No matching students',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final r = _results[i];
                          final sid = '${r['student_id'] ?? ''}';
                          final name = '${r['name'] ?? sid}';
                          final subCnt = (r['subjects_count'] as int?) ?? 1;
                          final tag = '${r['bound_device_tag'] ?? ''}';
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                                child: Text(
                                  name.isNotEmpty ? name.characters.first : 'S',
                                  style: const TextStyle(color: SajjilTheme.emerald, fontWeight: FontWeight.w900),
                                ),
                              ),
                              title: Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
                              subtitle: Text(
                                '$sid • ${ar ? "$subCnt مواد" : "$subCnt courses"}${tag.isNotEmpty ? " • $tag" : ""}',
                              ),
                              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                              onTap: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => StudentProfileCardPage(
                                      studentId: sid,
                                      studentName: name,
                                    ),
                                  ),
                                );
                                await _runSearch(_searchC.text);
                              },
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

/// Unified 360° Student Card for the Professor:
///   - Attendance % across EVERY subject
///   - 1-Tap Bonus / Minus (+1, +2, -1, -2) synced to Supabase
///   - Bound device check + 1-Tap Unbind
///   - Private dated teacher notes
///   - Recent lecture timeline with 1-Tap mark present / unmark!
class StudentProfileCardPage extends StatefulWidget {
  final String studentId;
  final String studentName;

  const StudentProfileCardPage({
    super.key,
    required this.studentId,
    required this.studentName,
  });

  @override
  State<StudentProfileCardPage> createState() => _StudentProfileCardPageState();
}

class _StudentProfileCardPageState extends State<StudentProfileCardPage> {
  List<Map<String, Object?>> _subjects = [];
  List<Map<String, Object?>> _timeline = [];
  List<Map<String, Object?>> _notes = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final subs = await LocalDb.getStudentCrossSubjectStats(widget.studentId);
    final tl = await LocalDb.getStudentRecentLectures(widget.studentId, limit: 20);
    final notes = await LocalDb.getStudentNotes(widget.studentId);
    if (mounted) {
      setState(() {
        _subjects = subs;
        _timeline = tl;
        _notes = notes;
        _loading = false;
      });
    }
  }

  Future<void> _quickBonus(int pts) async {
    final ar = appLang.value == 'ar';
    if (_subjects.isEmpty) return;
    Map<String, Object?> target = _subjects.first;
    if (_subjects.length > 1) {
      final picked = await showModalBottomSheet<Map<String, Object?>>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(ar ? 'اختر المادة للتعديل' : 'Choose subject', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              ..._subjects.map(
                (s) => ListTile(
                  leading: const Icon(Icons.menu_book_rounded, color: SajjilTheme.emerald),
                  title: Text('${s['subject_name']}'),
                  subtitle: Text('${s['subject_code']}'),
                  onTap: () => Navigator.pop(ctx, s),
                ),
              ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      target = picked;
    }

    final subId = '${target['subject_id']}';
    final subName = '${target['subject_name']}';
    final subCode = '${target['subject_code']}';
    final id = LocalDb.newId();
    final now = DateTime.now().millisecondsSinceEpoch;
    final reason = pts > 0 ? (ar ? 'تقييم سريع' : 'Quick bonus') : (ar ? 'خصم سريع' : 'Quick deduction');

    await LocalDb.db.insert('adjustments', {
      'id': id,
      'subject_id': subId,
      'student_id': widget.studentId,
      'points': pts,
      'reason': reason,
      'created_at': now,
      'updated_at': now,
      'deleted': 0,
    });
    if (SupabaseService.isSignedIn) {
      await SupabaseService.pushAdjustment(
        id: id,
        subjectId: subId,
        subjectName: subName,
        subjectCode: subCode,
        studentId: widget.studentId,
        points: pts,
        reason: reason,
      );
    }
    HapticFeedback.lightImpact();
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ar
                ? 'تم تسجيل ${pts > 0 ? "+$pts" : "$pts"} في $subName ✓'
                : 'Recorded $pts in $subName ✓',
          ),
        ),
      );
    }
  }

  Future<void> _addNoteDialog() async {
    final ar = appLang.value == 'ar';
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'ملاحظة خاصة على الطالب' : 'Private Student Note'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 3,
          decoration: InputDecoration(
            hintText: ar ? 'مثال: متفوق، حضر بعذر، يحتاج متابعة...' : 'Type a private note...',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('save'))),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    await LocalDb.addStudentNote(widget.studentId, text);
    await _load();
  }

  Future<void> _unbindDevice(String subId, String subName) async {
    final ar = appLang.value == 'ar';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'فك ربط جهاز الطالب؟' : 'Unbind student device?'),
        content: Text(
          ar
              ? 'هيتم السماح للطالب يسجّل من تليفون جديد في مادة "$subName".'
              : 'Allow student to register a new phone in "$subName"?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('confirm'))),
        ],
      ),
    );
    if (ok != true) return;
    await LocalDb.unbindDeviceTag(subId, widget.studentId);
    final serverOk = await SupabaseService.unbindStudentDevice(widget.studentId);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            serverOk
                ? (ar ? 'تم فك ربط الجهاز محليًا وعلى السيرفر ✓' : 'Device unbound locally & on server ✓')
                : (ar ? 'تم فك ربط الجهاز محليًا ✓' : 'Device unbound locally ✓'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    int totalBonus = 0;
    for (final s in _subjects) {
      totalBonus += ((s['bonus_total'] as num?) ?? 0).toInt();
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.studentName),
        actions: [
          IconButton(
            tooltip: ar ? 'نسخ الرقم الجامعي' : 'Copy ID',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: widget.studentId));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(ar ? 'تم نسخ الرقم الجامعي ✓' : 'ID copied ✓')),
              );
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Header Card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 30,
                            backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                            child: Text(
                              widget.studentName.isNotEmpty ? widget.studentName.characters.first : 'S',
                              style: const TextStyle(color: SajjilTheme.emerald, fontSize: 26, fontWeight: FontWeight.w900),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(widget.studentName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                                Text('ID: ${widget.studentId}', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text('${_subjects.length} ${ar ? "مواد" : "courses"}', style: const TextStyle(fontSize: 11)),
                                    ),
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      backgroundColor: (totalBonus >= 0 ? SajjilTheme.emerald : SajjilTheme.crimson).withValues(alpha: 0.16),
                                      label: Text(
                                        '${totalBonus > 0 ? "+$totalBonus" : "$totalBonus"} ${ar ? "نقطة" : "pts"}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: totalBonus >= 0 ? SajjilTheme.emerald : SajjilTheme.crimson,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 1-Tap Quick Actions
                  Row(
                    children: [
                      Expanded(child: _QuickPtsBtn(label: '+1', color: SajjilTheme.emerald, onTap: () => _quickBonus(1))),
                      const SizedBox(width: 6),
                      Expanded(child: _QuickPtsBtn(label: '+2', color: SajjilTheme.emeraldDark, onTap: () => _quickBonus(2))),
                      const SizedBox(width: 6),
                      Expanded(child: _QuickPtsBtn(label: '-1', color: SajjilTheme.amber, onTap: () => _quickBonus(-1))),
                      const SizedBox(width: 6),
                      Expanded(child: _QuickPtsBtn(label: '-2', color: SajjilTheme.crimson, onTap: () => _quickBonus(-2))),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: _addNoteDialog,
                          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                          child: const Icon(Icons.note_add_rounded, size: 20),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Subjects Breakdown
                  Text(ar ? 'المواد ونِسب الحضور' : 'Subjects & Attendance', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  ..._subjects.map((s) {
                    final tot = (s['total_lectures'] as int?) ?? 0;
                    final pre = (s['present_count'] as int?) ?? 0;
                    final pct = tot > 0 ? pre / tot : 0.0;
                    final b = ((s['bonus_total'] as num?) ?? 0).toInt();
                    final tag = '${s['bound_device_tag'] ?? ''}';
                    final barC = pct >= 0.75 ? SajjilTheme.emerald : (pct >= 0.5 ? SajjilTheme.amber : SajjilTheme.crimson);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${s['subject_name']} (${s['subject_code']})',
                                      style: const TextStyle(fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  Text(
                                    '$pre/$tot (${(pct * 100).round()}%)',
                                    style: TextStyle(fontWeight: FontWeight.w900, color: barC),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              LinearProgressIndicator(value: pct, minHeight: 6, color: barC, borderRadius: BorderRadius.circular(99)),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Text('${s['university_name']} • ${b > 0 ? "+$b" : "$b"} pts',
                                      style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                  const Spacer(),
                                  if (tag.isNotEmpty)
                                    TextButton.icon(
                                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                      onPressed: () => _unbindDevice('${s['subject_id']}', '${s['subject_name']}'),
                                      icon: const Icon(Icons.phonelink_erase_rounded, size: 15),
                                      label: Text(ar ? 'فك ربط ($tag)' : 'Unbind ($tag)', style: const TextStyle(fontSize: 11)),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),

                  // Private Notes
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(ar ? 'ملاحظاتك الخاصة (${_notes.length})' : 'Private Notes (${_notes.length})',
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                      TextButton.icon(
                        onPressed: _addNoteDialog,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(ar ? 'إضافة' : 'Add'),
                      ),
                    ],
                  ),
                  if (_notes.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(ar ? 'لا توجد ملاحظات على هذا الطالب بعد' : 'No notes yet', textAlign: TextAlign.center),
                      ),
                    )
                  else
                    ..._notes.map(
                      (n) => Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: const Icon(Icons.sticky_note_2_outlined, color: SajjilTheme.amber),
                          title: Text('${n['text']}'),
                          subtitle: Text(fmtDateTime((n['created_at'] as int?) ?? 0), style: const TextStyle(fontSize: 11.5)),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson, size: 19),
                            onPressed: () async {
                              await LocalDb.deleteStudentNote('${n['id']}');
                              await _load();
                            },
                          ),
                        ),
                      ),
                    ),

                  // Recent Lectures Timeline
                  const SizedBox(height: 12),
                  Text(ar ? 'سجل المحاضرات الأخيرة' : 'Recent Lectures', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  ..._timeline.map((t) {
                    final sessionId = '${t['session_id']}';
                    final method = t['present_method'] as String?;
                    final isPresent = method != null && method.isNotEmpty;
                    final c = isPresent ? SajjilTheme.emerald : SajjilTheme.crimson;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: c.withValues(alpha: 0.16),
                          child: Icon(isPresent ? Icons.check_rounded : Icons.close_rounded, color: c, size: 20),
                        ),
                        title: Text('${t['subject_name']} • ${t['code']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                        subtitle: Text(
                          '${fmtDateTime((t['started_at'] as int?) ?? 0)} • ${isPresent ? method.toUpperCase() : (ar ? "غائب" : "Absent")}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: TextButton(
                          onPressed: () async {
                            if (isPresent) {
                              await LocalDb.unmarkPresent(sessionId, widget.studentId);
                              await LocalDbSignalV2.blacklistStudent(sessionId, widget.studentId);
                            } else {
                              await LocalDb.markPresent(
                                sessionId: sessionId,
                                studentId: widget.studentId,
                                method: 'manual',
                              );
                            }
                            await _load();
                          },
                          child: Text(isPresent ? (ar ? 'إلغاء' : 'Unmark') : (ar ? 'تحضير' : 'Mark')),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}

class _QuickPtsBtn extends StatelessWidget {
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickPtsBtn({required this.label, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: color.withValues(alpha: 0.18),
        foregroundColor: color,
        padding: const EdgeInsets.symmetric(vertical: 12),
        elevation: 0,
      ),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
    );
  }
}
