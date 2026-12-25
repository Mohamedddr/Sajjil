import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/offline_sync_service.dart';
import '../../services/supabase_service.dart';
import '../shared/surveys_pages.dart';
import 'student_bonus_page.dart';
import 'student_grades_page.dart';

class StudentAlertItem {
  final String key;
  final String kind; // 'bonus' | 'grade' | 'announcement' | 'excuse'
  final String title;
  final String body;
  final String timeStr;
  final bool unread;

  const StudentAlertItem({
    required this.key,
    required this.kind,
    required this.title,
    required this.body,
    required this.timeStr,
    required this.unread,
  });
}

/// Checks live Supabase for NEW bonus/minus, private grades, lecture alerts, and excuse decisions.
/// Fires real local phone notifications ONLY for newly discovered items (never spams!).
class StudentAlertsEngine {
  static const _seenKvKey = 'student_seen_alerts_v1';

  static Future<({List<StudentAlertItem> items, int unreadCount})> check({
    required String studentId,
    bool notifyPhone = false,
  }) async {
    if (studentId.length < 4 || !SupabaseService.isReady) {
      return (items: <StudentAlertItem>[], unreadCount: 0);
    }

    final seenRaw = await LocalDb.getKv(_seenKvKey);
    final Set<String> seen = {};
    final bool firstRun = seenRaw == null;
    if (seenRaw != null && seenRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(seenRaw);
        if (decoded is List) {
          for (final x in decoded) {
            seen.add('$x');
          }
        }
      } catch (_) {}
    }

    final results = await Future.wait([
      SupabaseService.fetchAllStudentAdjustments(studentId),
      SupabaseService.fetchStudentGrades(studentId),
      SupabaseService.fetchStudentAnnouncements(studentId),
      SupabaseService.fetchStudentMyExcuses(studentId),
      SupabaseService.fetchAllStudentSurveys(studentId),
    ]);

    final bonuses = results[0];
    final grades = results[1];
    final alerts = results[2];
    final excuses = results[3];
    final surveys = results[4];

    final ar = appLang.value == 'ar';
    final items = <StudentAlertItem>[];
    final newOnes = <StudentAlertItem>[];

    String shortTs(dynamic v) {
      final s = '${v ?? ''}'.replaceAll('T', ' ');
      return s.length >= 16 ? s.substring(0, 16) : s;
    }

    for (final b in bonuses) {
      final key = 'bonus:${b['id']}';
      final pts = (b['points'] as num?)?.toDouble() ?? 0;
      final pTxt = pts > 0 ? '+${pts % 1 == 0 ? pts.toInt() : pts}' : '${pts % 1 == 0 ? pts.toInt() : pts}';
      final isNew = !seen.contains(key);
      final it = StudentAlertItem(
        key: key,
        kind: 'bonus',
        title: ar
            ? '${pts >= 0 ? "⭐ بونص جديد" : "⚠️ خصم"} ($pTxt) — ${b['subject'] ?? ""}'
            : '${pts >= 0 ? "Bonus" : "Minus"} ($pTxt) — ${b['subject'] ?? ""}',
        body: '${b['reason'] ?? ''}'.trim().isNotEmpty ? '${b['reason']}' : (ar ? 'تم تسجيل تعديل جديد على حسابك' : 'New adjustment recorded'),
        timeStr: shortTs(b['created_at']),
        unread: isNew,
      );
      items.add(it);
      if (isNew) newOnes.add(it);
    }

    for (final g in grades) {
      final key = 'grade:${g['sheet_id'] ?? g['id'] ?? '${g['subject_name']}_${g['title']}'}';
      final isNew = !seen.contains(key);
      final score = (g['score'] as num?)?.toDouble() ?? 0;
      final max = (g['max_score'] as num?)?.toDouble() ?? 1;
      final it = StudentAlertItem(
        key: key,
        kind: 'grade',
        title: ar ? '🔒 درجة سرية جديدة — ${g['subject_name'] ?? ""}' : 'New grade — ${g['subject_name'] ?? ""}',
        body: '${g['title'] ?? ''}: ${score % 1 == 0 ? score.toInt() : score} / ${max % 1 == 0 ? max.toInt() : max}',
        timeStr: shortTs(g['published_at'] ?? g['created_at']),
        unread: isNew,
      );
      items.add(it);
      if (isNew) newOnes.add(it);
    }

    for (final sv in surveys) {
      if (sv['answered'] == true) continue;
      final key = 'survey:${sv['id']}';
      final isNew = !seen.contains(key);
      final it = StudentAlertItem(
        key: key,
        kind: 'survey',
        title: ar ? '📊 استبيان جديد — ${sv['subject'] ?? ""}' : 'New survey — ${sv['subject'] ?? ""}',
        body: '${sv['title'] ?? ''}',
        timeStr: shortTs(sv['created_at']),
        unread: isNew,
      );
      items.add(it);
      if (isNew) newOnes.add(it);
    }

    for (final a in alerts) {
      final key = 'ann:${a['id'] ?? '${a['subject_name']}_${a['message']}'}';
      final kind = '${a['kind'] ?? 'info'}';
      final kindLbl = kind == 'cancelled'
          ? (ar ? 'محاضرة ملغية' : 'Cancelled')
          : (kind == 'delayed' ? (ar ? 'تأجيل محاضرة' : 'Delayed') : (ar ? 'تنبيه محاضرة' : 'Notice'));
      final isNew = !seen.contains(key);
      final it = StudentAlertItem(
        key: key,
        kind: 'announcement',
        title: '📢 $kindLbl — ${a['subject_name'] ?? ''}',
        body: '${a['message'] ?? ''}',
        timeStr: shortTs(a['created_at']),
        unread: isNew,
      );
      items.add(it);
      if (isNew) newOnes.add(it);
    }

