import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/signal_v2.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/entitlement_service.dart';
import '../../services/offline_sync_service.dart';
import '../../services/report_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/live_widgets.dart';
import '../profile/profile_page.dart';
import '../settings/settings_page.dart';
import '../shared/account_page.dart';
import '../shared/support_page.dart';
import '../shared/surveys_pages.dart';
import 'ai_assistant_page.dart';
import 'bonus_page.dart';
import 'excuses_inbox_page.dart';
import 'grades_page.dart';
import 'live_lecture_page.dart';
import 'student_hub_page.dart';

/// Modern EdTech Professor Dashboard (Sajjil Navy + Emerald):
///   - Greeting + Live Supabase sync status badge
///   - Hero "Start Lecture" CTA card (active subject + instant launch)
///   - 6 REAL working Quick-Action shortcuts (QR, Excuses badge, Bonus, Surveys, Sync Now, Excel)
///   - Live Metrics strip (Universities / Subjects / Students / Lectures)
///   - Universities list -> Clean 2-tab Subject Detail (المحاضرات | الطلاب)
class ProfHomePage extends StatefulWidget {
  final VoidCallback onSwitchRole;
  final String role;
  const ProfHomePage({super.key, required this.onSwitchRole, this.role = 'professor'});

  @override
  State<ProfHomePage> createState() => _ProfHomePageState();
}

class _ProfHomePageState extends State<ProfHomePage> {
  List<University> _unis = [];
  List<Subject> _allSubjects = [];
  List<Map<String, Object?>> _recentSessions = [];
  Map<String, int> _subCounts = {};
  int _totalStudents = 0;
  int _totalLectures = 0;
  int _pendingExcuses = 0;
  int _unsyncedSessions = 0;
  int _waitingProofs = 0;
  String _profName = '';
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // 1. Render local SQLite IMMEDIATELY (zero network blocking -> instant 60fps UI!)
    try {
      await OfflineSyncService.ensureLocalTables();
      final unis = await LocalDb.getUniversities();
      final counts = await LocalDb.getSubjectCountsByUniversity();
      final allSubs = await LocalDb.getAllSubjects();
      final stuCounts = await LocalDb.getStudentCountsBySubject();
      final lecCounts = await LocalDb.getSessionCountsBySubject();
      List<Map<String, Object?>> recent = [];
      int unsynced = 0;
      try {
        recent = await LocalDb.getRecentSessions(limit: 4);
        unsynced = await OfflineSyncService.unsyncedDoctorSessionCount();
      } catch (_) {}
      final name = (await LocalDb.getKv('prof_name')) ?? '';

      int totS = 0;
      int totL = 0;
      for (final v in stuCounts.values) {
        totS += v;
      }
      for (final v in lecCounts.values) {
        totL += v;
      }

      if (mounted) {
        setState(() {
          _unis = unis;
          _subCounts = counts;
          _allSubjects = allSubs;
          _recentSessions = recent;
          _unsyncedSessions = unsynced;
          _totalStudents = totS;
          _totalLectures = totL;
          _profName = name;
        });
      }
    } catch (e) {
      debugPrint('ProfHomePage _load error: $e');
    }

