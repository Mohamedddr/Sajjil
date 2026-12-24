import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../services/supabase_service.dart';

/// Student Private Grades & Lecture Alerts Page:
///   - ONLY shows grades matching this exact student's University ID
///   - Shows active cancel/delay/reminder alerts posted by their professors (auto-expire in 7d)
class StudentGradesPage extends StatefulWidget {
  final String studentId;
  const StudentGradesPage({super.key, required this.studentId});

  @override
  State<StudentGradesPage> createState() => _StudentGradesPageState();
}

class _StudentGradesPageState extends State<StudentGradesPage> {
  List<Map<String, dynamic>> _grades = [];
  List<Map<String, dynamic>> _alerts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final results = await Future.wait([
      SupabaseService.fetchStudentGrades(widget.studentId),
      SupabaseService.fetchStudentAnnouncements(widget.studentId),
    ]);
    if (mounted) {
      setState(() {
        _grades = results[0];
        _alerts = results[1];
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'درجاتي وإشعارات المحاضرات' : 'My Grades & Alerts'),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_alerts.isNotEmpty) ...[
                    Text(ar ? 'إشعارات الدكاترة' : 'Professor Alerts', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    ..._alerts.map((a) {
                      final kind = '${a['kind']}';
                      final c = kind == 'cancelled' ? SajjilTheme.crimson : (kind == 'delayed' ? SajjilTheme.amber : SajjilTheme.cobaltSky);
                      final lbl = kind == 'cancelled'
                          ? (ar ? 'محاضرة ملغية' : 'Cancelled')
                          : (kind == 'delayed' ? (ar ? 'تأجيل' : 'Delayed') : (ar ? 'تنبيه' : 'Notice'));
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: c.withValues(alpha: 0.16),
                            child: Icon(
                              kind == 'cancelled' ? Icons.event_busy_rounded : (kind == 'delayed' ? Icons.schedule_rounded : Icons.campaign_rounded),
                              color: c,
                            ),
                          ),
                          title: Text('${a['subject_name']} • $lbl', style: TextStyle(fontWeight: FontWeight.w800, color: c, fontSize: 13.5)),
                          subtitle: Text('${a['message']}'),
                        ),
                      );
                    }),
                    const SizedBox(height: 16),
                  ],
                  Text(ar ? 'درجاتي السرية (${_grades.length})' : 'My Private Grades (${_grades.length})', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  if (_grades.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          ar
                              ? 'لسه مفيش درجات منشورة على رقمك الجامعي (${widget.studentId}).\nأول ما الدكتور يرفع ملف الدرجات، درجتك إنت بس هتظهر هنا في خصوصية تامة.'
                              : 'No grades published yet for ${widget.studentId}.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    ..._grades.map((g) {
                      final score = (g['score'] as num?)?.toDouble() ?? 0;
                      final max = (g['max_score'] as num?)?.toDouble() ?? 1;
                      final pct = max > 0 ? (score / max).clamp(0.0, 1.0) : 0.0;
                      final c = pct >= 0.75 ? SajjilTheme.emerald : (pct >= 0.5 ? SajjilTheme.amber : SajjilTheme.crimson);
                      final note = '${g['note'] ?? ''}'.trim();
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text('${g['subject_name']} • ${g['title']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
                                    child: Text(
                                      '${score % 1 == 0 ? score.toInt() : score} / ${max % 1 == 0 ? max.toInt() : max}',
                                      style: TextStyle(color: c, fontWeight: FontWeight.w900, fontSize: 13.5),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              LinearProgressIndicator(value: pct, minHeight: 6, color: c, borderRadius: BorderRadius.circular(99)),
                              if (note.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(note, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                              ],
                            ],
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
