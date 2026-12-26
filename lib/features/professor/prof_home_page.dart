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
import '../../services/catalog_service.dart';
import '../../services/entitlement_service.dart';
import '../../services/offline_sync_service.dart';
import '../../services/report_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/live_widgets.dart';
import '../profile/profile_page.dart';
import '../settings/settings_page.dart';
import '../shared/account_page.dart';
import '../shared/surveys_pages.dart';
import 'ai_assistant_page.dart';
import 'backup_page.dart';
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
      List<Map<String, Object?>> recent = [];
      int unsynced = 0;
      try {
        recent = await LocalDb.getRecentSessions(limit: 4);
        unsynced = await OfflineSyncService.unsyncedDoctorSessionCount();
      } catch (_) {}
      final name = (await LocalDb.getKv('prof_name')) ?? '';

      int totS = 0;
      for (final v in stuCounts.values) {
        totS += v;
      }

      if (mounted) {
        setState(() {
          _unis = unis;
          _subCounts = counts;
          _allSubjects = allSubs;
          _recentSessions = recent;
          _unsyncedSessions = unsynced;
          _totalStudents = totS;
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
    final ar = appLang.value == 'ar';
    final catalog = await CatalogService.load();
    if (!mounted) return;
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          scrollable: true,
          title: Text(tr('add_university')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: ar ? 'اختيار سريع من الدليل' : 'Quick pick from catalog',
                ),
                items: catalog
                    .map((u) => DropdownMenuItem(value: u.label(ar), child: Text(u.label(ar), overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setD(() => ctrl.text = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                decoration: InputDecoration(labelText: ar ? 'أو اكتب اسم الجامعة/الكلية' : tr('university_name')),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('save'))),
          ],
        ),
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
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: SajjilTheme.emerald.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.radar_rounded, color: SajjilTheme.emerald, size: 19),
            ),
            const SizedBox(width: 9),
            Text(tr('app_name'), style: const TextStyle(fontWeight: FontWeight.w900)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: tr('excuses'),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExcusesInboxPage()));
              await _load();
            },
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.notifications_none_rounded),
                if (_pendingExcuses > 0)
                  Positioned(
                    top: -4,
                    right: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: SajjilTheme.crimson,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        _pendingExcuses > 9 ? '9+' : '$_pendingExcuses',
                        style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: ar ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore',
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupPage()));
              await _load();
            },
            icon: const Icon(Icons.cloud_upload_outlined),
          ),
          IconButton(
            tooltip: tr('settings'),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => SettingsPage(onSwitchRole: widget.onSwitchRole)),
              );
              await _load();
            },
            icon: const Icon(Icons.settings_outlined),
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
          padding: EdgeInsets.zero,
          children: [
            // 1. Curved Navy Header Backdrop + Clean Overlapping Profile & Search Card
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  height: 52,
                  decoration: const BoxDecoration(
                    color: SajjilTheme.slate,
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(99),
                                onTap: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(builder: (_) => ProfilePage(role: widget.role, onSwitchRole: widget.onSwitchRole)),
                                  );
                                  await _load();
                                },
                                child: Stack(
                                  children: [
                                    CircleAvatar(
                                      radius: 25,
                                      backgroundColor: SajjilTheme.cobalt.withValues(alpha: 0.14),
                                      child: const Icon(Icons.school_rounded, color: SajjilTheme.cobaltSky, size: 26),
                                    ),
                                    Positioned(
                                      bottom: 0,
                                      right: 0,
                                      child: Container(
                                        width: 12,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color: signedIn ? SajjilTheme.emerald : SajjilTheme.amber,
                                          shape: BoxShape.circle,
                                          border: Border.all(color: Theme.of(context).cardColor, width: 2),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(builder: (_) => ProfilePage(role: widget.role, onSwitchRole: widget.onSwitchRole)),
                                    );
                                    await _load();
                                  },
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              greetName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900),
                                            ),
                                          ),
                                          if (signedIn) ...[
                                            const SizedBox(width: 4),
                                            const Icon(Icons.verified_rounded, color: SajjilTheme.cobaltSky, size: 16),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        primarySub != null
                                            ? (ar ? '${_unis.length} جامعات • ${_allSubjects.length} مواد • $_totalStudents طالب' : '${_unis.length} unis • ${_allSubjects.length} subjects • $_totalStudents students')
                                            : (ar ? 'اضغط «إضافة جامعة» للبدء' : 'Tap Add University to begin'),
                                        style: TextStyle(fontSize: 11.8, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: () async {
                                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountPage()));
                                  await _load();
                                },
                                borderRadius: BorderRadius.circular(99),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: (signedIn ? SajjilTheme.emerald : SajjilTheme.amber).withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(color: (signedIn ? SajjilTheme.emerald : SajjilTheme.amber).withValues(alpha: 0.5)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        signedIn ? Icons.circle : Icons.cloud_off_rounded,
                                        size: 8,
                                        color: signedIn ? SajjilTheme.emerald : SajjilTheme.amber,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        signedIn ? (ar ? 'متصل' : 'Synced') : (ar ? 'دخول' : 'Sign In'),
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: signedIn ? SajjilTheme.emerald : SajjilTheme.amber),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => const StudentHubPage()),
                              );
                              await _load();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.2)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.person_search_rounded, color: SajjilTheme.cobaltSky, size: 19),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      ar ? 'ابحث عن أي طالب في الكلية بالاسم أو الرقم...' : 'Find any student across courses...',
                                      style: TextStyle(fontSize: 12.2, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                    ),
                                  ),
                                  Icon(Icons.arrow_forward_ios_rounded, size: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 2. Hero One-Tap Broadcast Launcher
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      gradient: SajjilTheme.heroGradient,
                      border: Border.all(color: SajjilTheme.cobalt.withValues(alpha: 0.45)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: SajjilTheme.cobalt.withValues(alpha: 0.24),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(Icons.cell_tower_rounded, color: SajjilTheme.cobaltSky, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                ar ? 'جاهز للتحضير؟' : 'Ready to start?',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15.5),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                primarySub != null
                                    ? (ar ? 'آخر مادة: ${primarySub.name}' : 'Last: ${primarySub.name}')
                                    : (ar ? 'ابدأ بإضافة جامعة ومادة' : 'Add a university first'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 44,
                          child: FilledButton.icon(
                            onPressed: () async {
                              final sub = await _pickSubjectIfNeeded();
                              if (sub == null || !mounted) return;
                              await _promptAndLaunchLecture(context, sub);
                              await _load();
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: SajjilTheme.cobalt,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            icon: const Icon(Icons.play_arrow_rounded, size: 20),
                            label: Text(ar ? 'ابدأ محاضرة' : 'Start', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_unsyncedSessions > 0 || _waitingProofs > 0) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: SajjilTheme.amber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: SajjilTheme.amber.withValues(alpha: 0.55)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.sync_problem_rounded, color: SajjilTheme.amber, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _unsyncedSessions > 0
                                  ? (ar
                                      ? '$_unsyncedSessions محاضرة أوفلاين بانتظار المزامنة'
                                      : '$_unsyncedSessions offline lecture(s) waiting')
                                  : (ar
                                      ? '$_waitingProofs إثبات طلاب مستنيين المطابقة على السيرفر'
                                      : '$_waitingProofs proof(s) waiting on server'),
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                          SizedBox(
                            height: 32,
                            child: TextButton(
                              onPressed: _syncing ? null : _syncNow,
                              child: Text(ar ? 'مزامنة' : 'Sync'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),

                  // 3. UNIVERSITIES — Grouped Vertical Card (clear, clean, keeps + إضافة جامعة!)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.account_balance_rounded, color: SajjilTheme.cobaltSky, size: 19),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(tr('universities'), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900)),
                              ),
                              if (_unis.isEmpty)
                                SizedBox(
                                  height: 34,
                                  child: TextButton.icon(
                                    onPressed: _seedDemo,
                                    icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                                    label: Text(ar ? 'بيانات تجريبية' : 'Load Demo', style: const TextStyle(fontSize: 12)),
                                  ),
                                )
                              else
                                Text(
                                  ar ? 'افتح الجامعة للمواد' : 'Open for subjects',
                                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_unis.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Text(tr('no_universities'), textAlign: TextAlign.center),
                            )
                          else
                            ..._unis.map((u) {
                              final subs = _subCounts[u.id] ?? 0;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(builder: (_) => _SubjectsPage(university: u)),
                                    );
                                    await _load();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.42),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.16)),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: SajjilTheme.emerald.withValues(alpha: 0.16),
                                            borderRadius: BorderRadius.circular(12),
                                          ),
                                          child: const Icon(Icons.account_balance_rounded, color: SajjilTheme.emerald, size: 20),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(u.name, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5)),
                                              Text(
                                                ar ? '$subs مواد • اضغط لفتح المواد والأدوات' : '$subs subjects • Tap to open',
                                                style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                              ),
                                            ],
                                          ),
                                        ),
                                        PopupMenuButton<String>(
                                          padding: EdgeInsets.zero,
                                          onSelected: (v) {
                                            if (v == 'rename') _renameUniversity(u);
                                            if (v == 'delete') _deleteUniversity(u);
                                          },
                                          itemBuilder: (_) => [
                                            PopupMenuItem(value: 'rename', child: Text(ar ? 'تعديل الاسم' : 'Rename')),
                                            PopupMenuItem(value: 'delete', child: Text(tr('delete'), style: const TextStyle(color: SajjilTheme.crimson))),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 4. Quick Tools Grouped Card (Pastel Uniform 2-Column Grid)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.bolt_rounded, color: SajjilTheme.cobaltSky, size: 19),
                              const SizedBox(width: 6),
                              Text(ar ? 'أدوات سريعة' : 'Quick Tools', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                            ],
                          ),
                          const SizedBox(height: 10),
                          GridView.count(
                            crossAxisCount: 2,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 2.95,
                            children: [
                              _QuickToolTile(
                                icon: Icons.backup_rounded,
                                label: ar ? 'النسخ الاحتياطي' : 'Backup',
                                color: SajjilTheme.cobalt,
                                onTap: () async {
                                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupPage()));
                                  await _load();
                                },
                              ),
                              _QuickToolTile(
                                icon: Icons.mark_email_unread_rounded,
                                label: tr('excuses'),
                                color: SajjilTheme.amber,
                                badge: _pendingExcuses > 0 ? '$_pendingExcuses' : null,
                                onTap: () async {
                                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExcusesInboxPage()));
                                  await _load();
                                },
                              ),
                              _QuickToolTile(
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
                              _QuickToolTile(
                                icon: Icons.stars_rounded,
                                label: ar ? 'البونص والماينص' : 'Bonus & Minus',
                                color: SajjilTheme.emerald,
                                onTap: () async {
                                  final sub = await _pickSubjectIfNeeded();
                                  if (sub == null || !mounted) return;
                                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BonusPage(subject: sub)));
                                  await _load();
                                },
                              ),
                              _QuickToolTile(
                                icon: Icons.lock_outline_rounded,
                                label: ar ? 'الدرجات الخاصة' : 'Private Grades',
                                color: SajjilTheme.cobaltSky,
                                onTap: () async {
                                  final sub = await _pickSubjectIfNeeded();
                                  if (sub == null || !mounted) return;
                                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GradesPage(subject: sub)));
                                  await _load();
                                },
                              ),
                              _QuickToolTile(
                                icon: Icons.table_view_rounded,
                                label: ar ? 'تصدير Excel' : 'Export Excel',
                                color: SajjilTheme.mintDeep,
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
                              _QuickToolTile(
                                icon: Icons.qr_code_2_rounded,
                                label: ar ? 'QR سريع' : 'Quick QR',
                                color: SajjilTheme.cobaltDeep,
                                onTap: () async {
                                  final sub = await _pickSubjectIfNeeded();
                                  if (sub == null || !mounted) return;
                                  await _quickLaunchLecture(context, sub, openQr: true);
                                  await _load();
                                },
                              ),
                              _QuickToolTile(
                                icon: _syncing ? Icons.hourglass_top_rounded : Icons.sync_rounded,
                                label: ar ? 'مزامنة الكل' : 'Sync All',
                                color: SajjilTheme.cobaltSky,
                                onTap: _syncing ? () {} : _syncNow,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (_recentSessions.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.history_rounded, color: SajjilTheme.cobaltSky, size: 19),
                                const SizedBox(width: 6),
                                Text(ar ? 'أحدث الجلسات' : 'Recent Sessions', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ..._recentSessions.take(3).map((r) {
                              final mode = (r['mode'] as String?) ?? 'br';
                              final isSynced = ((r['is_synced'] as int?) ?? 1) == 1;
                              final present = (r['present_count'] as int?) ?? 0;
                              final total = (r['total_students'] as int?) ?? 0;
                              final subName = (r['subject_name'] as String?) ?? '';
                              final subCode = (r['subject_code'] as String?) ?? '';
                              final lecTitle = ((r['title'] as String?) ?? '').trim();
                              final code = (r['code'] as String?) ?? '';
                              final startedAt = (r['started_at'] as int?) ?? 0;
                              final accent = mode == 'br' ? SajjilTheme.cobaltSky : SajjilTheme.mint;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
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
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.36),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: accent.withValues(alpha: 0.14),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            mode == 'br' ? Icons.cell_tower_rounded : Icons.radar_rounded,
                                            color: accent,
                                            size: 18,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                lecTitle.isNotEmpty ? '$subName • $lecTitle' : subName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                                              ),
                                              Text(
                                                '${ar ? "كود" : "Code"} $code • $present/$total • ${fmtDateTime(startedAt)}${isSynced ? "" : (ar ? " • أوفلاين" : " • offline")}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: (isSynced ? SajjilTheme.emerald : SajjilTheme.amber).withValues(alpha: 0.16),
                                            borderRadius: BorderRadius.circular(99),
                                          ),
                                          child: Text(
                                            isSynced ? mode.toUpperCase() : (ar ? 'معلّق' : 'Local'),
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w900,
                                              color: isSynced ? SajjilTheme.emerald : SajjilTheme.amber,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),
                  const HardwareStatusBar(showCamera: false),
                  const SizedBox(height: 92),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _promptAndLaunchLecture(
  BuildContext context,
  Subject subject, {
  bool openQr = false,
  String sectionId = '',
  int weekNumber = 1,
}) async {
  final ar = appLang.value == 'ar';
  final titleCtrl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ar ? 'بدء محاضرة — ${subject.name}' : 'Start Lecture — ${subject.name}'),
      content: TextField(
        controller: titleCtrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => Navigator.pop(ctx, true),
        decoration: InputDecoration(
          labelText: ar ? 'اسم المحاضرة (اختياري)' : 'Lecture name (optional)',
          hintText: ar ? 'مثال: محاضرة 4 — مراجعة الميدتيرم' : 'e.g. Lecture 4 — Midterm Review',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: SajjilTheme.emeraldDark, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, true),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(ar ? 'ابدأ المحاضرة' : 'Start'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await _quickLaunchLecture(
    context,
    subject,
    openQr: openQr,
    sectionId: sectionId,
    weekNumber: weekNumber,
    title: titleCtrl.text.trim(),
  );
}

Future<void> _quickLaunchLecture(
  BuildContext context,
  Subject subject, {
  bool openQr = false,
  String sectionId = '',
  int weekNumber = 1,
  String title = '',
}) async {
  final mode = openQr ? 'br' : ((await LocalDb.getKv('last_mode')) ?? 'br');
  final code = mode == 'br' ? SignalV2.generateBrCode(maxHops: 2) : SignalV2.generateAtCode();
  final s = await LocalDb.createSession(
    subjectId: subject.id,
    code: code,
    title: title.trim(),
    secret: SajjilSecurity.generateSessionSecret(),
    mode: mode,
    maxHops: mode == 'br' ? 2 : 0,
    windowHours: 12,
    sectionId: sectionId,
    weekNumber: weekNumber,
  );
  if (SupabaseService.isSignedIn) {
    unawaited(SupabaseService.ensureSubjectSynced(subjectId: subject.id, name: subject.name, code: subject.code));
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => LiveLecturePage(subject: subject, session: s)),
  );
}

class _QuickToolTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final String? badge;
  final VoidCallback onTap;

  const _QuickToolTile({
    required this.icon,
    required this.label,
    required this.color,
    this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.28)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6.5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 17),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: SajjilTheme.crimson, borderRadius: BorderRadius.circular(99)),
                  child: Text(badge!, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900)),
                ),
            ],
          ),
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
    if (SupabaseService.isSignedIn) {
      await SupabaseService.renameSubjectRemote(subjectId: s.id, name: nameCtrl.text, code: codeCtrl.text);
    }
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
    if (SupabaseService.isSignedIn) {
      await SupabaseService.deleteSubjectRemote(s.id);
    }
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
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: ar ? 'ابدأ محاضرة الآن' : 'Start Lecture',
                          icon: const Icon(Icons.play_circle_fill_rounded, color: SajjilTheme.cobaltSky, size: 30),
                          onPressed: () async {
                            await _promptAndLaunchLecture(context, s);
                            await _load();
                          },
                        ),
                        PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'rename') _renameSubject(s);
                            if (v == 'delete') _deleteSubject(s);
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'rename', child: Text(ar ? 'تعديل' : 'Edit')),
                            PopupMenuItem(value: 'delete', child: Text(tr('delete'), style: const TextStyle(color: SajjilTheme.crimson))),
                          ],
                        ),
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
  List<SubjectSection> _sections = [];
  Map<String, SubjectSection> _sectionMap = {};
  Map<String, int> _counts = {};
  Map<String, int> _lecCounts = {};
  Map<String, int> _bonus = {};
  String _stuQuery = '';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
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
    final sections = await LocalDb.getSections(widget.subject.id);
    final counts = await LocalDb.getPresentCounts(widget.subject.id);
    final lecCounts = await LocalDb.getSessionAttendanceCounts(widget.subject.id);
    final bonus = await LocalDb.getAdjustmentTotals(widget.subject.id);
    if (mounted) {
      setState(() {
        _students = students;
        _sessions = sessions;
        _sections = sections;
        _sectionMap = {for (final sec in sections) sec.id: sec};
        _counts = counts;
        _lecCounts = lecCounts;
        _bonus = bonus;
      });
    }
  }

  String _dayLabel(int d, bool ar) {
    const arDays = ['السبت', 'الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة'];
    const enDays = ['Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri'];
    final i = d.clamp(0, 6);
    return ar ? arDays[i] : enDays[i];
  }

  String _policyLabel(String p, bool ar) {
    switch (p) {
      case 'pending':
        return ar ? 'ينتظر موافقة' : 'Approval';
      case 'deny':
        return ar ? 'ممنوع الضيوف' : 'Deny guests';
      default:
        return ar ? 'ضيف بعلامة' : 'Flag guest';
    }
  }

  Future<void> _addSectionDialog() async {
    final ar = appLang.value == 'ar';
    final nameC = TextEditingController(text: '${ar ? "سكشن" : "Section"} ${_sections.length + 1}');
    final roomC = TextEditingController();
    final startC = TextEditingController(text: '09:00');
    final endC = TextEditingController(text: '11:00');
    int day = 3; // Tuesday default
    String kind = 'section';
    String guestPolicy = 'allow_flag';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(ar ? 'إضافة سكشن / معمل جديد' : 'Add Section / Lab'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameC, autofocus: true, decoration: InputDecoration(labelText: ar ? 'اسم السكشن (مثلاً: سكشن 1)' : 'Section name')),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'section', label: Text(ar ? 'سكشن' : 'Section')),
                    ButtonSegment(value: 'lab', label: Text(ar ? 'معمل' : 'Lab')),
                  ],
                  selected: {kind},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setD(() => kind = s.first),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  initialValue: day,
                  decoration: InputDecoration(labelText: ar ? 'اليوم' : 'Day'),
                  items: List.generate(7, (i) => DropdownMenuItem(value: i, child: Text(_dayLabel(i, ar)))),
                  onChanged: (v) => setD(() => day = v ?? 0),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: TextField(controller: startC, decoration: InputDecoration(labelText: ar ? 'من الساعة' : 'From'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: endC, decoration: InputDecoration(labelText: ar ? 'إلى الساعة' : 'To'))),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(controller: roomC, decoration: InputDecoration(labelText: ar ? 'القاعة / المعمل (اختياري)' : 'Room (optional)')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: guestPolicy,
                  decoration: InputDecoration(labelText: ar ? 'طالب من سكشن تاني؟' : 'Cross-section guest?'),
                  items: [
                    DropdownMenuItem(value: 'allow_flag', child: Text(ar ? 'مسموح مع علامة «ضيف»' : 'Allow & flag guest')),
                    DropdownMenuItem(value: 'pending', child: Text(ar ? 'ينتظر موافقة المعيد' : 'Require approval')),
                    DropdownMenuItem(value: 'deny', child: Text(ar ? 'ممنوع + تنبيه' : 'Deny with alert')),
                  ],
                  onChanged: (v) => setD(() => guestPolicy = v ?? 'allow_flag'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
          ],
        ),
      ),
    );
    if (ok != true || nameC.text.trim().isEmpty) return;
    await LocalDb.addSection(
      subjectId: widget.subject.id,
      name: nameC.text.trim(),
      kind: kind,
      dayOfWeek: day,
      startTime: startC.text.trim(),
      endTime: endC.text.trim(),
      room: roomC.text.trim(),
      guestPolicy: guestPolicy,
    );
    await _load();
  }

  Future<void> _startSectionSession(SubjectSection sec) async {
    final ar = appLang.value == 'ar';
    int maxWk = 0;
    for (final s in _sessions) {
      if (s.sectionId == sec.id && s.weekNumber > maxWk) maxWk = s.weekNumber;
    }
    final wkC = TextEditingController(text: '${maxWk + 1}');
    final titleC = TextEditingController(text: '${sec.name} — أسبوع ${maxWk + 1}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'بدء ${sec.name}' : 'Start ${sec.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleC,
              decoration: InputDecoration(labelText: ar ? 'اسم الجلسة / المحاضرة (اختياري)' : 'Session title (optional)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: wkC,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: ar ? 'رقم الأسبوع الدراسي' : 'Week number'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: SajjilTheme.cobalt, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(ar ? 'ابدأ الآن' : 'Start'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final wk = int.tryParse(normalizeDigits(wkC.text).trim()) ?? (maxWk + 1);
    await _quickLaunchLecture(context, widget.subject, sectionId: sec.id, weekNumber: wk < 1 ? 1 : wk, title: titleC.text.trim());
    await _load();
  }

  Future<void> _assignStudentSection(StudentRecord st) async {
    final ar = appLang.value == 'ar';
    if (_sections.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'أضف سكشن الأول من تبويب «السكاشن».' : 'Add a section first.')),
      );
      return;
    }
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text(ar ? 'تحديد سكشن: ${st.name}' : 'Assign section: ${st.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.clear_rounded),
              title: Text(ar ? 'بدون سكشن محدد' : 'Unassigned'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
            ..._sections.map(
              (sec) => ListTile(
                leading: Icon(sec.kind == 'lab' ? Icons.science_rounded : Icons.groups_rounded, color: SajjilTheme.cobaltSky),
                title: Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${_dayLabel(sec.dayOfWeek, ar)} • ${sec.startTime}–${sec.endTime}${sec.room.isNotEmpty ? " • ${sec.room}" : ""}'),
                trailing: st.homeSectionId == sec.id ? const Icon(Icons.check_circle_rounded, color: SajjilTheme.emerald) : null,
                onTap: () => Navigator.pop(ctx, sec.id),
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    await LocalDb.setStudentSection(widget.subject.id, st.studentId, chosen);
    await _load();
  }

  Future<void> _exportSectionExcelPicker(SubjectSection sec) async {
    final ar = appLang.value == 'ar';
    final secSessions = _sessions.where((s) => s.sectionId == sec.id).toList();
    if (secSessions.isEmpty) {
      try {
        await ReportService.exportSectionExcel(subject: widget.subject, section: sec);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text(
              ar ? 'تصدير Excel — ${sec.name}' : 'Export Excel — ${sec.name}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
            ListTile(
              leading: CircleAvatar(
                backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                child: const Icon(Icons.table_chart_rounded, color: SajjilTheme.emerald),
              ),
              title: Text(ar ? 'شامل السكشن (كل الأسابيع + الميعاد البديل)' : 'Full Section (all weeks)', style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(ar ? 'يعرض طلاب ${sec.name} وكل حالة حضور أو حضور بميعاد بديل' : 'Shows enrolled & guest attendance across sessions'),
              onTap: () async {
                Navigator.pop(ctx);
                try {
                  await ReportService.exportSectionExcel(subject: widget.subject, section: sec);
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                }
              },
            ),
            const Divider(height: 18),
            Text(
              ar ? 'أو اختر ميعاد محدد من ${sec.name}:' : 'Or pick a specific date/session:',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            ...secSessions.map(
              (s) => ListTile(
                leading: const Icon(Icons.event_note_rounded, color: SajjilTheme.cobaltSky),
                title: Text(
                  '${ar ? "أسبوع" : "Week"} ${s.weekNumber}${s.title.isNotEmpty ? " • ${s.title}" : ""} • ${s.code}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text('${fmtDateTime(s.startedAt)} • ${_lecCounts[s.id] ?? 0} ${ar ? "حاضر" : "present"}'),
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await ReportService.exportSessionExcel(subject: widget.subject, session: s);
                  } catch (e) {
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionsTab() {
    final ar = appLang.value == 'ar';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 100),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                ar
                    ? 'استورد Excel لكل سكشن، ابدأ التحضير، أو صدّر Excel شامل للسكشن أو لميعاد محدد.'
                    : 'Import Excel per section, start roll call, or export section/date Excel.',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 40,
              child: FilledButton.tonalIcon(
                onPressed: _addSectionDialog,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(ar ? 'إضافة سكشن' : 'Add'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_sections.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                ar ? 'لسه مفيش سكاشن أو معامل للمادة دي.\nاضغط «إضافة سكشن» لتنظيم المواعيد المختلفة.' : 'No sections yet.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          ..._sections.map((sec) {
            final enrolled = _students.where((st) => st.homeSectionId == sec.id).length;
            final secSessionsCount = _sessions.where((s) => s.sectionId == sec.id).length;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: SajjilTheme.cobaltSky.withValues(alpha: 0.16),
                            child: Icon(
                              sec.kind == 'lab' ? Icons.science_rounded : Icons.groups_rounded,
                              color: SajjilTheme.cobaltSky,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                                Text(
                                  '${_dayLabel(sec.dayOfWeek, ar)} • ${sec.startTime}–${sec.endTime}'
                                  '${sec.room.isNotEmpty ? " • ${sec.room}" : ""}\n'
                                  '${ar ? "$enrolled طالب • $secSessionsCount جلسة • ${_policyLabel(sec.guestPolicy, ar)}" : "$enrolled students • $secSessionsCount sessions"}',
                                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuButton<String>(
                            onSelected: (v) async {
                              if (v == 'delete') {
                                await LocalDb.deleteSection(sec.id);
                              } else {
                                await LocalDb.updateSectionGuestPolicy(sec.id, v);
                              }
                              await _load();
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(value: 'allow_flag', child: Text(ar ? 'الضيوف: مسموح بعلامة' : 'Guests: Flag')),
                              PopupMenuItem(value: 'pending', child: Text(ar ? 'الضيوف: موافقة أولًا' : 'Guests: Approve')),
                              PopupMenuItem(value: 'deny', child: Text(ar ? 'الضيوف: ممنوع' : 'Guests: Deny')),
                              const PopupMenuDivider(),
                              PopupMenuItem(value: 'delete', child: Text(tr('delete'), style: const TextStyle(color: SajjilTheme.crimson))),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 38,
                              child: FilledButton.icon(
                                onPressed: () => _startSectionSession(sec),
                                style: FilledButton.styleFrom(
                                  backgroundColor: SajjilTheme.emeraldDark,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                                label: Text(ar ? 'بدء' : 'Start', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: SizedBox(
                              height: 38,
                              child: OutlinedButton.icon(
                                onPressed: () => _importExcel(preselectedSectionId: sec.id),
                                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                                icon: const Icon(Icons.upload_file_rounded, size: 16),
                                label: Text(ar ? 'استيراد' : 'Import', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: SizedBox(
                              height: 38,
                              child: OutlinedButton.icon(
                                onPressed: () => _exportSectionExcelPicker(sec),
                                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                                icon: const Icon(Icons.table_view_rounded, size: 16, color: SajjilTheme.cobaltSky),
                                label: Text('Excel', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
      ],
    );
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

  Future<void> _importExcel({String? preselectedSectionId}) async {
    final ar = appLang.value == 'ar';
    ImportTable? table;
    try {
      table = await ReportService.pickSpreadsheet();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: SajjilTheme.crimson,
            content: Text(
              ar ? 'فشل قراءة الملف: $e' : 'Failed to read file: $e',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
      }
      return;
    }
    if (table == null || !mounted) return;
    final parsedTable = table;
    if (parsedTable.rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ar ? 'الملف فاضي — مفيش صفوف طلاب.' : 'File is empty.')),
      );
      return;
    }
    final colCount = parsedTable.rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    if (colCount == 0) return;

    final detected = ReportService.detectStudentColumns(parsedTable.rows);
    int idCol = detected.idCol.clamp(0, colCount - 1);
    int nameCol = detected.nameCol.clamp(0, colCount - 1);
    String selectedSectionId = preselectedSectionId ?? '';

    String sampleOf(int c) {
      final samples = <String>[];
      for (final r in parsedTable.rows.take(8)) {
        if (c < r.length && r[c].trim().isNotEmpty) {
          final t = r[c].trim();
          samples.add(t.length > 16 ? '${t.substring(0, 16)}…' : t);
          if (samples.length == 2) break;
        }
      }
      return samples.isEmpty ? '—' : samples.join(' | ');
    }

    int countValid(int idC, int nameC) {
      final seen = <String>{};
      for (final row in parsedTable.rows) {
        if (row.length <= idC || row.length <= nameC) continue;
        final cleanId = normalizeDigits(row[idC]).replaceAll(RegExp(r'\D'), '');
        final name = row[nameC].trim();
        if (cleanId.length >= 4 && cleanId.length <= 20 && name.isNotEmpty) {
          seen.add(cleanId);
        }
      }
      return seen.length;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final validCount = countValid(idCol, nameCol);
          final skippedCount = parsedTable.rows.length - validCount;
          return AlertDialog(
            scrollable: true,
            title: Text(tr('map_columns')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ar ? 'تم قراءة ${parsedTable.rows.length} صف من «${parsedTable.fileName}»' : 'Read ${parsedTable.rows.length} rows from "${parsedTable.fileName}"',
                  style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: idCol,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('col_id')),
                  items: List.generate(colCount, (c) => DropdownMenuItem(value: c, child: Text('${ar ? "عمود" : "Col"} ${c + 1}: ${sampleOf(c)}', overflow: TextOverflow.ellipsis))),
                  onChanged: (v) => setD(() => idCol = v ?? 0),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: nameCol,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('col_name')),
                  items: List.generate(colCount, (c) => DropdownMenuItem(value: c, child: Text('${ar ? "عمود" : "Col"} ${c + 1}: ${sampleOf(c)}', overflow: TextOverflow.ellipsis))),
                  onChanged: (v) => setD(() => nameCol = v ?? 0),
                ),
                if (_sections.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _sections.any((s) => s.id == selectedSectionId) ? selectedSectionId : '',
                    isExpanded: true,
                    decoration: InputDecoration(labelText: ar ? 'ربط الطلاب بسكشن (اختياري)' : 'Assign to section (optional)'),
                    items: [
                      DropdownMenuItem(value: '', child: Text(ar ? 'كل المادة (بدون سكشن محدد)' : 'Whole subject (no section)')),
                      ..._sections.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))),
                    ],
                    onChanged: (v) => setD(() => selectedSectionId = v ?? ''),
                  ),
                ],
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: (validCount > 0 ? SajjilTheme.emerald : SajjilTheme.crimson).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ar ? 'طلاب صالحين للاستيراد: $validCount' : 'Valid students: $validCount',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                          color: validCount > 0 ? SajjilTheme.emerald : SajjilTheme.crimson,
                        ),
                      ),
                      Text(
                        ar ? 'صفوف متجاهَلة (عناوين/فارغة/مكررة): $skippedCount' : 'Skipped rows: $skippedCount',
                        style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
              FilledButton(
                onPressed: validCount == 0 ? null : () => Navigator.pop(ctx, true),
                child: Text(tr('import_btn')),
              ),
            ],
          );
        },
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
        bulk.add({'id': cleanId, 'name': name});
        imported++;
      }
    }
    if (bulk.isNotEmpty) {
      await LocalDb.upsertStudentsBulk(widget.subject.id, bulk, homeSectionId: selectedSectionId);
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: imported > 0 ? SajjilTheme.emeraldDark : SajjilTheme.amber,
          content: Text(
            imported == 0
                ? (ar ? 'مفيش طلاب اتطابقوا — راجع اختيار عمود الرقم الجامعي وعمود الاسم.' : 'No valid rows matched — check column selection.')
                : (syncedCount > 0
                    ? (ar
                        ? 'تم استيراد $imported طالب وربطهم تلقائيًا بالرقم الجامعي على السيرفر ✓'
                        : 'Imported $imported & linked $syncedCount on Supabase ✓')
                    : tr('import_done').replaceAll('{n}', '$imported')),
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _sendSubjectAlert() async {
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
    String kind = 'cancelled';
    final msgC = TextEditingController(
      text: ar ? 'تم إلغاء محاضرة اليوم — هنعوضها في أقرب وقت.' : 'Today\'s lecture is cancelled.',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(ar ? 'إشعار لطلاب ${widget.subject.name}' : 'Alert for ${widget.subject.name}'),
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
      subjectId: widget.subject.id,
      subjectName: widget.subject.name,
      subjectCode: widget.subject.code,
      kind: kind,
      message: msgC.text.trim(),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sent
                ? (ar ? 'تم إرسال الإشعار لكل طلاب ${widget.subject.name} ✓ (صالح 7 أيام)' : 'Alert sent ✓')
                : (ar ? 'تعذّر الإرسال — تأكد من الإنترنت' : 'Send failed'),
          ),
        ),
      );
    }
  }

  Widget _buildToolsTab() {
    final ar = appLang.value == 'ar';
    final tools = [
      (
        Icons.stars_rounded,
        SajjilTheme.emerald,
        ar ? 'البونص والماينص' : 'Bonus / Minus',
        ar ? 'فردي أو جماعي للمادة' : 'Individual or bulk',
        () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BonusPage(subject: widget.subject)));
          await _load();
        }
      ),
      (
        Icons.lock_outline_rounded,
        SajjilTheme.cobaltSky,
        ar ? 'الدرجات الخاصة' : 'Private Grades',
        ar ? 'رفع Excel لكل طالب لوحده' : 'Upload private Excel',
        () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GradesPage(subject: widget.subject)));
        }
      ),
      (
        Icons.poll_rounded,
        SajjilTheme.violet,
        ar ? 'الاستبيانات' : 'Surveys',
        ar ? 'تصويت وآراء طلاب المادة' : 'Course polls',
        () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfSurveysPage(subject: widget.subject)));
        }
      ),
      (
        Icons.table_view_rounded,
        SajjilTheme.mint,
        ar ? 'Excel كل طلاب المادة' : 'Full Subject Excel',
        ar ? 'تقرير الحضور والنسب الشامل' : 'All students & attendance',
        () async {
          try {
            await ReportService.exportSubjectExcel(widget.subject);
          } catch (e) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
          }
        }
      ),
      (
        Icons.campaign_rounded,
        SajjilTheme.crimson,
        ar ? 'إلغاء / تنبيه' : 'Cancel / Alert',
        ar ? 'إشعار فوري لطلاب المادة' : 'Alert enrolled students',
        _sendSubjectAlert
      ),
      (
        Icons.qr_code_2_rounded,
        SajjilTheme.amber,
        ar ? 'كود / QR المادة' : 'Share QR',
        ar ? 'انضمام الطلاب للمادة' : 'Student join code',
        _showShareQr
      ),
      (
        Icons.mark_email_unread_rounded,
        SajjilTheme.amber,
        tr('excuses'),
        ar ? 'مراجعة الأعذار الواردة' : 'Review excuses',
        () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExcusesInboxPage()));
        }
      ),
      (
        Icons.auto_awesome_rounded,
        SajjilTheme.cobaltSky,
        ar ? 'مساعد المادة الذكي' : 'Subject AI',
        ar ? 'ملخصات وخطر الغياب' : 'Insights & summaries',
        () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => AiAssistantPage(subjects: [widget.subject])));
        }
      ),
    ];

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.25,
      ),
      itemCount: tools.length,
      itemBuilder: (_, i) {
        final t = tools[i];
        return Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: t.$5,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: t.$2.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(t.$1, color: t.$2, size: 22),
                  ),
                  const Spacer(),
                  Text(t.$3, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5)),
                  Text(t.$4, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.subject.name} (${widget.subject.code})', overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: 'Share QR', onPressed: _showShareQr, icon: const Icon(Icons.qr_code_2_rounded)),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: SajjilTheme.emerald,
          unselectedLabelColor: Colors.white70,
          indicatorColor: SajjilTheme.emerald,
          tabs: [
            Tab(text: '${tr('lectures')} (${_sessions.length})'),
            Tab(text: '${ar ? "السكاشن" : "Sections"} (${_sections.length})'),
            Tab(text: '${tr('students')} (${_students.length})'),
            Tab(text: ar ? 'الأدوات' : 'Tools'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await _promptAndLaunchLecture(context, widget.subject);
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
                    final secName = _sectionMap[s.sectionId]?.name;
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: (secName != null ? SajjilTheme.cobaltSky : SajjilTheme.emerald).withValues(alpha: 0.16),
                          child: Icon(
                            secName != null ? Icons.groups_rounded : (s.mode == 'br' ? Icons.cell_tower_rounded : Icons.radar_rounded),
                            color: secName != null ? SajjilTheme.cobaltSky : SajjilTheme.emerald,
                          ),
                        ),
                        title: Text(
                          '${secName != null ? "$secName (أسبوع ${s.weekNumber}) • " : ""}'
                          '${s.title.isNotEmpty ? "${s.title} • " : ""}'
                          '${s.code} • ${s.mode.toUpperCase()}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '${fmtDateTime(s.startedAt)} • ${_lecCounts[s.id] ?? 0} / ${_students.length}'
                          '${s.note.trim().isNotEmpty ? "\n📝 ${s.note.trim()}" : ""}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: appLang.value == 'ar' ? 'تسمية / تعديل الاسم' : 'Rename lecture',
                              icon: const Icon(Icons.edit_rounded, color: SajjilTheme.cobaltSky, size: 19),
                              onPressed: () async {
                                final ar = appLang.value == 'ar';
                                final tc = TextEditingController(text: s.title);
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (dCtx) => AlertDialog(
                                    title: Text(ar ? 'اسم المحاضرة' : 'Lecture Name'),
                                    content: TextField(
                                      controller: tc,
                                      autofocus: true,
                                      decoration: InputDecoration(
                                        labelText: ar ? 'الاسم (مثال: محاضرة 3 — الشبكات)' : 'Title',
                                      ),
                                    ),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(tr('cancel'))),
                                      FilledButton(onPressed: () => Navigator.pop(dCtx, true), child: Text(tr('save'))),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await LocalDb.updateSessionTitle(s.id, tc.text);
                                  await _load();
                                }
                              },
                            ),
                            IconButton(
                              tooltip: appLang.value == 'ar' ? 'تصدير Excel للمحاضرة' : 'Export Excel',
                              icon: const Icon(Icons.table_view_rounded, color: SajjilTheme.emerald, size: 20),
                              onPressed: () async {
                                try {
                                  await ReportService.exportSessionExcel(subject: widget.subject, session: s);
                                } catch (e) {
                                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                                }
                              },
                            ),
                            IconButton(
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
                          ],
                        ),
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiveLecturePage(subject: widget.subject, session: s)));
                          await _load();
                        },
                      ),
                    );
                  },
                ),
          _buildSectionsTab(),
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: OutlinedButton.icon(
                          onPressed: _addStudent,
                          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                          icon: const Icon(Icons.person_add_rounded, size: 17),
                          label: Text(tr('add_student'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: OutlinedButton.icon(
                          onPressed: () => _importExcel(),
                          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                          icon: const Icon(Icons.upload_file_rounded, size: 17),
                          label: Text(tr('import_excel'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 42,
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          try {
                            await ReportService.exportSubjectExcel(widget.subject);
                          } catch (e) {
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                          }
                        },
                        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                        icon: const Icon(Icons.table_view_rounded, size: 17, color: SajjilTheme.emerald),
                        label: Text(appLang.value == 'ar' ? 'Excel الكل' : 'Excel', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          hintText: appLang.value == 'ar' ? 'ابحث عن طالب بالاسم أو الرقم...' : 'Search students...',
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _stuQuery = v.trim().toLowerCase()),
                      ),
                    ),
                    if (_students.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: appLang.value == 'ar' ? 'مسح كل الطلاب' : 'Clear all students',
                        icon: const Icon(Icons.delete_sweep_outlined, color: SajjilTheme.crimson),
                        onPressed: () async {
                          final ar = appLang.value == 'ar';
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (dCtx) => AlertDialog(
                              title: Text(ar ? 'مسح كل طلاب المادة؟' : 'Clear all students?'),
                              content: Text(
                                ar
                                    ? 'سيتم مسح ${_students.length} طالب من القائمة المحلية للمادة «${widget.subject.name}».'
                                    : 'This removes ${_students.length} students from the local list.',
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(dCtx, false), child: Text(tr('cancel'))),
                                FilledButton(
                                  style: FilledButton.styleFrom(backgroundColor: SajjilTheme.crimson, foregroundColor: Colors.white),
                                  onPressed: () => Navigator.pop(dCtx, true),
                                  child: Text(ar ? 'مسح الكل' : 'Clear all'),
                                ),
                              ],
                            ),
                          );
                          if (ok == true) {
                            await LocalDb.deleteAllStudents(widget.subject.id);
                            if (SupabaseService.isSignedIn) {
                              unawaited(SupabaseService.deleteEnrollmentsRemote(subjectId: widget.subject.id));
                            }
                            await _load();
                          }
                        },
                      ),
                    ],
                  ],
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
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 3,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text('${st.studentId} • $present/$totLec (${(pct * 100).round()}%)'),
                                    if (st.homeSectionId.isNotEmpty && _sectionMap[st.homeSectionId] != null)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: SajjilTheme.cobaltSky.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(99),
                                        ),
                                        child: Text(
                                          _sectionMap[st.homeSectionId]!.name,
                                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: SajjilTheme.cobaltSky),
                                        ),
                                      ),
                                  ],
                                ),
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
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_sections.isNotEmpty)
                                  IconButton(
                                    tooltip: ar ? 'تحديد السكشن' : 'Assign section',
                                    icon: const Icon(Icons.groups_outlined, color: SajjilTheme.cobaltSky, size: 20),
                                    onPressed: () => _assignStudentSection(st),
                                  ),
                                IconButton(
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
                                  if (SupabaseService.isSignedIn) {
                                    unawaited(
                                      SupabaseService.deleteEnrollmentsRemote(
                                        subjectId: widget.subject.id,
                                        studentIds: [st.studentId],
                                      ),
                                    );
                                  }
                                  await _load();
                                }
                              },
                            ),
                              ],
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
          _buildToolsTab(),
        ],
      ),
    );
  }
}