    // 2. Refresh remote badge counts silently in the background (never freezes UI!)
    if (SupabaseService.isSignedIn) {
      SupabaseService.fetchPendingExcusesCount().then((cnt) {
        if (mounted && cnt != _pendingExcuses) {
          setState(() => _pendingExcuses = cnt);
        }
      }).catchError((_) {});
      SupabaseService.fetchDoctorWaitingProofsCount().then((cnt) {
        if (mounted && cnt != _waitingProofs) {
          setState(() => _waitingProofs = cnt);
        }
      }).catchError((_) {});
      EntitlementService.load().catchError((_) => const EntitlementSnapshot());
    }
  }

  Future<Subject?> _pickSubjectIfNeeded() async {
    final ar = appLang.value == 'ar';
    if (_allSubjects.isEmpty) {
      final addDemo = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ar ? 'لا توجد مواد بعد' : 'No subjects yet'),
          content: Text(ar ? 'هل تريد تحميل بيانات تجريبية جاهزة لتجربة كل الاختصارات فورًا؟' : 'Load sample data to try everything right away?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'تحميل بيانات تجريبية' : 'Load Demo')),
          ],
        ),
      );
      if (addDemo == true) {
        await _seedDemo();
        if (_allSubjects.isNotEmpty) return _allSubjects.first;
      }
      return null;
    }
    if (_allSubjects.length == 1) return _allSubjects.first;
    return showModalBottomSheet<Subject>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text(ar ? 'اختر المادة' : 'Choose Subject', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            ..._allSubjects.map(
              (s) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.menu_book_rounded, color: SajjilTheme.emerald),
                  title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(s.code),
                  onTap: () => Navigator.pop(ctx, s),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _syncNow() async {
    final ar = appLang.value == 'ar';
    HapticFeedback.lightImpact();
    if (!SupabaseService.isSignedIn) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountPage()));
      await _load();
      return;
    }
    setState(() => _syncing = true);
    try {
      int totalEnrolledPushed = 0;
      for (final s in _allSubjects) {
        await SupabaseService.ensureSubjectSynced(subjectId: s.id, name: s.name, code: s.code);
        final localStu = await LocalDb.getStudents(s.id);
        if (localStu.isNotEmpty) {
          totalEnrolledPushed += await SupabaseService.pushEnrollmentsBulk(
            subjectId: s.id,
            subjectName: s.name,
            subjectCode: s.code,
            students: localStu.map((st) => {'id': st.studentId, 'name': st.name}).toList(),
          );
        }
      }
      final matched = await OfflineSyncService.flushDoctorOfflineSessions();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ar
                  ? 'تمت المزامنة ✓ (${_allSubjects.length} مواد • $totalEnrolledPushed طالب مربوط • $matched أوفلاين متطابق)'
                  : 'Synced ✓ (${_allSubjects.length} subjects • $totalEnrolledPushed students • $matched matched)',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _addUniversity() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('add_university')),
        content: TextField(controller: ctrl, autofocus: true, decoration: InputDecoration(labelText: tr('university_name'))),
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

  Future<void> _renameUniversity(University u) async {
    final ar = appLang.value == 'ar';
    final ctrl = TextEditingController(text: u.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'تعديل اسم الجامعة' : 'Rename University'),
        content: TextField(controller: ctrl, autofocus: true, decoration: InputDecoration(labelText: tr('university_name'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('save'))),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    await LocalDb.renameUniversity(u.id, name);
    await _load();
  }

  Future<void> _deleteUniversity(University u) async {
    final ar = appLang.value == 'ar';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'حذف الجامعة؟' : 'Delete University?'),
        content: Text(ar ? 'هيتم حذف "${u.name}" وكل المواد اللي جواها من هذا الجهاز.' : 'Delete "${u.name}" and its subjects?'),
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
    if (ok != true) return;
    await LocalDb.deleteUniversity(u.id);
    await _load();
  }

  Future<void> _sendLectureAlert() async {
    final ar = appLang.value == 'ar';
    if (!EntitlementService.canUse('alerts')) {
      await EntitlementService.showProUpgradeSheet(
        context,
        featureName: ar ? 'إلغاء وتنبيه المحاضرات' : 'Lecture Alerts',
        featureKey: 'alerts',
      );
      return;
    }
    if (!SupabaseService.isSignedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'سجّل دخول الأول لإرسال إشعارات للطلاب.' : 'Sign in first to send alerts.')),
      );
      return;
    }
    final sub = await _pickSubjectIfNeeded();
    if (sub == null || !mounted) return;
    String kind = 'cancelled';
    final msgC = TextEditingController(
      text: ar ? 'تم إلغاء محاضرة اليوم — هنعوضها في أقرب وقت.' : 'Today\'s lecture is cancelled.',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(ar ? 'إشعار سريع لطلاب ${sub.name}' : 'Alert for ${sub.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'cancelled', label: Text(ar ? 'إلغاء' : 'Cancel', style: const TextStyle(fontSize: 11.5))),
                  ButtonSegment(value: 'delayed', label: Text(ar ? 'تأجيل' : 'Delay', style: const TextStyle(fontSize: 11.5))),
                  ButtonSegment(value: 'info', label: Text(ar ? 'تنبيه' : 'Info', style: const TextStyle(fontSize: 11.5))),
                ],
                selected: {kind},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setD(() {
                  kind = s.first;
                  if (kind == 'cancelled') {
                    msgC.text = ar ? 'تم إلغاء محاضرة اليوم — هنعوضها في أقرب وقت.' : 'Today\'s lecture is cancelled.';
                  } else if (kind == 'delayed') {
                    msgC.text = ar ? 'المحاضرة اتأجلت 30 دقيقة.' : 'Lecture delayed by 30 minutes.';
                  } else {
                    msgC.text = '';
                  }
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: msgC,
                maxLines: 3,
                maxLength: 300,
                decoration: InputDecoration(labelText: ar ? 'نص الرسالة' : 'Message'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'إرسال للكل' : 'Send')),
          ],
        ),
      ),
    );
    if (ok != true || msgC.text.trim().isEmpty) return;
    final sent = await SupabaseService.announceLectureAlert(
      subjectId: sub.id,
      subjectName: sub.name,
      subjectCode: sub.code,
      kind: kind,
      message: msgC.text.trim(),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sent
                ? (ar ? 'تم إرسال الإشعار لكل طلاب ${sub.name} ✓ (صالح 7 أيام)' : 'Alert sent ✓')
                : (ar ? 'تعذّر الإرسال — تأكد من الإنترنت' : 'Send failed'),
          ),
        ),
      );
    }
  }

  Future<void> _seedDemo() async {
    await LocalDb.seedDemoData();
    await _load();
    if (SupabaseService.isSignedIn) {
      for (final s in _allSubjects) {
        await SupabaseService.ensureSubjectSynced(subjectId: s.id, name: s.name, code: s.code);
        final stu = await LocalDb.getStudents(s.id);
        if (stu.isNotEmpty) {
          await SupabaseService.pushEnrollmentsBulk(
            subjectId: s.id,
            subjectName: s.name,
            subjectCode: s.code,
            students: stu.map((st) => {'id': st.studentId, 'name': st.name}).toList(),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final signedIn = SupabaseService.isSignedIn;
    final greetName = _profName.isNotEmpty
        ? _profName
        : (widget.role == 'assistant' ? (ar ? 'يا معيد' : 'TA') : (ar ? 'يا دكتور' : 'Professor'));
    final primarySub = _allSubjects.isNotEmpty ? _allSubjects.first : null;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Icon(Icons.radar_rounded, color: SajjilTheme.emerald, size: 22),
            const SizedBox(width: 8),
            Text(tr('app_name'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: ar ? 'الدعم الفني' : 'Support',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SupportPage(role: 'doctor')),
            ),
            icon: const Icon(Icons.support_agent_rounded),
          ),
          IconButton(
            tooltip: tr('profile'),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => ProfilePage(role: widget.role, onSwitchRole: widget.onSwitchRole)),
              );
              await _load();
            },
            icon: const Icon(Icons.account_circle_outlined),
          ),
          IconButton(
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => SettingsPage(onSwitchRole: widget.onSwitchRole)),
              );
              await _load();
            },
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
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // 1. Greeting + Cloud Sync Status Pill
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ar ? 'أهلاً $greetName' : 'Welcome, $greetName',
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
                      ),
                      Text(
                        primarySub != null
                            ? (ar ? 'آخر مادة نشطة: ${primarySub.name} (${primarySub.code})' : 'Active: ${primarySub.name} (${primarySub.code})')
                            : (ar ? 'جاهز لبدء أول محاضرة ليك' : 'Ready for your first lecture'),
                        style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountPage()));
                    await _load();
                  },
                  borderRadius: BorderRadius.circular(99),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: (signedIn ? SajjilTheme.emerald : SajjilTheme.amber).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: signedIn ? SajjilTheme.emerald : SajjilTheme.amber),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(signedIn ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                            size: 14, color: signedIn ? SajjilTheme.emerald : SajjilTheme.amber),
                        const SizedBox(width: 5),
                        Text(
                          signedIn ? (ar ? 'متصل' : 'Synced') : (ar ? 'سجّل دخول' : 'Sign In'),
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: signedIn ? SajjilTheme.emerald : SajjilTheme.amber),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 1.5 Instant Global Student Finder (reach ANY student in 1 tap!)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const StudentHubPage()),
                );
                await _load();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.25)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.person_search_rounded, color: SajjilTheme.emerald, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        ar ? 'ابحث عن أي طالب في الكلية بالاسم أو الرقم...' : 'Find any student across all courses...',
                        style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ),
                    const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 2. Hero Primary Action Card (Modern luxury Slate Obsidian + Electric Cobalt CTA)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: SajjilTheme.heroGradient,
                border: Border.all(color: SajjilTheme.cobalt.withValues(alpha: 0.42)),
                boxShadow: [
                  BoxShadow(
                    color: SajjilTheme.cobalt.withValues(alpha: 0.14),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: SajjilTheme.mint.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.bolt_rounded, color: SajjilTheme.mint, size: 18),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        ar ? 'تحضير سريع بضغطة واحدة' : 'One-Tap Live Attendance',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () async {
                      final sub = await _pickSubjectIfNeeded();
                      if (sub == null || !mounted) return;
                      await _quickLaunchLecture(context, sub);
                      await _load();
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: SajjilTheme.cobalt,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    icon: const Icon(Icons.play_circle_fill_rounded, size: 24),
                    label: Text(
                      ar ? 'ابدأ محاضرة الآن' : 'Start Lecture Now',
                      style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 3. Hardware Readiness Strip
            const HardwareStatusBar(showCamera: false),
            if (_unsyncedSessions > 0 || _waitingProofs > 0) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: SajjilTheme.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: SajjilTheme.amber.withValues(alpha: 0.55)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.sync_problem_rounded, color: SajjilTheme.amber),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _unsyncedSessions > 0
                            ? (ar
                                ? 'عندك $_unsyncedSessions محاضرة أوفلاين مستنية تتزامن مع السيرفر.'
                                : '$_unsyncedSessions offline lecture(s) waiting to sync.')
                            : (ar
                                ? 'في $_waitingProofs إثبات طلاب مستنيينك على السيرفر للمطابقة.'
                                : '$_waitingProofs student proof(s) waiting on server.'),
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: _syncing ? null : _syncNow,
                      child: Text(ar ? 'مزامنة الآن' : 'Sync'),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            // 4. Lightweight 2x3 Quick-Action Shortcuts (NO shrinkWrap GridView lag!)
            Text(ar ? 'اختصارات سريعة' : 'Quick Actions', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 92,
                    child: _ShortcutCard(
                      icon: Icons.mark_email_unread_rounded,
                      label: tr('excuses'),
                      color: SajjilTheme.amber,
                      badge: _pendingExcuses > 0 ? '$_pendingExcuses' : null,
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExcusesInboxPage()));
                        await _load();
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 92,
                    child: _ShortcutCard(
                      icon: Icons.stars_rounded,
                      label: ar ? 'البونص والماينص' : 'Bonus/Minus',
                      color: SajjilTheme.emerald,
                      onTap: () async {
                        final sub = await _pickSubjectIfNeeded();
                        if (sub == null || !mounted) return;
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BonusPage(subject: sub)));
                        await _load();
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 92,
                    child: _ShortcutCard(
                      icon: Icons.poll_rounded,
                      label: ar ? 'الاستبيانات' : 'Surveys',
                      color: SajjilTheme.violet,
                      onTap: () async {
                        final sub = await _pickSubjectIfNeeded();
                        if (sub == null || !mounted) return;
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfSurveysPage(subject: sub)));
                        await _load();
                      },
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 92,
                    child: _ShortcutCard(
                      icon: _syncing ? Icons.hourglass_top_rounded : Icons.sync_rounded,
                      label: ar ? 'مزامنة الآن' : 'Sync Now',
                      color: SajjilTheme.cobaltSky,
                      onTap: _syncing ? () {} : _syncNow,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 92,
                    child: _ShortcutCard(
                      icon: Icons.qr_code_2_rounded,
                      label: ar ? 'كود / QR' : 'Quick QR',
                      color: SajjilTheme.mint,
                      onTap: () async {
                        final sub = await _pickSubjectIfNeeded();
                        if (sub == null || !mounted) return;
                        await _quickLaunchLecture(context, sub, openQr: true);
                        await _load();
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 92,
                    child: _ShortcutCard(
                      icon: Icons.download_rounded,
                      label: ar ? 'تصدير Excel' : 'Export Excel',
                      color: SajjilTheme.cobalt,
                      onTap: () async {
                        final sub = await _pickSubjectIfNeeded();
                        if (sub == null) return;
                        try {
                          await ReportService.exportSubjectExcel(sub);
                        } catch (e) {
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 84,
                    child: _ShortcutCard(
                      icon: Icons.lock_outline_rounded,
                      label: ar ? 'الدرجات السرية (Excel)' : 'Private Grades',
                      color: SajjilTheme.emerald,
                      onTap: () async {
                        final sub = await _pickSubjectIfNeeded();
                        if (sub == null || !mounted) return;
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GradesPage(subject: sub)));
                        await _load();
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 84,
                    child: _ShortcutCard(
                      icon: Icons.campaign_rounded,
                      label: ar ? 'إلغاء / تنبيه محاضرة' : 'Cancel / Alert',
                      color: SajjilTheme.crimson,
                      onTap: _sendLectureAlert,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Card(
              color: SajjilTheme.cobalt.withValues(alpha: 0.14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: SajjilTheme.cobaltSky.withValues(alpha: 0.45)),
              ),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0x3338BDF8),
                  child: Icon(Icons.auto_awesome_rounded, color: SajjilTheme.cobaltSky),
                ),
                title: Text(
                  ar ? 'مساعد سجّل الذكي ✨' : 'Sajjil Smart Assistant',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5),
                ),
                subtitle: Text(
                  ar
                      ? 'طلاب في خطر الغياب، ملخص المحاضرة وآراء الطلبة بدون ألفاظ مسيئة'
                      : 'At-risk students, lecture summaries & clean student feedback',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => AiAssistantPage(subjects: _allSubjects)),
                ),
              ),
            ),
            const SizedBox(height: 14),

            // 5. Compact Live KPIs Row
            Row(
              children: [
                Expanded(child: _MiniStat('${_unis.length}', tr('universities'))),
                const SizedBox(width: 8),
                Expanded(child: _MiniStat('${_allSubjects.length}', tr('subjects'))),
                const SizedBox(width: 8),
                Expanded(child: _MiniStat('$_totalStudents', tr('students'))),
                const SizedBox(width: 8),
                Expanded(child: _MiniStat('$_totalLectures', tr('lectures'))),
              ],
            ),
            const SizedBox(height: 18),

            // 6. Universities Section (placed ABOVE Recent Lectures so Doctor opens Uni -> Subject in 1 tap!)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(tr('universities'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                if (_unis.isEmpty)
                  TextButton.icon(
                    onPressed: _seedDemo,
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                    label: Text(ar ? 'تحميل بيانات تجريبية' : 'Load Demo'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_unis.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(tr('no_universities'), textAlign: TextAlign.center),
                ),
              )
            else
              ..._unis.map((u) {
                final subs = _subCounts[u.id] ?? 0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                        child: const Icon(Icons.account_balance_rounded, color: SajjilTheme.emerald),
                      ),
                      title: Text(u.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text(ar ? '$subs مواد' : '$subs subjects'),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'rename') _renameUniversity(u);
                          if (v == 'delete') _deleteUniversity(u);
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(value: 'rename', child: Text(ar ? 'تعديل الاسم' : 'Rename')),
                          PopupMenuItem(value: 'delete', child: Text(tr('delete'), style: const TextStyle(color: SajjilTheme.crimson))),
                        ],
                      ),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => _SubjectsPage(university: u)),
                        );
                        await _load();
                      },
                    ),
                  ),
                );
              }),

            if (_recentSessions.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(ar ? 'آخر المحاضرات' : 'Recent Lectures', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              ..._recentSessions.map((r) {
                final mode = (r['mode'] as String?) ?? 'br';
                final isSynced = ((r['is_synced'] as int?) ?? 1) == 1;
                final present = (r['present_count'] as int?) ?? 0;
                final total = (r['total_students'] as int?) ?? 0;
                final subName = (r['subject_name'] as String?) ?? '';
                final subCode = (r['subject_code'] as String?) ?? '';
                final code = (r['code'] as String?) ?? '';
                final startedAt = (r['started_at'] as int?) ?? 0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: (mode == 'br' ? SajjilTheme.cobaltSky : SajjilTheme.mint).withValues(alpha: 0.16),
                        child: Icon(
                          mode == 'br' ? Icons.cell_tower_rounded : Icons.radar_rounded,
                          color: mode == 'br' ? SajjilTheme.cobaltSky : SajjilTheme.mint,
                        ),
                      ),
                      title: Text(
                        subName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                      ),
                      subtitle: Text(
                        '${ar ? "كود" : "Code"} $code • $present/$total • ${fmtDateTime(startedAt)}${isSynced ? '' : (ar ? " • أوفلاين" : " • offline")}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: (isSynced ? SajjilTheme.emerald : SajjilTheme.amber).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          isSynced ? mode.toUpperCase() : (ar ? 'معلّق' : 'Local'),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: isSynced ? SajjilTheme.emerald : SajjilTheme.amber,
                          ),
                        ),
                      ),
                      onTap: () async {
                        final subject = Subject(
                          id: (r['subject_id'] as String?) ?? '',
                          universityId: (r['university_id'] as String?) ?? '',
                          name: subName,
                          code: subCode,
                          updatedAt: (r['updated_at'] as int?) ?? 0,
                        );
                        final session = LectureSession.fromMap(r);
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => LiveLecturePage(subject: subject, session: session)),
                        );
                        await _load();
                      },
                    ),
                  ),
                );
              }),
            ],
            const SizedBox(height: 100),
          ],
        ),
      ),
    );
  }
}

