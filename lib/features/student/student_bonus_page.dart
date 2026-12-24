import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/supabase_service.dart';

/// Student Bonus & Minus Stars Page:
///   - Fetches live bonus/minus records across joined subject share codes via `student_my_adjustments`
///   - Shows total running score + itemized history with dates & reasons
///   - Works cleanly offline with empty-state guidance!
class StudentBonusPage extends StatefulWidget {
  final String studentId;
  const StudentBonusPage({super.key, required this.studentId});

  @override
  State<StudentBonusPage> createState() => _StudentBonusPageState();
}

class _StudentBonusPageState extends State<StudentBonusPage> {
  bool _loading = true;
  double _total = 0;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // Fetch across ALL subjects enrolled by University ID (no manual QR join required!)
    final all = await SupabaseService.fetchAllStudentAdjustments(widget.studentId);
    double sum = 0;
    for (final r in all) {
      sum += (r['points'] as num?)?.toDouble() ?? 0;
    }
    if (all.isEmpty) {
      // Fallback for legacy share-code lookup if offline/migrating
      final courses = await LocalDb.getStudentCourses();
      for (final c in courses) {
        if (c.hall.trim().isEmpty) continue;
        final rows = await SupabaseService.fetchStudentAdjustments(
          shareCode: c.hall.trim(),
          studentId: widget.studentId,
        );
        for (final r in rows) {
          sum += (r['points'] as num?)?.toDouble() ?? 0;
          all.add(r);
        }
      }
    }
    if (mounted) {
      setState(() {
        _items = all;
        _total = sum;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final totalColor = _total > 0 ? SajjilTheme.emerald : (_total < 0 ? SajjilTheme.crimson : Colors.grey);

    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'البونص والماينص ⭐' : 'My Bonus / Minus'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      gradient: LinearGradient(
                        colors: [SajjilTheme.navy, totalColor.withValues(alpha: 0.7)],
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.stars_rounded, size: 42, color: totalColor),
                        const SizedBox(height: 8),
                        Text(
                          _total > 0 ? '+${_total.toStringAsFixed(1)}' : _total.toStringAsFixed(1),
                          style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w900, color: Colors.white),
                        ),
                        Text(
                          ar ? 'إجمالي درجات البونص / الخصم' : 'Total Bonus / Deduction Points',
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_items.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          ar
                              ? 'لسه مفيش درجات بونص أو خصم متسجلة على رقمك الجامعي.\n(تأكد إنك انضميت للمادة عن طريق كود مشاركة QR الدكتور)'
                              : 'No bonus/penalty entries yet for your ID.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    ..._items.map((r) {
                      final pts = (r['points'] as num?)?.toDouble() ?? 0;
                      final c = pts >= 0 ? SajjilTheme.emerald : SajjilTheme.crimson;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: c.withValues(alpha: 0.16),
                            child: Text(
                              pts > 0 ? '+${pts.toStringAsFixed(pts % 1 == 0 ? 0 : 1)}' : pts.toStringAsFixed(pts % 1 == 0 ? 0 : 1),
                              style: TextStyle(color: c, fontWeight: FontWeight.w900, fontSize: 12.5),
                            ),
                          ),
                          title: Text('${r['subject'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('${r['reason'] ?? ''}'),
                        ),
                      );
                    }),
                ],
              ),
            ),
    );
  }
}
