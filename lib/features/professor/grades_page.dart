import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/entitlement_service.dart';
import '../../services/report_service.dart';
import '../../services/supabase_service.dart';

/// Private Grade Drop (Doctor -> Each student sees ONLY their own grade by University ID!)
/// Includes Smart Pre-Flight Audit before publishing so zero embarrassing mistakes happen.
class GradesPage extends StatefulWidget {
  final Subject subject;
  const GradesPage({super.key, required this.subject});

  @override
  State<GradesPage> createState() => _GradesPageState();
}

class _GradesPageState extends State<GradesPage> {
  List<Map<String, dynamic>> _sheets = [];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final rows = SupabaseService.isSignedIn
        ? await SupabaseService.listSubjectGradeSheets(widget.subject.id)
        : <Map<String, dynamic>>[];
    if (mounted) {
      setState(() {
        _sheets = rows;
        _loading = false;
      });
    }
  }

  Future<void> _importAndPublish() async {
    final ar = appLang.value == 'ar';
    if (!EntitlementService.canUse('grades')) {
      await EntitlementService.showProUpgradeSheet(
        context,
        featureName: ar ? 'توزيع الدرجات الخاصة (Excel)' : 'Private Grades Drop',
        featureKey: 'grades',
      );
      return;
    }
    if (!SupabaseService.isSignedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'سجّل دخول الأول عشان ترفع الدرجات الخاصة للطلبة.' : 'Sign in first to publish grades.')),
      );
      return;
    }

    ImportTable? table;
    try {
      table = await ReportService.pickSpreadsheet();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: SajjilTheme.crimson, content: Text(ar ? 'فشل قراءة الملف: $e' : 'Read error: $e', style: const TextStyle(color: Colors.white))),
        );
      }
      return;
    }
    if (table == null || !mounted) return;
    final parsedTable = table;
    if (parsedTable.rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'الملف فاضي — مفيش صفوف درجات.' : 'File is empty.')),
      );
      return;
    }
    final colCount = parsedTable.rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    if (colCount < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'الملف لازم يكون فيه عمودين على الأقل: الرقم الجامعي والدرجة.' : 'Need at least 2 columns: ID & Score.')),
      );
      return;
    }

    String sampleOf(int c) {
      final samples = <String>[];
      for (final r in parsedTable.rows.take(8)) {
        if (c < r.length && r[c].trim().isNotEmpty) {
          final t = r[c].trim();
          samples.add(t.length > 14 ? '${t.substring(0, 14)}…' : t);
          if (samples.length == 2) break;
        }
      }
      return samples.isEmpty ? '—' : samples.join(' | ');
    }

    final detected = ReportService.detectGradeColumns(parsedTable.rows);
    final titleC = TextEditingController(text: ar ? 'ميدتيرم' : 'Midterm');
    final maxC = TextEditingController(text: '20');
    int idCol = detected.idCol.clamp(0, colCount - 1);
    int scoreCol = detected.scoreCol.clamp(0, colCount - 1);
    int noteCol = -1;

    int countValid(int idC, int scC) {
      final seen = <String>{};
      for (final row in parsedTable.rows) {
        if (row.length <= idC || row.length <= scC) continue;
        final sid = normalizeDigits(row[idC]).replaceAll(RegExp(r'\D'), '');
        final score = double.tryParse(normalizeDigits(row[scC]).replaceAll(',', '.').trim());
        if (sid.length >= 4 && sid.length <= 20 && score != null) {
          seen.add(sid);
        }
      }
      return seen.length;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final validCount = countValid(idCol, scoreCol);
          return AlertDialog(
            title: Text(ar ? 'إعداد توزيع الدرجات السري' : 'Configure Private Grades'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(controller: titleC, decoration: InputDecoration(labelText: ar ? 'عنوان التقييم (مثلاً: ميدتيرم)' : 'Title')),
                  const SizedBox(height: 8),
                  TextField(
                    controller: maxC,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: ar ? 'الدرجة النهائية' : 'Max Score'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    initialValue: idCol,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: ar ? 'عمود الرقم الجامعي' : 'Student ID column'),
                    items: List.generate(colCount, (c) => DropdownMenuItem(value: c, child: Text('${ar ? "عمود" : "Col"} ${c + 1}: ${sampleOf(c)}', overflow: TextOverflow.ellipsis))),
                    onChanged: (v) => setD(() => idCol = v ?? 0),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: scoreCol,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: ar ? 'عمود الدرجة' : 'Score column'),
                    items: List.generate(colCount, (c) => DropdownMenuItem(value: c, child: Text('${ar ? "عمود" : "Col"} ${c + 1}: ${sampleOf(c)}', overflow: TextOverflow.ellipsis))),
                    onChanged: (v) => setD(() => scoreCol = v ?? 1),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: noteCol,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: ar ? 'عمود ملاحظة (اختياري)' : 'Note column (optional)'),
                    items: [
                      DropdownMenuItem(value: -1, child: Text(ar ? 'بدون ملاحظات' : 'None')),
                      ...List.generate(colCount, (c) => DropdownMenuItem(value: c, child: Text('${ar ? "عمود" : "Col"} ${c + 1}: ${sampleOf(c)}', overflow: TextOverflow.ellipsis))),
                    ],
                    onChanged: (v) => setD(() => noteCol = v ?? -1),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: (validCount > 0 ? SajjilTheme.emerald : SajjilTheme.crimson).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      ar ? 'درجات صالحة جاهزة للمراجعة: $validCount' : 'Valid rows detected: $validCount',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: validCount > 0 ? SajjilTheme.emerald : SajjilTheme.crimson,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
              FilledButton(onPressed: validCount == 0 ? null : () => Navigator.pop(ctx, true), child: Text(ar ? 'مراجعة قبل الإرسال' : 'Review')),
            ],
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;

    final maxScore = double.tryParse(normalizeDigits(maxC.text).trim()) ?? 0;
    if (titleC.text.trim().isEmpty || maxScore <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'اكتب عنوان ودرجة نهائية صحيحة.' : 'Enter valid title and max score.')),
      );
      return;
    }

    // Smart Pre-Flight Audit (prevents duplicate IDs, out-of-range grades, typos!)
    final roster = await LocalDb.getStudents(widget.subject.id);
    final enrolledIds = roster.map((s) => s.studentId).toSet();
    final seen = <String>{};
    final validRows = <Map<String, dynamic>>[];
    int dupes = 0;
    int badScore = 0;
    int notInRoster = 0;

    for (final row in table.rows) {
      if (row.length <= idCol || row.length <= scoreCol) continue;
      final sid = normalizeDigits(row[idCol]).replaceAll(RegExp(r'\D'), '');
      final rawScore = normalizeDigits(row[scoreCol]).replaceAll(',', '.').trim();
      final score = double.tryParse(rawScore);
      if (sid.length < 4 || sid.length > 20 || score == null) continue; // skip header row cleanly

      if (score < 0 || score > maxScore) {
        badScore++;
        continue;
      }
      if (!seen.add(sid)) {
        dupes++;
        continue;
      }
      if (enrolledIds.isNotEmpty && !enrolledIds.contains(sid)) {
        notInRoster++;
      }
      final note = (noteCol >= 0 && row.length > noteCol) ? row[noteCol].trim() : '';
      validRows.add({'student_id': sid, 'score': score, 'note': note});
    }

    if (validRows.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ar ? 'مفيش صفوف صالحة في الملف — راجع اختيار الأعمدة.' : 'No valid rows found.')),
        );
      }
      return;
    }

    final avg = validRows.fold<double>(0, (a, b) => a + (b['score'] as double)) / validRows.length;
    if (!mounted) return;
    final sendNow = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'نتيجة المراجعة الذكية ✓' : 'Pre-Flight Check'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('• ${ar ? "درجات صالحة جاهزة للإرسال:" : "Valid rows:"} ${validRows.length}', style: const TextStyle(fontWeight: FontWeight.w800, color: SajjilTheme.emerald)),
            Text('• ${ar ? "المتوسط:" : "Average:"} ${avg.toStringAsFixed(2)} / $maxScore'),
            if (dupes > 0) Text('• ${ar ? "تم تجاهل أرقام مكررة:" : "Duplicates skipped:"} $dupes', style: const TextStyle(color: SajjilTheme.amber)),
            if (badScore > 0) Text('• ${ar ? "درجات خارج النطاق (مرفوضة):" : "Out of range:"} $badScore', style: const TextStyle(color: SajjilTheme.crimson)),
            if (notInRoster > 0) Text('• ${ar ? "طلاب مش في قائمة المادة:" : "Not in roster:"} $notInRoster', style: const TextStyle(color: SajjilTheme.amber)),
            const SizedBox(height: 10),
            Text(
              ar ? 'كل طالب هيشوف درجته هو لوحده فقط برقمه الجامعي.' : 'Each student sees ONLY their own grade.',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: SajjilTheme.emeraldDark, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.lock_rounded, size: 17),
            label: Text(ar ? 'إرسال سري الآن' : 'Publish Privately'),
          ),
        ],
      ),
    );
    if (sendNow != true) return;

    setState(() => _busy = true);
    try {
      final res = await SupabaseService.publishGradeSheet(
        subjectId: widget.subject.id,
        subjectName: widget.subject.name,
        subjectCode: widget.subject.code,
        title: titleC.text.trim(),
        maxScore: maxScore,
        rows: validRows,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res != null && res['ok'] == true
                  ? (ar ? 'تم نشر ${res['inserted']} درجة بسرية تامة ✓' : 'Published ${res['inserted']} grades ✓')
                  : (ar ? 'تعذّر النشر — تأكد من النت وجرب تاني' : 'Publish failed'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(title: Text('${ar ? "الدرجات الخاصة" : "Private Grades"} • ${widget.subject.code}')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _importAndPublish,
        backgroundColor: SajjilTheme.emeraldDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.upload_file_rounded),
        label: Text(_busy ? '...' : (ar ? 'رفع ملف Excel' : 'Upload Excel')),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: SajjilTheme.cobalt.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: SajjilTheme.cobalt.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      ar
                          ? 'ارفع ملف Excel فيه الرقم الجامعي والدرجة — بنراجعه تلقائيًا من الأخطاء والتكرار، وبعدين كل طالب بيشوف درجته هو لوحده في خصوصية تامة!'
                          : 'Upload Excel with ID + Score. Each student sees ONLY their own grade privately!',
                      style: const TextStyle(fontSize: 12.5, height: 1.45),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_sheets.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(ar ? 'لسه مفيش شيتات درجات منشورة للمادة دي.' : 'No grade sheets published yet.', textAlign: TextAlign.center),
                      ),
                    )
                  else
                    ..._sheets.map((s) {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: Color(0x222DD4BF),
                            child: Icon(Icons.lock_outline_rounded, color: SajjilTheme.emerald),
                          ),
                          title: Text('${s['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text(
                            ar
                                ? '${s['count']} طالب • متوسط ${s['avg'] ?? 0} / ${s['max_score']}'
                                : '${s['count']} students • avg ${s['avg'] ?? 0} / ${s['max_score']}',
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson),
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: Text(ar ? 'حذف شيت الدرجات؟' : 'Delete sheet?'),
                                  content: Text('${s['title']}'),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
                                    FilledButton(
                                      style: FilledButton.styleFrom(backgroundColor: SajjilTheme.crimson, foregroundColor: Colors.white),
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: Text(tr('delete')),
                                    ),
                                  ],
                                ),
                              );
                              if (ok == true) {
                                await SupabaseService.deleteGradeSheet('${s['id']}');
                                await _load();
                              }
                            },
                          ),
                        ),
                      );
                    }),
                  const SizedBox(height: 80),
                ],
              ),
            ),
    );
  }
}