Future<void> _quickLaunchLecture(BuildContext context, Subject subject, {bool openQr = false}) async {
  final mode = openQr ? 'br' : ((await LocalDb.getKv('last_mode')) ?? 'br');
  final code = mode == 'br' ? SignalV2.generateBrCode(maxHops: 2) : SignalV2.generateAtCode();
  final s = await LocalDb.createSession(
    subjectId: subject.id,
    code: code,
    secret: SajjilSecurity.generateSessionSecret(),
    mode: mode,
    maxHops: mode == 'br' ? 2 : 0,
    windowHours: 12,
  );
  if (SupabaseService.isSignedIn) {
    unawaited(SupabaseService.ensureSubjectSynced(subjectId: subject.id, name: subject.name, code: subject.code));
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => LiveLecturePage(subject: subject, session: s)),
  );
}

class _ShortcutCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final String? badge;
  final VoidCallback onTap;

  const _ShortcutCard({
    required this.icon,
    required this.label,
    required this.color,
    this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Stack(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(icon, color: color, size: 22),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
            if (badge != null)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: SajjilTheme.crimson, borderRadius: BorderRadius.circular(99)),
                  child: Text(badge!, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w900)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String value;
  final String label;
  const _MiniStat(this.value, this.label);

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Column(
          children: [
            Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: SajjilTheme.emerald)),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5)),
          ],
        ),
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
  Map<String, int> _stuCounts = {};
  Map<String, int> _lecCounts = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await LocalDb.getSubjects(widget.university.id);
    final stu = await LocalDb.getStudentCountsBySubject();
    final lec = await LocalDb.getSessionCountsBySubject();
    if (mounted) {
      setState(() {
        _subjects = rows;
        _stuCounts = stu;
        _lecCounts = lec;
      });
    }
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
    final sub = await LocalDb.addSubject(widget.university.id, nameCtrl.text, codeCtrl.text);
    if (SupabaseService.isSignedIn) {
      await SupabaseService.ensureSubjectSynced(subjectId: sub.id, name: sub.name, code: sub.code);
    }
    await _load();
  }

  Future<void> _renameSubject(Subject s) async {
    final ar = appLang.value == 'ar';
    final nameCtrl = TextEditingController(text: s.name);
    final codeCtrl = TextEditingController(text: s.code);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'تعديل المادة' : 'Edit Subject'),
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
    await LocalDb.renameSubject(s.id, nameCtrl.text, codeCtrl.text);
    await _load();
  }

  Future<void> _deleteSubject(Subject s) async {
    final ar = appLang.value == 'ar';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'حذف المادة؟' : 'Delete Subject?'),
        content: Text(ar ? 'هيتم حذف "${s.name}" من هذا الجهاز.' : 'Delete "${s.name}"?'),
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
    if (ok != true) return;
    await LocalDb.deleteSubject(s.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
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
                      child: const Icon(Icons.menu_book_rounded, color: SajjilTheme.emerald),
                    ),
                    title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text(ar ? '${s.code} • ${_stuCounts[s.id] ?? 0} طالب • ${_lecCounts[s.id] ?? 0} محاضرة' : '${s.code} • ${_stuCounts[s.id] ?? 0} students'),
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'rename') _renameSubject(s);
                        if (v == 'delete') _deleteSubject(s);
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'rename', child: Text(ar ? 'تعديل' : 'Edit')),
                        PopupMenuItem(value: 'delete', child: Text(tr('delete'), style: const TextStyle(color: SajjilTheme.crimson))),
                      ],
                    ),
                    onTap: () async {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _SubjectDetailPage(subject: s)));
                      await _load();
                    },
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
  Map<String, int> _lecCounts = {};
  Map<String, int> _bonus = {};
  String _stuQuery = '';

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
    final lecCounts = await LocalDb.getSessionAttendanceCounts(widget.subject.id);
    final bonus = await LocalDb.getAdjustmentTotals(widget.subject.id);
    if (mounted) {
      setState(() {
        _students = students;
        _sessions = sessions;
        _counts = counts;
        _lecCounts = lecCounts;
        _bonus = bonus;
      });
    }
  }

  Future<void> _showShareQr() async {
    final ar = appLang.value == 'ar';
    String shareCode = widget.subject.code;
    if (SupabaseService.isSignedIn) {
      final real = await SupabaseService.ensureSubjectSynced(
        subjectId: widget.subject.id,
        name: widget.subject.name,
        code: widget.subject.code,
      );
      if (real != null && real.isNotEmpty) shareCode = real;
    }
    final data = SajjilSecurity.buildSubjectShareQr(
      subjectId: widget.subject.id,
      subjectName: widget.subject.name,
      subjectCode: shareCode,
    );
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'مشاركة المادة QR' : 'Share Subject QR', textAlign: TextAlign.center),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
              child: QrImageView(data: data, size: 210),
            ),
            const SizedBox(height: 10),
            SelectableText(
              '${ar ? "كود الانضمام:" : "Join code:"} $shareCode',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
          ],
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('close')))],
      ),
    );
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
    await LocalDb.upsertStudent(widget.subject.id, cleanId, nameCtrl.text);
    if (SupabaseService.isSignedIn) {
      await SupabaseService.ensureSubjectSynced(subjectId: widget.subject.id, name: widget.subject.name, code: widget.subject.code);
      await SupabaseService.pushEnrollment(subjectId: widget.subject.id, studentId: cleanId, name: nameCtrl.text);
    }
    await _load();
  }

  Future<void> _importExcel() async {
    final table = await ReportService.pickSpreadsheet();
    if (table == null || !mounted) return;
    final colCount = table.rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    int idCol = 0;
    int nameCol = colCount > 1 ? 1 : 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(tr('map_columns')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: idCol,
                decoration: InputDecoration(labelText: tr('col_id')),
                items: List.generate(colCount, (c) => DropdownMenuItem(value: c, child: Text('${c + 1}'))),
                onChanged: (v) => setD(() => idCol = v ?? 0),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                initialValue: nameCol,
                decoration: InputDecoration(labelText: tr('col_name')),
                items: List.generate(colCount, (c) => DropdownMenuItem(value: c, child: Text('${c + 1}'))),
                onChanged: (v) => setD(() => nameCol = v ?? 0),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('import_btn'))),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    int imported = 0;
    final bulk = <Map<String, String>>[];
    for (final row in table.rows) {
      if (row.length <= idCol || row.length <= nameCol) continue;
      final cleanId = normalizeDigits(row[idCol]).replaceAll(RegExp(r'\D'), '');
      final name = row[nameCol].trim();
      if (cleanId.length >= 4 && cleanId.length <= 20 && name.isNotEmpty) {
        await LocalDb.upsertStudent(widget.subject.id, cleanId, name);
        bulk.add({'id': cleanId, 'name': name});
        imported++;
      }
    }
    int syncedCount = 0;
    if (SupabaseService.isSignedIn && bulk.isNotEmpty) {
      syncedCount = await SupabaseService.pushEnrollmentsBulk(
        subjectId: widget.subject.id,
        subjectName: widget.subject.name,
        subjectCode: widget.subject.code,
        students: bulk,
      );
    }
    await _load();
    if (mounted) {
      final ar = appLang.value == 'ar';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            syncedCount > 0
                ? (ar
                    ? 'تم استيراد $imported طالب وربطهم تلقائيًا بالرقم الجامعي على السيرفر ✓'
                    : 'Imported $imported & linked $syncedCount on Supabase ✓')
                : tr('import_done').replaceAll('{n}', '$imported'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.subject.name} (${widget.subject.code})'),
        actions: [
          IconButton(
            tooltip: appLang.value == 'ar' ? 'الاستبيانات' : 'Surveys',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfSurveysPage(subject: widget.subject))),
            icon: const Icon(Icons.poll_outlined),
          ),
          IconButton(tooltip: 'Share QR', onPressed: _showShareQr, icon: const Icon(Icons.qr_code_2_rounded)),
          IconButton(
            tooltip: appLang.value == 'ar' ? 'الدرجات السرية' : 'Private Grades',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GradesPage(subject: widget.subject))),
            icon: const Icon(Icons.lock_outline_rounded),
          ),
          IconButton(
            tooltip: tr('bonus'),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BonusPage(subject: widget.subject)));
              await _load();
            },
            icon: const Icon(Icons.stars_rounded),
          ),
          IconButton(
            tooltip: tr('export_excel'),
            onPressed: () => ReportService.exportSubjectExcel(widget.subject),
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
        onPressed: () async {
          await _quickLaunchLecture(context, widget.subject);
          await _load();
        },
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
                  itemBuilder: (_, i) {
                    final s = _sessions[i];
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                          child: Icon(s.mode == 'br' ? Icons.cell_tower_rounded : Icons.radar_rounded, color: SajjilTheme.emerald),
                        ),
                        title: Text('${tr('lecture_code')}: ${s.code} • ${s.mode.toUpperCase()}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text('${fmtDateTime(s.startedAt)} • ${_lecCounts[s.id] ?? 0} / ${_students.length}'),
                        trailing: IconButton(
                          tooltip: tr('delete'),
                          icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson, size: 20),
                          onPressed: () async {
                            final ar = appLang.value == 'ar';
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (dCtx) => AlertDialog(
                                title: Text(ar ? 'حذف المحاضرة؟' : 'Delete Lecture?'),
                                content: Text(ar ? 'هيتم حذف المحاضرة (${s.code}) وسجل حضورها من هذا الجهاز.' : 'Delete lecture (${s.code})?'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(tr('cancel'))),
                                  FilledButton(
                                    style: FilledButton.styleFrom(backgroundColor: SajjilTheme.crimson, foregroundColor: Colors.white),
                                    onPressed: () => Navigator.pop(dCtx, true),
                                    child: Text(tr('delete')),
                                  ),
                                ],
                              ),
                            );
                            if (ok == true) {
                              await LocalDb.deleteSession(s.id);
                              await _load();
                            }
                          },
                        ),
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiveLecturePage(subject: widget.subject, session: s)));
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
                    Expanded(child: OutlinedButton.icon(onPressed: _addStudent, icon: const Icon(Icons.person_add_rounded), label: Text(tr('add_student')))),
                    const SizedBox(width: 8),
                    Expanded(child: OutlinedButton.icon(onPressed: _importExcel, icon: const Icon(Icons.upload_file_rounded), label: Text(tr('import_excel')))),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: appLang.value == 'ar' ? 'ابحث عن طالب بالاسم أو الرقم...' : 'Search students...',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _stuQuery = v.trim().toLowerCase()),
                ),
              ),
              Expanded(
                child: Builder(
                  builder: (_) {
                    final ar = appLang.value == 'ar';
                    final filtered = _students
                        .where((st) => _stuQuery.isEmpty || st.name.toLowerCase().contains(_stuQuery) || st.studentId.contains(_stuQuery))
                        .toList();
                    if (filtered.isEmpty) {
                      return Center(child: Text(tr('no_students')));
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final st = filtered[i];
                        final present = _counts[st.studentId] ?? 0;
                        final totLec = _sessions.length;
                        final pct = totLec > 0 ? present / totLec : 0.0;
                        final b = _bonus[st.studentId] ?? 0;
                        final barColor = pct >= 0.75 ? SajjilTheme.emerald : (pct >= 0.5 ? SajjilTheme.amber : SajjilTheme.crimson);
                        return Card(
                          child: ListTile(
                            title: Row(
                              children: [
                                Expanded(child: Text(st.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                                if (b != 0)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: (b > 0 ? SajjilTheme.emerald : SajjilTheme.crimson).withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      b > 0 ? '+$b' : '$b',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: b > 0 ? SajjilTheme.emerald : SajjilTheme.crimson),
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 2),
                                Text('${st.studentId} • $present/$totLec (${(pct * 100).round()}%)'),
                                if (totLec > 0) ...[
                                  const SizedBox(height: 5),
                                  LinearProgressIndicator(
                                    value: pct,
                                    minHeight: 5,
                                    color: barColor,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ],
                              ],
                            ),
                            trailing: IconButton(
                              tooltip: tr('delete'),
                              icon: const Icon(Icons.person_remove_outlined, color: SajjilTheme.crimson, size: 20),
                              onPressed: () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (dCtx) => AlertDialog(
                                    title: Text(ar ? 'حذف الطالب؟' : 'Remove student?'),
                                    content: Text(st.name),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(tr('cancel'))),
                                      FilledButton(
                                        style: FilledButton.styleFrom(backgroundColor: SajjilTheme.crimson, foregroundColor: Colors.white),
                                        onPressed: () => Navigator.pop(dCtx, true),
                                        child: Text(tr('delete')),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await LocalDb.deleteStudent(widget.subject.id, st.studentId);
                                  await _load();
                                }
                              },
                            ),
                            onTap: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => StudentProfileCardPage(
                                    studentId: st.studentId,
                                    studentName: st.name,
                                  ),
                                ),
                              );
                              await _load();
                            },
                          ),
                        );
                      },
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