    for (final ex in excuses) {
      final st = '${ex['status'] ?? 'pending'}';
      if (st == 'pending') continue;
      final key = 'exc:${ex['id']}:$st';
      final isNew = !seen.contains(key);
      final reply = '${ex['reply'] ?? ''}'.trim();
      final approved = st == 'approved';
      final it = StudentAlertItem(
        key: key,
        kind: 'excuse',
        title: ar
            ? '${approved ? "تم قبول عذرك ✓" : "تم رفض عذرك"} — ${ex['subject_name'] ?? ""}'
            : 'Excuse ${approved ? "approved" : "rejected"}',
        body: reply.isNotEmpty ? reply : '${ex['details'] ?? ''}',
        timeStr: shortTs(ex['created_at']),
        unread: isNew,
      );
      items.add(it);
      if (isNew) newOnes.add(it);
    }

    // On first launch with existing historical items, avoid flooding notifications
    if (notifyPhone && !firstRun && newOnes.isNotEmpty) {
      final first = newOnes.first;
      await OfflineSyncService.notifyStudentUpdate(
        title: newOnes.length == 1
            ? first.title
            : (ar ? 'لديك ${newOnes.length} تنبيهات جديدة في سجّل!' : '${newOnes.length} new Sajjil alerts!'),
        body: first.body,
      );
    } else if (firstRun && items.isNotEmpty) {
      await markAllSeen(items.map((e) => e.key).toList());
      return (items: items.map((e) => StudentAlertItem(key: e.key, kind: e.kind, title: e.title, body: e.body, timeStr: e.timeStr, unread: false)).toList(), unreadCount: 0);
    }

    return (items: items, unreadCount: newOnes.length);
  }

  static Future<void> markAllSeen(List<String> keys) async {
    final trimmed = keys.length > 200 ? keys.sublist(0, 200) : keys;
    await LocalDb.setKv(_seenKvKey, jsonEncode(trimmed));
  }
}

/// Unified Student Notifications Center:
///   Shows new Bonus/Minus, Private Grades, Lecture Cancel/Delay Alerts, and Excuse Replies!
class StudentAlertsPage extends StatefulWidget {
  final String studentId;
  const StudentAlertsPage({super.key, required this.studentId});

  @override
  State<StudentAlertsPage> createState() => _StudentAlertsPageState();
}

class _StudentAlertsPageState extends State<StudentAlertsPage> {
  List<StudentAlertItem> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await StudentAlertsEngine.check(studentId: widget.studentId, notifyPhone: false);
    if (res.items.isNotEmpty) {
      await StudentAlertsEngine.markAllSeen(res.items.map((e) => e.key).toList());
    }
    if (mounted) {
      setState(() {
        _items = res.items;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'التنبيهات والإشعارات' : 'Notifications'),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _items.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        const SizedBox(height: 60),
                        const Icon(Icons.notifications_none_rounded, size: 54, color: Colors.grey),
                        const SizedBox(height: 12),
                        Text(
                          ar
                              ? 'لا توجد تنبيهات جديدة بعد.\nأول ما الدكتور ينزل بونص، درجة، إلغاء محاضرة، أو يرد على عذر — هيظهرلك هنا فورًا!'
                              : 'No alerts yet. Bonus, grades, lecture alerts, and excuse replies appear here.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final it = _items[i];
                        final (IconData icon, Color c) = switch (it.kind) {
                          'bonus' => (Icons.stars_rounded, SajjilTheme.amber),
                          'grade' => (Icons.lock_outline_rounded, SajjilTheme.emerald),
                          'excuse' => (Icons.mail_rounded, SajjilTheme.violet),
                          'survey' => (Icons.poll_rounded, SajjilTheme.mint),
                          _ => (Icons.campaign_rounded, SajjilTheme.cobaltSky),
                        };
                        return Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: it.unread
                                ? BorderSide(color: c.withValues(alpha: 0.7), width: 1.4)
                                : BorderSide.none,
                          ),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: c.withValues(alpha: 0.16),
                              child: Icon(icon, color: c),
                            ),
                            title: Text(it.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                            subtitle: Text('${it.body}${it.timeStr.isNotEmpty ? "\n${it.timeStr}" : ""}', style: const TextStyle(fontSize: 12)),
                            isThreeLine: it.timeStr.isNotEmpty,
                            onTap: () {
                              if (it.kind == 'bonus') {
                                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentBonusPage(studentId: widget.studentId)));
                              } else if (it.kind == 'grade' || it.kind == 'announcement') {
                                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentGradesPage(studentId: widget.studentId)));
                              } else if (it.kind == 'survey') {
                                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentSurveysPage(studentId: widget.studentId)));
                              } else if (it.kind == 'excuse') {
                                showDialog<void>(
                                  context: context,
                                  builder: (dCtx) => AlertDialog(
                                    title: Text(it.title),
                                    content: Text(it.body.isNotEmpty ? it.body : (ar ? 'تم تحديث حالة عذرك من قِبل الدكتور.' : 'Excuse status updated.')),
                                    actions: [
                                      FilledButton(onPressed: () => Navigator.pop(dCtx), child: Text(ar ? 'تمام' : 'OK')),
                                    ],
                                  ),
                                );
                              }
                            },
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}
