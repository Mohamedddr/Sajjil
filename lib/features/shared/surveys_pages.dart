import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/supabase_service.dart';

/// Real live Surveys system wired straight to Supabase `public.surveys` & `public.survey_responses`!
class ProfSurveysPage extends StatefulWidget {
  final Subject subject;
  const ProfSurveysPage({super.key, required this.subject});

  @override
  State<ProfSurveysPage> createState() => _ProfSurveysPageState();
}

class _ProfSurveysPageState extends State<ProfSurveysPage> {
  List<Map<String, dynamic>> _surveys = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = SupabaseService.isSignedIn
        ? await SupabaseService.fetchProfSurveys(widget.subject.id)
        : <Map<String, dynamic>>[];
    if (mounted) {
      setState(() {
        _surveys = list;
        _loading = false;
      });
    }
  }

  Future<void> _createSurvey() async {
    final ar = appLang.value == 'ar';
    if (!SupabaseService.isSignedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'سجّل دخول من الإعدادات ← الحساب والسحابة لإنشاء استبيان حي' : 'Sign in first to create live surveys')),
      );
      return;
    }
    final titleC = TextEditingController();
    final optC = TextEditingController(text: ar ? 'ممتاز\nجيد جدًا\nجيد\nمحتاج تحسين' : 'Excellent\nVery Good\nGood\nNeeds Work');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'استبيان حي جديد' : 'New Live Survey'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleC, decoration: InputDecoration(labelText: ar ? 'السؤال / العنوان' : 'Question / Title')),
            const SizedBox(height: 10),
            TextField(
              controller: optC,
              maxLines: 4,
              decoration: InputDecoration(labelText: ar ? 'الاختيارات (سطر لكل اختيار)' : 'Options (one per line)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'نشر للطلاب' : 'Publish')),
        ],
      ),
    );
    if (ok != true || titleC.text.trim().isEmpty) return;
    final options = optC.text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (options.isEmpty) return;
    final saved = await SupabaseService.createSurveyRemote(
      subjectId: widget.subject.id,
      subjectName: widget.subject.name,
      subjectCode: widget.subject.code,
      title: titleC.text,
      options: options,
    );
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(saved ? (ar ? 'تم نشر الاستبيان على Supabase ✓' : 'Survey published ✓') : (ar ? 'فشل النشر — تحقق من الاتصال' : 'Failed'))),
      );
    }
  }

  Future<void> _showResults(Map<String, dynamic> sv) async {
    final ar = appLang.value == 'ar';
    final counts = await SupabaseService.fetchSurveyResults('${sv['id']}');
    final total = counts.values.fold<int>(0, (a, b) => a + b);
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${sv['title']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              Text('${ar ? "إجمالي الإجابات:" : "Total votes:"} $total', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 14),
              if (counts.isEmpty)
                Text(ar ? 'لا توجد إجابات بعد' : 'No responses yet', textAlign: TextAlign.center)
              else
                ...counts.entries.map((e) {
                  final pct = total == 0 ? 0.0 : e.value / total;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text('${e.value} (${(pct * 100).round()}%)'),
                          ],
                        ),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(value: pct, color: SajjilTheme.emerald, minHeight: 8, borderRadius: BorderRadius.circular(99)),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(title: Text('${ar ? "الاستبيانات" : "Surveys"} • ${widget.subject.code}')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createSurvey,
        backgroundColor: SajjilTheme.emeraldDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_chart_rounded),
        label: Text(ar ? 'استبيان جديد' : 'New Survey'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !SupabaseService.isSignedIn
              ? Center(child: Text(ar ? 'سجّل دخول من الإعدادات لعرض ونشر الاستبيانات الحية' : 'Sign in to manage live surveys', textAlign: TextAlign.center))
              : _surveys.isEmpty
                  ? Center(child: Text(ar ? 'لا توجد استبيانات بعد' : 'No surveys yet'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _surveys.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final s = _surveys[i];
                        final active = s['active'] == true;
                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.poll_rounded, color: SajjilTheme.emerald),
                            title: Text('${s['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Text(active ? (ar ? 'مفتوح للطلاب — اضغط لعرض النتائج' : 'Open — tap for results') : (ar ? 'مغلق' : 'Closed')),
                            trailing: Switch(
                              value: active,
                              onChanged: (v) async {
                                setState(() => s['active'] = v);
                                await SupabaseService.toggleSurveyActive('${s['id']}', v);
                              },
                            ),
                            onTap: () => _showResults(s),
                          ),
                        );
                      },
                    ),
    );
  }
}

class StudentSurveysPage extends StatefulWidget {
  final String studentId;
  const StudentSurveysPage({super.key, required this.studentId});

  @override
  State<StudentSurveysPage> createState() => _StudentSurveysPageState();
}

class _StudentSurveysPageState extends State<StudentSurveysPage> {
  List<Map<String, dynamic>> _surveys = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // Automatically loads surveys across ALL courses enrolled by University ID!
    var rows = await SupabaseService.fetchAllStudentSurveys(widget.studentId);
    if (rows.isEmpty) {
      final courses = await LocalDb.getStudentCourses();
      final codes = courses.map((c) => c.hall.trim()).where((s) => s.isNotEmpty).toList();
      if (codes.isNotEmpty) {
        rows = await SupabaseService.fetchStudentSurveys(shareCodes: codes, studentId: widget.studentId);
      }
    }
    if (mounted) {
      setState(() {
        _surveys = rows;
        _loading = false;
      });
    }
  }

  Future<void> _answer(Map<String, dynamic> sv) async {
    final ar = appLang.value == 'ar';
    final qs = (sv['questions'] as List?) ?? [];
    final first = qs.isNotEmpty ? Map<String, dynamic>.from(qs.first as Map) : <String, dynamic>{};
    final opts = ((first['options'] as List?) ?? []).map((e) => '$e').where((s) => s.trim().isNotEmpty).toList();
    if (opts.isEmpty) {
      opts.addAll(['ممتاز', 'جيد', 'مقبول']);
    }
    String selected = opts.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('${sv['title']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: opts
                .map(
                  (o) => ListTile(
                    title: Text(o),
                    leading: Icon(
                      selected == o ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                      color: selected == o ? SajjilTheme.emerald : Colors.grey,
                    ),
                    onTap: () => setD(() => selected = o),
                  ),
                )
                .toList(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'إرسال' : 'Submit')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await SupabaseService.answerSurvey(
      surveyId: '${sv['id']}',
      studentId: widget.studentId,
      answers: {'choice': selected},
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(title: Text(ar ? 'الاستبيانات المفتوحة' : 'Open Surveys')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _surveys.isEmpty
              ? Center(child: Text(ar ? 'لا توجد استبيانات مفتوحة لموادك حالياً' : 'No open surveys right now'))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _surveys.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final sv = _surveys[i];
                    final answered = sv['answered'] == true;
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          answered ? Icons.check_circle_rounded : Icons.poll_rounded,
                          color: answered ? SajjilTheme.emerald : SajjilTheme.amber,
                        ),
                        title: Text('${sv['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text('${sv['subject'] ?? ''} • ${answered ? (ar ? "تمت الإجابة ✓" : "Answered") : (ar ? "اضغط للمشاركة" : "Tap to answer")}'),
                        onTap: answered ? null : () => _answer(sv),
                      ),
                    );
                  },
                ),
    );
  }
}
