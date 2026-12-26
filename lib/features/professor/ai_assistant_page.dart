import 'dart:convert';
import 'dart:io' show File;
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/signal_v2.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/ad_service.dart';
import '../../services/entitlement_service.dart';
import '../../services/offline_sync_service.dart';
import '../../services/report_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/floating_ai_orb.dart';
import '../profile/profile_page.dart';
import '../settings/settings_page.dart';
import '../shared/account_page.dart';
import '../shared/support_page.dart';
import '../shared/surveys_pages.dart';
import 'backup_page.dart';
import 'bonus_page.dart';
import 'excuses_inbox_page.dart';
import 'grades_page.dart';
import 'live_lecture_page.dart';
import 'student_hub_page.dart';

class _ChatMsg {
  final bool fromUser;
  final String text;
  final String? actionLabel;
  final Future<void> Function()? onAction;
  final bool isDanger;
  final bool actionDone;
  final int? creditsUsed;
  final String? sourcePrompt;
  final bool canTrainFeedback;
  final bool trainSent;
  final String? previewTitle;
  final List<String>? previewHeaders;
  final List<List<String>>? previewRows;
  final String? filePath;
  final bool fileIsPdf;

  const _ChatMsg({
    required this.fromUser,
    required this.text,
    this.actionLabel,
    this.onAction,
    this.isDanger = false,
    this.actionDone = false,
    this.creditsUsed,
    this.sourcePrompt,
    this.canTrainFeedback = false,
    this.trainSent = false,
    this.previewTitle,
    this.previewHeaders,
    this.previewRows,
    this.filePath,
    this.fileIsPdf = false,
  });

  _ChatMsg markActionDone() => _ChatMsg(
        fromUser: fromUser,
        text: text,
        actionLabel: actionLabel,
        onAction: onAction,
        isDanger: isDanger,
        actionDone: true,
        creditsUsed: creditsUsed,
        sourcePrompt: sourcePrompt,
        canTrainFeedback: canTrainFeedback,
        trainSent: trainSent,
        previewTitle: previewTitle,
        previewHeaders: previewHeaders,
        previewRows: previewRows,
        filePath: filePath,
        fileIsPdf: fileIsPdf,
      );
}

/// «Prof» — مساعد سجّل الذكي المرن (v8):
///   - اسم وهوية Prof الطريفة (متزامنة مع أيقونة ProfMascotAvatar العائمة)
///   - يعرض الحد اليومي والأسبوعي فقط للدكتور بوضوح تام
///   - ينفّذ خطوات متسلسلة (مثل إنشاء جامعتين ونقل المواد بينها في أمر واحد!)
///   - تقارير Excel/PDF بالتقديرات والدرجات % أو نسب الحضور
///   - رسائل مخصّصة لطلاب المادة أو طلاب محددين + زر تدريب مستمر لإدارة المنصة
class AiAssistantPage extends StatefulWidget {
  final List<Subject> subjects;
  const AiAssistantPage({super.key, this.subjects = const []});

  @override
  State<AiAssistantPage> createState() => _AiAssistantPageState();
}

class _AiAssistantPageState extends State<AiAssistantPage> {
  final _inputC = TextEditingController();
  final _scrollC = ScrollController();
  final List<_ChatMsg> _msgs = [];
  List<Subject> _subjects = [];
  bool _busy = false;
  bool _canUseAi = true;
  bool _isAiPro = false;
  Map<String, dynamic>? _quota;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => aiOrbInChat.value = true);
    _init();
  }

  Future<void> _init() async {
    final ent = await EntitlementService.load(forceRefresh: SupabaseService.isSignedIn);
    final subs = widget.subjects.isNotEmpty ? widget.subjects : await LocalDb.getAllSubjects();
    final quota = SupabaseService.isSignedIn ? await SupabaseService.fetchMyAiQuota() : null;
    final savedRows = await LocalDb.getAiMessages(limit: 120);
    final ar = appLang.value == 'ar';
    final allowed = EntitlementService.canUse('ai') || ent.role == 'doctor' || ent.role == 'assistant' || !ent.signedIn;
    if (!mounted) return;
    setState(() {
      _subjects = subs;
      _canUseAi = allowed;
      _isAiPro = ent.isAiProActive;
      _quota = quota;
      _msgs.clear();
      if (savedRows.isEmpty) {
        _msgs.add(_ChatMsg(
          fromUser: false,
          text: ar
              ? (_isAiPro
                  ? 'أهلًا يا دكتور! معاك Prof (بروف) 🎓\nباقة AI Pro شغّالة بالكامل وبفتكر محادثتنا وأنفّذ أوامر متعددة بالترتيب:\n• إنشاء وتعديل جامعات ونقل المواد بينها\n• ملفات Excel أو PDF حسب التقديرات/الدرجات % أو الحضور\n• إرسال رسالة ومعلومة لكل طلبة مادة أو لطلاب محددين\n• بونص/ماينص بقواعد ذكية أو تحضير يدوي\n• تذكير على موبايلك أو اختيار طالب عشوائي\n\nمحادثتك محفوظة محليًا على جهازك فقط.'
                  : 'أهلًا يا دكتور! أنا Prof — أقدر أجاوبك على مواعيدك والحضور وملخص آراء الطلبة، والأزرار السريعة فوق مجانية دائمًا.')
              : 'Hi Professor! I am Prof — ready to help with your lectures, students, rosters, and reports.',
        ));
      } else {
        for (final r in savedRows) {
          _msgs.add(_ChatMsg(
            fromUser: (r['from_user'] as int?) == 1,
            text: '${r['text'] ?? ''}',
            creditsUsed: r['credits_used'] as int?,
          ));
        }
      }
    });
    _scrollEnd();
  }

  void _scrollEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollC.hasClients) {
        _scrollC.animateTo(
          _scrollC.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _addUser(String text, {bool persist = true}) async {
    if (persist) await LocalDb.addAiMessage(fromUser: true, text: text);
    if (!mounted) return;
    setState(() {
      _msgs.add(_ChatMsg(fromUser: true, text: text));
      _busy = true;
    });
    _scrollEnd();
  }

  Future<void> _addBot(
    String text, {
    String? actionLabel,
    Future<void> Function()? onAction,
    bool isDanger = false,
    int? creditsUsed,
    String? sourcePrompt,
    bool canTrainFeedback = false,
    bool persist = true,
    String? previewTitle,
    List<String>? previewHeaders,
    List<List<String>>? previewRows,
    String? filePath,
    bool fileIsPdf = false,
  }) async {
    if (persist) {
      await LocalDb.addAiMessage(fromUser: false, text: text, creditsUsed: creditsUsed);
    }
    if (!mounted) return;
    setState(() {
      _msgs.add(_ChatMsg(
        fromUser: false,
        text: text,
        actionLabel: actionLabel,
        onAction: onAction,
        isDanger: isDanger,
        creditsUsed: creditsUsed,
        sourcePrompt: sourcePrompt,
        canTrainFeedback: canTrainFeedback,
        previewTitle: previewTitle,
        previewHeaders: previewHeaders,
        previewRows: previewRows,
        filePath: filePath,
        fileIsPdf: fileIsPdf,
      ));
      _busy = false;
    });
    _scrollEnd();
  }

  Future<void> _showTablePreviewModal({
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
    String? filePath,
    bool isPdf = false,
  }) async {
    final ar = appLang.value == 'ar';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        builder: (ctx, sc) => SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Row(
                  children: [
                    Icon(
                      isPdf ? Icons.picture_as_pdf_rounded : Icons.table_view_rounded,
                      color: isPdf ? SajjilTheme.crimson : SajjilTheme.emerald,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                          Text(
                            ar ? '${rows.length} صف • محفوظ محليًا على جهازك' : '${rows.length} rows • Saved locally',
                            style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (filePath != null && filePath.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          final ok = await ReportService.shareReportFile(filePath: filePath, title: title, isPdf: isPdf);
                          if (!ok && ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text(ar ? 'مفيش تطبيق فتح خارجي متاح الآن — الملف محفوظ بأمان داخل أرشيفك.' : 'No external viewer available — saved safely inside Archive.')),
                            );
                          }
                        },
                        icon: const Icon(Icons.share_rounded, size: 16),
                        label: Text(ar ? 'مشاركة / فتح' : 'Open / Share', style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: rows.isEmpty || headers.isEmpty
                    ? Center(child: Text(ar ? 'مفيش صفوف للعرض.' : 'No rows to preview.'))
                    : SingleChildScrollView(
                        controller: sc,
                        padding: const EdgeInsets.all(12),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor: WidgetStatePropertyAll(SajjilTheme.cobalt.withValues(alpha: 0.14)),
                            dataRowMinHeight: 36,
                            dataRowMaxHeight: 54,
                            columnSpacing: 16,
                            columns: headers
                                .map((h) => DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12))))
                                .toList(),
                            rows: rows
                                .take(120)
                                .map(
                                  (r) => DataRow(
                                    cells: List.generate(
                                      headers.length,
                                      (c) => DataCell(
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(maxWidth: 180),
                                          child: Text(c < r.length ? r[c] : '', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSavedReportsSheet() async {
    final ar = appLang.value == 'ar';
    var items = await LocalDbSignalV2.getSavedReports(limit: 40);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.72,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_copy_rounded, color: SajjilTheme.cobaltSky),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ar ? 'الملفات المحفوظة محليًا (${items.length})' : 'Saved Local Reports (${items.length})',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              ar
                                  ? 'لسه مفيش ملفات PDF أو Excel اتحفظت.\nأي ملف بتطلبه من Prof أو تصدّره هيتحفظ هنا تلقائيًا.'
                                  : 'No saved files yet.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: items.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final r = items[idx];
                            final id = '${r['id'] ?? ''}';
                            final kind = '${r['kind'] ?? 'excel'}';
                            final isPdf = kind == 'pdf';
                            final title = '${r['title'] ?? 'Report'}';
                            final path = '${r['file_path'] ?? ''}';
                            final rc = (r['row_count'] as int?) ?? 0;
                            final ts = (r['created_at'] as int?) ?? 0;
                            final rawPrev = '${r['preview_json'] ?? ''}';
                            List<String> headers = [];
                            List<List<String>> rows = [];
                            if (rawPrev.isNotEmpty) {
                              try {
                                final m = jsonDecode(rawPrev) as Map<String, dynamic>;
                                headers = (m['headers'] as List?)?.map((e) => '$e').toList() ?? [];
                                rows = (m['rows'] as List?)
                                        ?.map((row) => (row as List).map((c) => '$c').toList())
                                        .toList() ??
                                    [];
                              } catch (_) {}
                            }
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: (isPdf ? SajjilTheme.crimson : SajjilTheme.emerald).withValues(alpha: 0.16),
                                  child: Icon(
                                    isPdf ? Icons.picture_as_pdf_rounded : Icons.table_view_rounded,
                                    color: isPdf ? SajjilTheme.crimson : SajjilTheme.emerald,
                                  ),
                                ),
                                title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                                subtitle: Text('$rc ${ar ? "صف" : "rows"} • ${ts > 0 ? fmtDateTime(ts) : ""}', style: const TextStyle(fontSize: 11.5)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (headers.isNotEmpty)
                                      IconButton(
                                        tooltip: ar ? 'معاينة الجدول' : 'Preview',
                                        icon: const Icon(Icons.visibility_rounded, color: SajjilTheme.cobaltSky, size: 20),
                                        onPressed: () {
                                          Navigator.pop(ctx);
                                          _showTablePreviewModal(title: title, headers: headers, rows: rows, filePath: path, isPdf: isPdf);
                                        },
                                      ),
                                    IconButton(
                                      tooltip: ar ? 'مشاركة / فتح' : 'Share',
                                      icon: const Icon(Icons.share_rounded, color: SajjilTheme.emerald, size: 20),
                                      onPressed: () async {
                                        final ok = await ReportService.shareReportFile(filePath: path, title: title, isPdf: isPdf);
                                        if (!ok && mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(content: Text(ar ? 'الملف غير موجود أو مفيش تطبيق فتح متاح.' : 'File unavailable.')),
                                          );
                                        }
                                      },
                                    ),
                                    IconButton(
                                      tooltip: tr('delete'),
                                      icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson, size: 20),
                                      onPressed: () async {
                                        await LocalDbSignalV2.deleteSavedReport(id);
                                        if (!kIsWeb && path.isNotEmpty) {
                                          try {
                                            final f = File(path);
                                            if (await f.exists()) await f.delete();
                                          } catch (_) {}
                                        }
                                        final reloaded = await LocalDbSignalV2.getSavedReports(limit: 40);
                                        setS(() => items = reloaded);
                                      },
                                    ),
                                  ],
                                ),
                                onTap: headers.isNotEmpty
                                    ? () {
                                        Navigator.pop(ctx);
                                        _showTablePreviewModal(title: title, headers: headers, rows: rows, filePath: path, isPdf: isPdf);
                                      }
                                    : () => ReportService.shareReportFile(filePath: path, title: title, isPdf: isPdf),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmClearChat() async {
    final ar = appLang.value == 'ar';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'مسح سجل المحادثة؟' : 'Clear chat history?'),
        content: Text(ar ? 'هيتم مسح الرسائل المحفوظة على الجهاز وبدء محادثة جديدة مع Prof.' : 'Clear saved messages and start fresh?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SajjilTheme.crimson, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ar ? 'مسح' : 'Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await LocalDb.clearAiMessages();
    await _init();
  }

  Subject? _findSubjectIn(List<Subject> pool, String q) {
    final clean = q.trim().toLowerCase();
    if (clean.isEmpty) return null;
    for (final s in pool) {
      if (s.code.toLowerCase() == clean || s.name.toLowerCase() == clean) return s;
    }
    for (final s in pool) {
      if (s.code.toLowerCase().contains(clean) || s.name.toLowerCase().contains(clean)) return s;
    }
    return null;
  }

  University? _findUniversityIn(List<University> unis, String q) {
    final clean = q.trim().toLowerCase();
    if (clean.isEmpty) return null;
    for (final u in unis) {
      if (u.name.toLowerCase() == clean) return u;
    }
    for (final u in unis) {
      if (u.name.toLowerCase().contains(clean)) return u;
    }
    return null;
  }

  Future<void> _refreshSubjects() async {
    final fresh = await LocalDb.getAllSubjects();
    if (mounted) setState(() => _subjects = fresh);
  }

  /// Resolves matching students for filtered Excel/PDF OR targeted messages (attendance %, grades %, AND section/guest filtering!).
  Future<({List<String> headers, List<List<String>> rows, String subtitle, Map<String, Set<String>> matchingIdsBySubject, String? warning})> _buildFilteredReport({
    required List<Subject> scopeSubs,
    required String filter,
    required double thresholdPct,
    String gradeSheetQuery = '',
    String sectionQuery = '',
  }) async {
    final ar = appLang.value == 'ar';
    final isGradeFilter = filter == 'grade_below_pct' || filter == 'grade_above_pct';
    final sqLower = gradeSheetQuery.trim().toLowerCase();
    final secQ = sectionQuery.trim().toLowerCase();
    final rows = <List<String>>[];
    final matchingIdsBySub = <String, Set<String>>{};
    bool sawAnyGrade = false;

    for (final s in scopeSubs) {
      final allLecs = await LocalDb.getSessions(s.id);
      final sections = await LocalDb.getSections(s.id);
      final secMap = {for (final sec in sections) sec.id: sec};
      final matchingSecIds = secQ.isEmpty
          ? <String>{}
          : sections.where((sec) => sec.name.toLowerCase().contains(secQ)).map((sec) => sec.id).toSet();
      if (secQ.isNotEmpty && matchingSecIds.isEmpty) continue;

      final lecs = secQ.isEmpty ? allLecs : allLecs.where((l) => matchingSecIds.contains(l.sectionId)).toList();
      final allStus = await LocalDb.getStudents(s.id);
      final attByLec = <String, Map<String, AttendanceEntry>>{};
      final presentCounts = <String, int>{};
      final guestInTargetSec = <String>{};
      for (final l in lecs) {
        final att = await LocalDb.getAttendance(l.id);
        final map = <String, AttendanceEntry>{for (final e in att) e.studentId: e};
        attByLec[l.id] = map;
        for (final e in att) {
          presentCounts[e.studentId] = (presentCounts[e.studentId] ?? 0) + 1;
          if (secQ.isNotEmpty) guestInTargetSec.add(e.studentId);
        }
      }
      final stus = secQ.isEmpty
          ? allStus
          : allStus.where((st) => matchingSecIds.contains(st.homeSectionId) || guestInTargetSec.contains(st.studentId)).toList();
      final bonus = await LocalDb.getAdjustmentTotals(s.id);
      Set<String> lastAtt = {};
      if (lecs.isNotEmpty) {
        lastAtt = (attByLec[lecs.first.id] ?? {}).keys.toSet();
      }

      // Load grades on demand from Supabase when grade filter/context is needed
      final gradeByStudent = <String, ({double avgPct, String label})>{};
      if (isGradeFilter && SupabaseService.isSignedIn) {
        final rawEntries = await SupabaseService.fetchSubjectGradeEntries(s.id);
        final filteredEntries = sqLower.isEmpty
            ? rawEntries
            : rawEntries.where((e) => '${e['title'] ?? ''}'.toLowerCase().contains(sqLower)).toList();
        final grouped = <String, List<Map<String, dynamic>>>{};
        for (final g in filteredEntries) {
          sawAnyGrade = true;
          final sid = '${g['student_id'] ?? ''}';
          if (sid.isNotEmpty) grouped.putIfAbsent(sid, () => []).add(g);
        }
        grouped.forEach((sid, list) {
          final pcts = list.map((e) => (e['pct'] as num?)?.toDouble() ?? 0.0).toList();
          final avg = pcts.isEmpty ? 0.0 : pcts.reduce((a, b) => a + b) / pcts.length;
          final first = list.first;
          final score = first['score'];
          final maxS = first['max_score'];
          final lbl = list.length == 1
              ? '$score/$maxS (${avg.toStringAsFixed(0)}%)'
              : '${avg.toStringAsFixed(0)}% (${list.length})';
          gradeByStudent[sid] = (avgPct: avg, label: lbl);
        });
      }

      // Ensure students present in grades are still included even if local roster missed them
      final knownById = {for (final st in stus) st.studentId: st};
      final allIds = <String>[
        ...stus.map((st) => st.studentId),
        ...gradeByStudent.keys.where((sid) => !knownById.containsKey(sid)),
      ];

      for (final sid in allIds) {
        final st = knownById[sid];
        final name = st?.name ?? (ar ? 'طالب ($sid)' : 'Student ($sid)');
        final pre = presentCounts[sid] ?? 0;
        final attPct = lecs.isEmpty ? 0.0 : (pre / lecs.length) * 100.0;
        final b = bonus[sid] ?? 0;
        final inLast = lastAtt.contains(sid);
        final gr = gradeByStudent[sid];

        bool keep = true;
        if (filter == 'below_pct') keep = lecs.isNotEmpty && attPct < thresholdPct;
        if (filter == 'above_pct') keep = lecs.isNotEmpty && attPct >= thresholdPct;
        if (filter == 'absent_last') keep = lecs.isNotEmpty && !inLast;
        if (filter == 'present_last') keep = lecs.isNotEmpty && inLast;
        if (filter == 'bonus_only') keep = b != 0;
        if (filter == 'grade_below_pct') keep = gr != null && gr.avgPct < thresholdPct;
        if (filter == 'grade_above_pct') keep = gr != null && gr.avgPct >= thresholdPct;
        if (!keep) continue;

        matchingIdsBySub.putIfAbsent(s.id, () => <String>{}).add(sid);
        rows.add([
          s.code,
          sid,
          name,
          '$pre/${lecs.length}',
          '${attPct.toStringAsFixed(0)}%',
          if (isGradeFilter) (gr?.label ?? '—'),
          b > 0 ? '+$b' : '$b',
          lecs.isEmpty ? '-' : (inLast ? (ar ? 'حاضر' : 'P') : (ar ? 'غائب' : 'A')),
        ]);
      }
    }

    final headers = ar
        ? [
            'المادة',
            'الرقم الجامعي',
            'الاسم',
            'الحضور',
            'نسبة الحضور',
            if (isGradeFilter) 'التقدير / الدرجة',
            'البونص',
            'آخر محاضرة',
          ]
        : [
            'Course',
            'Student ID',
            'Name',
            'Present',
            'Att %',
            if (isGradeFilter) 'Grade',
            'Bonus',
            'Last',
          ];

    final filterDesc = switch (filter) {
      'below_pct' => 'Attendance below ${thresholdPct.toStringAsFixed(0)}%',
      'above_pct' => 'Attendance ${thresholdPct.toStringAsFixed(0)}% or above',
      'absent_last' => 'Absent in last lecture',
      'present_last' => 'Present in last lecture',
      'bonus_only' => 'Students with bonus/minus',
      'grade_below_pct' => 'Grades below ${thresholdPct.toStringAsFixed(0)}%',
      'grade_above_pct' => 'Grades ${thresholdPct.toStringAsFixed(0)}% or above',
      _ => 'All enrolled students',
    };

    String? warning;
    if (isGradeFilter && !SupabaseService.isSignedIn) {
      warning = ar ? 'سجّل دخول الأول عشان أقدر أقرأ شيتات الدرجات الخاصة من السيرفر.' : 'Sign in first to read grades.';
    } else if (isGradeFilter && !sawAnyGrade) {
      warning = ar
          ? 'ملقيتش درجات مرفوعة على السيرفر للمواد دي — ارفع شيت الدرجات الأول من تبويب الدرجات.'
          : 'No uploaded grade sheets found for these courses.';
    }

    return (
      headers: headers,
      rows: rows,
      subtitle: filterDesc,
      matchingIdsBySubject: matchingIdsBySub,
      warning: warning,
    );
  }

  String _describeStep(Map<String, dynamic> act, bool ar) {
    final t = '${act['type'] ?? ''}';
    switch (t) {
      case 'add_university':
        return ar ? '🏛️ إنشاء جامعة: ${act['name'] ?? ''}' : 'Create university: ${act['name'] ?? ''}';
      case 'rename_university':
        return ar ? '🏛️ تعديل اسم جامعة «${act['university_query'] ?? ''}» إلى «${act['new_name'] ?? ''}»' : 'Rename university';
      case 'add_subject':
        return ar ? '📚 إضافة مادة: ${act['name'] ?? ''} (${act['code'] ?? ''})' : 'Add subject: ${act['name'] ?? ''}';
      case 'rename_subject':
        return ar ? '📚 تعديل مادة «${act['subject_query'] ?? ''}» إلى «${act['new_name'] ?? ''}»' : 'Rename subject';
      case 'move_subject':
        return ar ? '🚚 نقل مادة «${act['subject_query'] ?? ''}» إلى «${act['target_university'] ?? ''}»' : 'Move ${act['subject_query'] ?? ''} -> ${act['target_university'] ?? ''}';
      case 'delete_subject':
        return ar ? '🗑️ حذف مادة «${act['subject_query'] ?? ''}»' : 'Delete subject';
      case 'add_student':
        return ar ? '👤 إضافة ${act['student_name'] ?? ''} (${act['student_id'] ?? ''})' : 'Add student';
      case 'delete_student':
        return ar ? '🗑️ حذف الطالب «${act['student_query'] ?? ''}»' : 'Delete student';
      case 'add_section':
        return ar ? '🗓️ إضافة سكشن «${act['name'] ?? ''}»' : 'Add section';
      case 'bulk_bonus_rule':
        return ar ? '⭐ بونص/خصم (${act['points'] ?? 0}) حسب القاعدة' : 'Bulk bonus rule';
      case 'adjust_student':
        return ar ? '⭐ تعديل درجات لـ «${act['student_query'] ?? ''}»' : 'Adjust student points';
      case 'send_lecture_alert':
        return ar ? '📢 رسالة لطلبة «${act['subject_query'] ?? 'الكل'}»: «${act['message'] ?? ''}»' : 'Alert students';
      case 'send_student_message':
        return ar ? '✉️ رسالة مخصّصة لطلبة «${act['subject_query'] ?? 'الكل'}»' : 'Send targeted message';
      case 'export_subject_excel':
        return ar ? '📊 تصدير Excel لمادة «${act['subject_query'] ?? ''}»' : 'Export subject Excel';
      case 'export_section_excel':
        return ar ? '📊 تصدير Excel لسكشن «${act['section_query'] ?? ''}»' : 'Export section Excel';
      case 'export_custom_excel':
        return ar ? '📊 تصدير Excel: ${act['title'] ?? ''}' : 'Export custom Excel';
      case 'export_custom_pdf':
        return ar ? '📄 تصدير PDF: ${act['title'] ?? ''}' : 'Export custom PDF';
      case 'rename_lecture':
        return ar ? '🏷️ تسمية محاضرة إلى «${act['new_title'] ?? ''}»' : 'Rename lecture';
      case 'export_subject_excel':
        final targetSub = _findSubjectIn(freshSubs, subQuery) ?? (freshSubs.isNotEmpty ? freshSubs.first : null);
        if (targetSub == null) return ar ? '⚠️ لا توجد مادة لتصديرها' : 'No subject found';
        try {
          await ReportService.exportSubjectExcel(targetSub, shareNow: false);
          return ar ? '✓ اتحفظ Excel مادة «${targetSub.name}» في الملفات المحفوظة' : '✓ Saved ${targetSub.name} Excel';
        } catch (e) {
          return ar ? '⚠️ تعذر إنشاء Excel: $e' : 'Excel error: $e';
        }

      case 'export_section_excel':
        final targetSubSec = _findSubjectIn(freshSubs, subQuery) ?? (freshSubs.isNotEmpty ? freshSubs.first : null);
        final secQueryStr = '${act['section_query'] ?? ''}'.trim().toLowerCase();
        if (targetSubSec == null) return ar ? '⚠️ لا توجد مادة مطابقة' : 'No subject';
        final secs = await LocalDb.getSections(targetSubSec.id);
        final matchedSec = secQueryStr.isEmpty
            ? (secs.isNotEmpty ? secs.first : null)
            : secs.where((x) => x.name.toLowerCase().contains(secQueryStr)).firstOrNull;
        if (matchedSec == null) return ar ? '⚠️ ملقيتش السكشن المطلوب في ${targetSubSec.name}' : 'Section not found';
        try {
          await ReportService.exportSectionExcel(subject: targetSubSec, section: matchedSec, shareNow: false);
          return ar ? '✓ اتحفظ Excel «${matchedSec.name}» في الملفات المحفوظة' : '✓ Saved ${matchedSec.name} Excel';
        } catch (e) {
          return ar ? '⚠️ تعذر إنشاء Excel السكشن: $e' : 'Section Excel error: $e';
        }

      case 'export_custom_excel':
      case 'export_custom_pdf':
        final isPdf = type == 'export_custom_pdf';
        final scopeSubs = subQuery.isEmpty ? freshSubs : [if (_findSubjectIn(freshSubs, subQuery) != null) _findSubjectIn(freshSubs, subQuery)!];
        if (scopeSubs.isEmpty) return ar ? '⚠️ لا توجد مواد' : 'No subjects';
        final filter = '${act['filter'] ?? 'all'}';
        final thr = (act['threshold_pct'] is num) ? (act['threshold_pct'] as num).toDouble() : 75.0;
        final sheetQ = '${act['grade_sheet_query'] ?? ''}'.trim();
        final secQ = '${act['section_query'] ?? ''}'.trim();
        final title = '${act['title'] ?? (isPdf ? "تقرير سجّل المخصّص" : "ملف Excel مخصّص")}'.trim();
        final rep = await _buildFilteredReport(scopeSubs: scopeSubs, filter: filter, thresholdPct: thr, gradeSheetQuery: sheetQ, sectionQuery: secQ);
        if (rep.rows.isEmpty) return rep.warning ?? (ar ? '⚠️ مفيش صفوف مطابقة' : 'No matching rows');
        try {
          if (isPdf) {
            await ReportService.exportCustomPdf(title: title, subtitle: rep.subtitle, headers: rep.headers, rows: rep.rows, shareNow: false);
          } else {
            await ReportService.exportCustomFilteredExcel(title: title, headers: rep.headers, rows: rep.rows, shareNow: false);
          }
          return ar ? '✓ اتحفظ ${isPdf ? "PDF" : "Excel"} «$title» (${rep.rows.length} صف) في الملفات المحفوظة' : '✓ Saved $title';
        } catch (e) {
          return ar ? '⚠️ تعذر التصدير: $e' : 'Export error: $e';
        }

      default:
        return '⚡ $t';
    }
  }

  /// Executes ONE step sequentially using fresh DB lookups so later steps see universities/subjects created by earlier steps!
  Future<String> _executeStepDirect(Map<String, dynamic> act, bool ar) async {
    final type = '${act['type'] ?? ''}';
    final subQuery = '${act['subject_query'] ?? ''}'.trim();
    final freshUnis = await LocalDb.getUniversities();
    final freshSubs = await LocalDb.getAllSubjects();

    switch (type) {
      case 'add_university':
        final name = '${act['name'] ?? ''}'.trim();
        if (name.isEmpty) return ar ? '⚠️ اسم الجامعة فارغ' : 'Empty name';
        final existing = _findUniversityIn(freshUnis, name);
        if (existing != null) return ar ? '• جامعة «${existing.name}» موجودة بالفعل' : 'Exists';
        await LocalDb.addUniversity(name);
        return ar ? '✓ تم إنشاء جامعة «$name»' : '✓ Created university $name';

      case 'rename_university':
        final u = _findUniversityIn(freshUnis, '${act['university_query'] ?? ''}');
        final nw = '${act['new_name'] ?? ''}'.trim();
        if (u == null || nw.isEmpty) return ar ? '⚠️ لم أجد الجامعة للتعديل' : 'University not found';
        await LocalDb.renameUniversity(u.id, nw);
        return ar ? '✓ تم تعديل اسم «${u.name}» إلى «$nw»' : '✓ Renamed $nw';

      case 'add_subject':
        final name = '${act['name'] ?? ''}'.trim();
        final code = '${act['code'] ?? ''}'.trim().toUpperCase();
        if (name.isEmpty || code.isEmpty || freshUnis.isEmpty) {
          return ar ? '⚠️ بيانات المادة أو الجامعة ناقصة' : 'Missing subject data';
        }
        final targetU = _findUniversityIn(freshUnis, '${act['university_query'] ?? ''}') ?? freshUnis.first;
        final created = await LocalDb.addSubject(targetU.id, name, code);
        if (SupabaseService.isSignedIn) {
          await SupabaseService.ensureSubjectSynced(subjectId: created.id, name: created.name, code: created.code);
        }
        await _refreshSubjects();
        return ar ? '✓ أضيفت مادة $name ($code) داخل ${targetU.name}' : '✓ Added $name';

      case 'rename_subject':
        final sub = _findSubjectIn(freshSubs, subQuery);
        final nw = '${act['new_name'] ?? ''}'.trim();
        if (sub == null || nw.isEmpty) return ar ? '⚠️ ملقيتش المادة «$subQuery»' : 'Subject not found';
        final nc = '${act['new_code'] ?? ''}'.trim().isEmpty ? sub.code : '${act['new_code']}'.trim().toUpperCase();
        await LocalDb.renameSubject(sub.id, nw, nc);
        if (SupabaseService.isSignedIn) await SupabaseService.renameSubjectRemote(subjectId: sub.id, name: nw, code: nc);
        await _refreshSubjects();
        return ar ? '✓ اتعدلت «${sub.name}» إلى «$nw» ($nc)' : '✓ Renamed $nw';

      case 'move_subject':
        final sub = _findSubjectIn(freshSubs, subQuery);
        final targetU = _findUniversityIn(freshUnis, '${act['target_university'] ?? ''}');
        if (sub == null) return ar ? '⚠️ ملقيتش المادة «$subQuery»' : 'Subject not found: $subQuery';
        if (targetU == null) return ar ? '⚠️ ملقيتش الجامعة الهدف «${act['target_university'] ?? ''}»' : 'University not found';
        await LocalDb.moveSubject(sub.id, targetU.id);
        await _refreshSubjects();
        return ar ? '✓ اتنقلت مادة ${sub.name} (${sub.code}) إلى ${targetU.name}' : '✓ Moved ${sub.name} -> ${targetU.name}';

      case 'delete_subject':
        final sub = _findSubjectIn(freshSubs, subQuery);
        if (sub == null) return ar ? '⚠️ ملقيتش المادة «$subQuery»' : 'Not found';
        await LocalDb.deleteSubject(sub.id);
        if (SupabaseService.isSignedIn) await SupabaseService.deleteSubjectRemote(sub.id);
        await _refreshSubjects();
        return ar ? '✓ تم حذف مادة ${sub.name}' : '✓ Deleted ${sub.name}';

      case 'add_student':
        final sub = _findSubjectIn(freshSubs, subQuery);
        final sid = normalizeDigits('${act['student_id'] ?? ''}').replaceAll(RegExp(r'\D'), '');
        final sname = '${act['student_name'] ?? ''}'.trim();
        if (sub == null || sid.length < 4 || sname.isEmpty) return ar ? '⚠️ بيانات الطالب غير مكتملة' : 'Invalid student';
        await LocalDb.upsertStudent(sub.id, sid, sname);
        if (SupabaseService.isSignedIn) {
          await SupabaseService.ensureSubjectSynced(subjectId: sub.id, name: sub.name, code: sub.code);
          await SupabaseService.pushEnrollment(subjectId: sub.id, studentId: sid, name: sname);
        }
        return ar ? '✓ أُضيف $sname ($sid) في ${sub.name}' : '✓ Added $sname';

      case 'send_lecture_alert':
        final targets = subQuery.isEmpty ? freshSubs : [if (_findSubjectIn(freshSubs, subQuery) != null) _findSubjectIn(freshSubs, subQuery)!];
        final msg = '${act['message'] ?? ''}'.trim();
        final kind = '${act['kind'] ?? 'info'}';
        final safeKind = (kind == 'cancelled' || kind == 'delayed') ? kind : 'info';
        if (targets.isEmpty || msg.isEmpty) return ar ? '⚠️ لا توجد مادة أو نص رسالة' : 'Missing subject or message';
        int okCnt = 0;
        for (final s in targets) {
          if (await SupabaseService.announceLectureAlert(subjectId: s.id, subjectName: s.name, subjectCode: s.code, kind: safeKind, message: msg)) {
            okCnt++;
          }
        }
        return ar ? '✓ أُرسلت الرسالة إلى $okCnt مادة' : '✓ Sent to $okCnt subjects';

      case 'send_student_message':
        final targets = subQuery.isEmpty ? freshSubs : [if (_findSubjectIn(freshSubs, subQuery) != null) _findSubjectIn(freshSubs, subQuery)!];
        final msg = '${act['message'] ?? ''}'.trim();
        final stuQ = '${act['student_query'] ?? ''}'.trim().toLowerCase();
        final filter = '${act['filter'] ?? 'all'}';
        final thr = (act['threshold_pct'] is num) ? (act['threshold_pct'] as num).toDouble() : 75.0;
        if (targets.isEmpty || msg.isEmpty) return ar ? '⚠️ حدد المادة ونص الرسالة' : 'Missing target/message';
        int totalTargets = 0;
        int sentSubs = 0;
        if (stuQ.isNotEmpty) {
          for (final s in targets) {
            final ids = (await LocalDb.getStudents(s.id))
                .where((st) => st.studentId == stuQ || st.name.toLowerCase().contains(stuQ))
                .map((st) => st.studentId)
                .toList();
            if (ids.isEmpty) continue;
            if (await SupabaseService.announceLectureAlert(subjectId: s.id, subjectName: s.name, subjectCode: s.code, kind: 'info', message: msg, targetStudentIds: ids)) {
              sentSubs++;
              totalTargets += ids.length;
            }
          }
        } else if (filter != 'all') {
          final rep = await _buildFilteredReport(scopeSubs: targets, filter: filter, thresholdPct: thr);
          for (final s in targets) {
            final ids = (rep.matchingIdsBySubject[s.id] ?? {}).toList();
            if (ids.isEmpty) continue;
            if (await SupabaseService.announceLectureAlert(subjectId: s.id, subjectName: s.name, subjectCode: s.code, kind: 'info', message: msg, targetStudentIds: ids)) {
              sentSubs++;
              totalTargets += ids.length;
            }
          }
        } else {
          for (final s in targets) {
            if (await SupabaseService.announceLectureAlert(subjectId: s.id, subjectName: s.name, subjectCode: s.code, kind: 'info', message: msg)) {
              sentSubs++;
            }
          }
        }
        if (sentSubs == 0) return ar ? '⚠️ مفيش طلبة مطابقين أو لم يتم تسجيل الدخول' : 'No matching students';
        return totalTargets > 0
            ? (ar ? '✓ وصلت الرسالة لـ $totalTargets طالب في $sentSubs مادة' : '✓ Sent to $totalTargets student(s)')
            : (ar ? '✓ وصلت الرسالة لكل طلاب $sentSubs مادة' : '✓ Sent to $sentSubs subject(s)');

      case 'rename_lecture':
        final newTitle = '${act['new_title'] ?? ''}'.trim();
        final lecQ = '${act['lecture_query'] ?? ''}'.trim();
        if (newTitle.isEmpty) return ar ? '⚠️ حدد الاسم الجديد للمحاضرة' : 'Missing new lecture title';
        final subFilter = _findSubjectIn(freshSubs, subQuery);
        final candidates = subFilter != null ? await LocalDb.getSessions(subFilter.id) : null;
        String? targetSessionId;
        String targetCode = '';
        if (candidates != null && candidates.isNotEmpty) {
          final match = lecQ.isEmpty
              ? candidates.first
              : candidates.where((s) => s.code == lecQ || s.title.contains(lecQ)).firstOrNull ?? candidates.first;
          targetSessionId = match.id;
          targetCode = match.code;
        } else {
          final recentAll = await LocalDb.getRecentSessions(limit: 15);
          if (recentAll.isNotEmpty) {
            final matchRow = lecQ.isEmpty
                ? recentAll.first
                : recentAll.where((r) => '${r['code']}' == lecQ || '${r['title'] ?? ''}'.contains(lecQ)).firstOrNull ?? recentAll.first;
            targetSessionId = '${matchRow['id']}';
            targetCode = '${matchRow['code'] ?? ''}';
          }
        }
        if (targetSessionId == null || targetSessionId.isEmpty) {
          return ar ? '⚠️ مفيش محاضرات لتسميتها لسه' : 'No lecture found';
        }
        await LocalDb.updateSessionTitle(targetSessionId, newTitle);
        return ar ? '✓ اتسمّت المحاضرة ($targetCode) باسم «$newTitle»' : '✓ Renamed lecture $targetCode -> $newTitle';

      case 'export_subject_excel':
        final targetSub = _findSubjectIn(freshSubs, subQuery) ?? (freshSubs.isNotEmpty ? freshSubs.first : null);
        if (targetSub == null) return ar ? '⚠️ لا توجد مادة لتصديرها' : 'No subject found';
        try {
          await ReportService.exportSubjectExcel(targetSub, shareNow: false);
          return ar ? '✓ اتحفظ Excel مادة «${targetSub.name}» في الملفات المحفوظة' : '✓ Saved ${targetSub.name} Excel';
        } catch (e) {
          return ar ? '⚠️ تعذر إنشاء Excel: $e' : 'Excel error: $e';
        }

      case 'export_section_excel':
        final targetSubSec = _findSubjectIn(freshSubs, subQuery) ?? (freshSubs.isNotEmpty ? freshSubs.first : null);
        final secQueryStr = '${act['section_query'] ?? ''}'.trim().toLowerCase();
        if (targetSubSec == null) return ar ? '⚠️ لا توجد مادة مطابقة' : 'No subject';
        final secs = await LocalDb.getSections(targetSubSec.id);
        final matchedSec = secQueryStr.isEmpty
            ? (secs.isNotEmpty ? secs.first : null)
            : secs.where((x) => x.name.toLowerCase().contains(secQueryStr)).firstOrNull;
        if (matchedSec == null) return ar ? '⚠️ ملقيتش السكشن المطلوب في ${targetSubSec.name}' : 'Section not found';
        try {
          await ReportService.exportSectionExcel(subject: targetSubSec, section: matchedSec, shareNow: false);
          return ar ? '✓ اتحفظ Excel «${matchedSec.name}» في الملفات المحفوظة' : '✓ Saved ${matchedSec.name} Excel';
        } catch (e) {
          return ar ? '⚠️ تعذر إنشاء Excel السكشن: $e' : 'Section Excel error: $e';
        }

      case 'export_custom_excel':
      case 'export_custom_pdf':
        final isPdf = type == 'export_custom_pdf';
        final scopeSubs = subQuery.isEmpty ? freshSubs : [if (_findSubjectIn(freshSubs, subQuery) != null) _findSubjectIn(freshSubs, subQuery)!];
        if (scopeSubs.isEmpty) return ar ? '⚠️ لا توجد مواد' : 'No subjects';
        final filter = '${act['filter'] ?? 'all'}';
        final thr = (act['threshold_pct'] is num) ? (act['threshold_pct'] as num).toDouble() : 75.0;
        final sheetQ = '${act['grade_sheet_query'] ?? ''}'.trim();
        final secQ = '${act['section_query'] ?? ''}'.trim();
        final title = '${act['title'] ?? (isPdf ? "تقرير سجّل المخصّص" : "ملف Excel مخصّص")}'.trim();
        final rep = await _buildFilteredReport(scopeSubs: scopeSubs, filter: filter, thresholdPct: thr, gradeSheetQuery: sheetQ, sectionQuery: secQ);
        if (rep.rows.isEmpty) return rep.warning ?? (ar ? '⚠️ مفيش صفوف مطابقة' : 'No matching rows');
        try {
          if (isPdf) {
            await ReportService.exportCustomPdf(title: title, subtitle: rep.subtitle, headers: rep.headers, rows: rep.rows, shareNow: false);
          } else {
            await ReportService.exportCustomFilteredExcel(title: title, headers: rep.headers, rows: rep.rows, shareNow: false);
          }
          return ar ? '✓ اتحفظ ${isPdf ? "PDF" : "Excel"} «$title» (${rep.rows.length} صف) في الملفات المحفوظة' : '✓ Saved $title';
        } catch (e) {
          return ar ? '⚠️ تعذر التصدير: $e' : 'Export error: $e';
        }

      default:
        return ar ? '• تم تخطي خطوة ($type) في الدفعة' : 'Skipped $type';
    }
  }

  /// Prepares ONE grouped Confirm Card when Prof plans multiple steps at once!
  Future<void> _prepareBatchActions(String reply, List<Map<String, dynamic>> batch, int? creditsUsed, String sourcePrompt) async {
    final ar = appLang.value == 'ar';
    final lines = <String>[];
    var dangerous = false;
    for (var i = 0; i < batch.length; i++) {
      final t = '${batch[i]['type'] ?? ''}';
      if (t == 'delete_subject' || t == 'delete_student') dangerous = true;
      lines.add('${i + 1}. ${_describeStep(batch[i], ar)}');
    }
    await _addBot(
      ar
          ? '$reply\n\n🧩 خطة تنفيذ (${batch.length} خطوات بالترتيب):\n${lines.join("\n")}'
          : '$reply\n\nPlan (${batch.length} steps):\n${lines.join("\n")}',
      isDanger: dangerous,
      creditsUsed: creditsUsed,
      sourcePrompt: sourcePrompt,
      actionLabel: ar ? 'تنفيذ ${batch.length} خطوات الآن ✓' : 'Run ${batch.length} Steps ✓',
      onAction: () async {
        final logs = <String>[];
        for (final step in batch) {
          logs.add(await _executeStepDirect(step, ar));
        }
        await _addBot(
          ar ? 'نتائج التنفيذ:\n${logs.join("\n")}' : logs.join('\n'),
        );
      },
    );
  }

  /// Prepares a SAFE Confirm Card for every `AI Pro` structured action (ZERO silent mutations!).
  Future<void> _prepareAgentAction(String reply, Map<String, dynamic> action, int? creditsUsed, String sourcePrompt) async {
    final ar = appLang.value == 'ar';
    final type = '${action['type'] ?? ''}';
    final subQuery = '${action['subject_query'] ?? ''}'.trim();

    if (type == 'add_university') {
      final name = '${action['name'] ?? ''}'.trim();
      if (name.isEmpty) {
        await _addBot(ar ? 'قولي اسم الجامعة اللي تحب أضيفها.' : 'Provide university name.', creditsUsed: creditsUsed, sourcePrompt: sourcePrompt, canTrainFeedback: true);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n🏛️ إنشاء جامعة جديدة:\n• $name' : 'Add university $name?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد إضافة الجامعة' : 'Add University',
        onAction: () async {
          await _executeStepDirect(action, ar);
          await _addBot(ar ? 'تمت إضافة جامعة «$name» ✓' : 'Added $name ✓');
        },
      );
      return;
    }

    if (type == 'rename_university' || type == 'move_subject' || type == 'rename_subject' || type == 'rename_lecture') {
      await _addBot(
        '$reply\n\n${_describeStep(action, ar)}',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد التنفيذ ✓' : 'Confirm ✓',
        onAction: () async {
          final res = await _executeStepDirect(action, ar);
          await _addBot(res);
        },
      );
      return;
    }

    if (type == 'add_subject') {
      final name = '${action['name'] ?? ''}'.trim();
      final code = '${action['code'] ?? ''}'.trim().toUpperCase();
      if (name.isEmpty || code.isEmpty) {
        await _addBot(ar ? 'قولي اسم المادة والكود (مثال: «ضيف مادة AI كود CS401»).' : 'Provide name and code.', creditsUsed: creditsUsed);
        return;
      }
      final unis = await LocalDb.getUniversities();
      if (unis.isEmpty) {
        await _addBot(ar ? 'أضف جامعة الأول أو قولي أعملهالك دلوقتي.' : 'Add a university first.', creditsUsed: creditsUsed);
        return;
      }
      final uni = _findUniversityIn(unis, '${action['university_query'] ?? ''}') ?? unis.first;
      await _addBot(
        ar ? '$reply\n\n➕ إضافة مادة:\n• الاسم: $name ($code)\n• الجامعة: ${uni.name}' : 'Add $name ($code)?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد إضافة المادة' : 'Add Subject',
        onAction: () async {
          final created = await LocalDb.addSubject(uni.id, name, code);
          if (SupabaseService.isSignedIn) {
            await SupabaseService.ensureSubjectSynced(subjectId: created.id, name: created.name, code: created.code);
          }
          await _refreshSubjects();
          await _addBot(ar ? 'تمت إضافة مادة $name ($code) داخل ${uni.name} ✓' : 'Added $name ✓');
        },
      );
      return;
    }

    if (type == 'delete_subject') {
      final sub = _findSubjectIn(_subjects, subQuery);
      if (sub == null) {
        await _addBot(ar ? 'ملقيتش مادة مطابقة لـ «$subQuery». المواد المتاحة: ${_subjects.map((s) => "${s.name} (${s.code})").join("، ")}' : 'Subject not found.', creditsUsed: creditsUsed);
        return;
      }
      final stu = await LocalDb.getStudents(sub.id);
      await _addBot(
        ar ? '$reply\n\n⚠️ تأكيد حذف المادة:\n• ${sub.name} (${sub.code}) — ${stu.length} طالب' : 'Delete ${sub.name}?',
        isDanger: true,
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد حذف ${sub.code}' : 'Confirm Delete',
        onAction: () async {
          await LocalDb.deleteSubject(sub.id);
          if (SupabaseService.isSignedIn) await SupabaseService.deleteSubjectRemote(sub.id);
          await _refreshSubjects();
          await _addBot(ar ? 'تم حذف مادة ${sub.name} (${sub.code}) من جهازك والسيرفر ✓' : 'Deleted ✓');
        },
      );
      return;
    }

    if (type == 'add_student') {
      final sub = _findSubjectIn(_subjects, subQuery);
      final sid = normalizeDigits('${action['student_id'] ?? ''}').replaceAll(RegExp(r'\D'), '');
      final sname = '${action['student_name'] ?? ''}'.trim();
      if (sub == null || sid.length < 4 || sname.isEmpty) {
        await _addBot(ar ? 'حدد المادة، اسم الطالب، والرقم الجامعي بشكل صحيح.' : 'Provide subject, name & ID.', creditsUsed: creditsUsed);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n👤 إضافة طالب:\n• $sname ($sid)\n• المادة: ${sub.name} (${sub.code})' : 'Add $sname ($sid)?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد إضافة الطالب' : 'Add Student',
        onAction: () async {
          await LocalDb.upsertStudent(sub.id, sid, sname);
          if (SupabaseService.isSignedIn) {
            await SupabaseService.ensureSubjectSynced(subjectId: sub.id, name: sub.name, code: sub.code);
            await SupabaseService.pushEnrollment(subjectId: sub.id, studentId: sid, name: sname);
          }
          await _addBot(ar ? 'تمت إضافة $sname ($sid) في ${sub.name} ✓' : 'Added ✓');
        },
      );
      return;
    }

    if (type == 'delete_student') {
      final sq = '${action['student_query'] ?? ''}'.trim().toLowerCase();
      final scopeSubs = subQuery.isEmpty ? _subjects : [if (_findSubjectIn(_subjects, subQuery) != null) _findSubjectIn(_subjects, subQuery)!];
      final matches = <(Subject, StudentRecord)>[];
      for (final s in scopeSubs) {
        for (final st in await LocalDb.getStudents(s.id)) {
          if (st.studentId == sq || st.name.toLowerCase().contains(sq)) matches.add((s, st));
        }
      }
      if (matches.isEmpty) {
        await _addBot(ar ? 'ملقيتش طالب مطابق لـ «$sq».' : 'No matching student.', creditsUsed: creditsUsed);
        return;
      }
      if (matches.length > 1) {
        final list = matches.take(10).map((m) => '• ${m.$2.name} (${m.$2.studentId}) — ${m.$1.code}').join('\n');
        await _addBot(ar ? 'لقيت أكتر من طالب بنفس الاسم! اكتبلي الرقم الجامعي بالظبط:\n\n$list' : list, creditsUsed: creditsUsed);
        return;
      }
      final hit = matches.first;
      await _addBot(
        ar ? '$reply\n\n⚠️ تأكيد حذف الطالب:\n• ${hit.$2.name} (${hit.$2.studentId})\n• المادة: ${hit.$1.name}' : 'Delete ${hit.$2.name}?',
        isDanger: true,
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد حذف الطالب' : 'Confirm Delete',
        onAction: () async {
          await LocalDb.deleteStudent(hit.$1.id, hit.$2.studentId);
          await _addBot(ar ? 'تم حذف ${hit.$2.name} من ${hit.$1.name} ✓' : 'Removed ✓');
        },
      );
      return;
    }

    if (type == 'add_section') {
      final sub = _findSubjectIn(_subjects, subQuery);
      if (sub == null) {
        await _addBot(ar ? 'حدد المادة لإضافة السكشن ليها.' : 'Specify subject.', creditsUsed: creditsUsed);
        return;
      }
      final secName = '${action['name'] ?? 'سكشن جديد'}'.trim();
      final kind = '${action['kind'] ?? 'section'}' == 'lab' ? 'lab' : 'section';
      final day = (action['day_of_week'] is num) ? (action['day_of_week'] as num).toInt().clamp(0, 6) : 3;
      final st = '${action['start_time'] ?? '09:00'}'.trim();
      final en = '${action['end_time'] ?? '11:00'}'.trim();
      final room = '${action['room'] ?? ''}'.trim();
      final gpRaw = '${action['guest_policy'] ?? 'allow_flag'}';
      final gp = (gpRaw == 'pending' || gpRaw == 'deny') ? gpRaw : 'allow_flag';
      const arDays = ['السبت', 'الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة'];
      await _addBot(
        ar ? '$reply\n\n🗓️ إضافة ${kind == "lab" ? "معمل" : "سكشن"}:\n• ${sub.name}: $secName (${arDays[day]} $st–$en)' : 'Add $secName?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد إضافة السكشن' : 'Add Section',
        onAction: () async {
          await LocalDb.addSection(subjectId: sub.id, name: secName, kind: kind, dayOfWeek: day, startTime: st, endTime: en, room: room, guestPolicy: gp);
          await _addBot(ar ? 'تمت إضافة $secName لمادة ${sub.name} ✓' : 'Added ✓');
        },
      );
      return;
    }

    if (type == 'start_lecture') {
      final sub = _findSubjectIn(_subjects, subQuery) ?? (_subjects.isNotEmpty ? _subjects.first : null);
      if (sub == null) {
        await _addBot(ar ? 'مفيش مواد لسه — قولي أضيف مادة الأول.' : 'No subjects yet.', creditsUsed: creditsUsed);
        return;
      }
      final mode = '${action['mode'] ?? 'br'}' == 'at' ? 'at' : 'br';
      final lecTitle = '${action['title'] ?? ''}'.trim();
      await _addBot(
        ar
            ? '$reply\n\n📡 فتح محاضرة جديدة${lecTitle.isNotEmpty ? " («$lecTitle»)" : ""} (${mode.toUpperCase()}) لمادة ${sub.name}.'
            : 'Launch ${sub.name} lecture.',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'ابدأ المحاضرة الآن' : 'Launch Lecture',
        onAction: () async {
          final code = mode == 'br' ? SignalV2.generateBrCode(maxHops: 2) : SignalV2.generateAtCode();
          final s = await LocalDb.createSession(
            subjectId: sub.id,
            code: code,
            title: lecTitle,
            secret: SajjilSecurity.generateSessionSecret(),
            mode: mode,
            maxHops: mode == 'br' ? 2 : 0,
            windowHours: 12,
          );
          if (mounted) {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiveLecturePage(subject: sub, session: s)));
          }
        },
      );
      return;
    }

    if (type == 'bulk_bonus_rule') {
      final op = '${action['operator'] ?? 'gte'}' == 'lte' ? 'lte' : 'gte';
      final rawPct = action['threshold_pct'] ?? action['min_attendance_pct'];
      final threshold = (rawPct is num) ? rawPct.toDouble() : 80.0;
      final pctStr = threshold.toStringAsFixed(0);
      final pts = (action['points'] is num) ? (action['points'] as num).toInt() : 1;
      final rulePhrase = op == 'lte' ? '$pctStr% فأقل' : '$pctStr% فأكثر';
      final reason = '${action['reason'] ?? ''}'.trim().isNotEmpty ? '${action['reason']}'.trim() : 'قاعدة ذكية (حضور $rulePhrase)';
      if (pts == 0) {
        await _addBot(reply, creditsUsed: creditsUsed);
        return;
      }
      final scopeSubs = subQuery.isEmpty ? _subjects : [if (_findSubjectIn(_subjects, subQuery) != null) _findSubjectIn(_subjects, subQuery)!];
      final hits = <(Subject, StudentRecord, double)>[];
      for (final s in scopeSubs) {
        final lecs = await LocalDb.getSessions(s.id);
        if (lecs.isEmpty) continue;
        final stus = await LocalDb.getStudents(s.id);
        final present = await LocalDb.getPresentCounts(s.id);
        for (final st in stus) {
          final pct = ((present[st.studentId] ?? 0) / lecs.length) * 100;
          if (op == 'lte' ? pct <= threshold : pct >= threshold) hits.add((s, st, pct));
        }
      }
      if (hits.isEmpty) {
        await _addBot(ar ? 'نفّذت البحث عبر ${scopeSubs.length} مادة — مفيش طلاب حضورهم $rulePhrase حاليًا.' : 'No matching students.', creditsUsed: creditsUsed);
        return;
      }
      final tag = pts > 0 ? '+$pts' : '$pts';
      final preview = hits.take(30).map((h) => '• ${h.$2.name} (${h.$1.code} — ${h.$3.toStringAsFixed(0)}%)').join('\n');
      final more = hits.length > 30 ? '\n...و ${hits.length - 30} طالب آخرين.' : '';
      await _addBot(
        ar
            ? '$reply\n\n🎯 معاينة القاعدة:\n• الشرط: حضور $rulePhrase\n• الإجراء: $tag نقطة ($reason)\n• المطابقين: ${hits.length} طالب عبر ${hits.map((h) => h.$1.id).toSet().length} مادة\n\n$preview$more'
            : 'Rule preview: $tag pts to ${hits.length} student(s).\n\n$preview$more',
        isDanger: pts < 0,
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تنفيذ $tag على ${hits.length} طالب' : 'Apply to ${hits.length}',
        onAction: () async {
          final now = DateTime.now().millisecondsSinceEpoch;
          final bySub = <String, List<Map<String, dynamic>>>{};
          final subById = <String, Subject>{};
          final batch = LocalDb.db.batch();
          for (final h in hits) {
            final newId = LocalDb.newId();
            batch.insert('adjustments', {
              'id': newId,
              'subject_id': h.$1.id,
              'student_id': h.$2.studentId,
              'points': pts,
              'reason': reason,
              'created_at': now,
              'updated_at': now,
              'deleted': 0,
            });
            subById[h.$1.id] = h.$1;
            bySub.putIfAbsent(h.$1.id, () => []).add({
              'id': newId,
              'student_id': h.$2.studentId,
              'points': pts,
              'reason': reason,
            });
          }
          await batch.commit(noResult: true);
          int synced = 0;
          if (SupabaseService.isSignedIn) {
            for (final entry in bySub.entries) {
              final s = subById[entry.key]!;
              synced += await SupabaseService.pushAdjustmentsBulk(
                subjectId: s.id,
                subjectName: s.name,
                subjectCode: s.code,
                items: entry.value,
              );
            }
          }
          await _addBot(ar ? 'تم تنفيذ $tag نقطة على ${hits.length} طالب ✓${SupabaseService.isSignedIn ? " (اترفعت للسيرفر: $synced)" : ""}' : 'Applied ✓');
        },
      );
      return;
    }

    if (type == 'adjust_student') {
      final sq = '${action['student_query'] ?? ''}'.trim().toLowerCase();
      final pts = (action['points'] is num) ? (action['points'] as num).toInt() : 1;
      final reason = '${action['reason'] ?? 'تعديل عبر Prof'}'.trim();
      final scopeSubs = subQuery.isEmpty ? _subjects : [if (_findSubjectIn(_subjects, subQuery) != null) _findSubjectIn(_subjects, subQuery)!];
      final matches = <(Subject, StudentRecord)>[];
      for (final s in scopeSubs) {
        for (final st in await LocalDb.getStudents(s.id)) {
          if (st.studentId == sq || st.name.toLowerCase().contains(sq)) matches.add((s, st));
        }
      }
      if (matches.isEmpty) {
        await _addBot(ar ? 'ملقيتش طالب مطابق لـ «$sq».' : 'No match.', creditsUsed: creditsUsed);
        return;
      }
      if (matches.length > 1) {
        final list = matches.take(8).map((m) => '• ${m.$2.name} (${m.$2.studentId}) — ${m.$1.code}').join('\n');
        await _addBot(ar ? 'فيه أكتر من طالب بنفس الاسم — اكتبلي الرقم الجامعي:\n\n$list' : list, creditsUsed: creditsUsed);
        return;
      }
      final hit = matches.first;
      final tag = pts > 0 ? '+$pts' : '$pts';
      await _addBot(
        ar ? '$reply\n\n⭐ $tag نقطة لـ ${hit.$2.name} (${hit.$2.studentId}) — ${hit.$1.name}\nالسبب: $reason' : 'Apply $tag?',
        isDanger: pts < 0,
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تطبيق $tag' : 'Apply $tag',
        onAction: () async {
          final id = LocalDb.newId();
          await LocalDb.db.insert('adjustments', {
            'id': id,
            'subject_id': hit.$1.id,
            'student_id': hit.$2.studentId,
            'points': pts,
            'reason': reason,
            'created_at': DateTime.now().millisecondsSinceEpoch,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
            'deleted': 0,
          });
          if (SupabaseService.isSignedIn) {
            await SupabaseService.pushAdjustment(
              id: id,
              subjectId: hit.$1.id,
              subjectName: hit.$1.name,
              subjectCode: hit.$1.code,
              studentId: hit.$2.studentId,
              points: pts,
              reason: reason,
            );
          }
          await _addBot(ar ? 'تم تطبيق $tag نقطة لـ ${hit.$2.name} ✓' : 'Applied ✓');
        },
      );
      return;
    }

    if (type == 'send_lecture_alert') {
      final targets = subQuery.isEmpty ? _subjects : [if (_findSubjectIn(_subjects, subQuery) != null) _findSubjectIn(_subjects, subQuery)!];
      final msg = '${action['message'] ?? ''}'.trim();
      if (targets.isEmpty || msg.isEmpty) {
        await _addBot(ar ? 'حدد المادة ونص الرسالة لإرسالها للطلبة.' : 'Missing subjects or message.', creditsUsed: creditsUsed);
        return;
      }
      final scopeTxt = targets.length == 1 ? '${targets.first.name} (${targets.first.code})' : (ar ? 'كل المواد (${targets.length})' : 'All ${targets.length} subjects');
      await _addBot(
        ar ? '$reply\n\n📢 تأكيد الإرسال:\n• المستهدف: $scopeTxt\n• النص: «$msg»' : 'Send alert to $scopeTxt?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'إرسال للطلبة الآن' : 'Send Now',
        onAction: () async {
          final res = await _executeStepDirect(action, ar);
          await _addBot(res);
        },
      );
      return;
    }

    if (type == 'send_student_message') {
      final msg = '${action['message'] ?? ''}'.trim();
      if (_subjects.isEmpty || msg.isEmpty) {
        await _addBot(ar ? 'حدد المادة ونص الرسالة المخصّصة.' : 'Missing message.', creditsUsed: creditsUsed);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n✉️ إرسال رسالة مخصّصة:\n• «$msg»' : 'Send message: "$msg"?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد الإرسال الآن' : 'Send Message',
        onAction: () async {
          final res = await _executeStepDirect(action, ar);
          await _addBot(res);
        },
      );
      return;
    }

    if (type == 'schedule_reminder') {
      final title = '${action['title'] ?? 'تذكير من Prof'}'.trim();
      final body = '${action['body'] ?? ''}'.trim();
      final delay = (action['delay_minutes'] is num) ? (action['delay_minutes'] as num).toInt().clamp(1, 43200) : 60;
      final whenTxt = delay >= 1440 ? '${(delay / 1440).toStringAsFixed(1)} يوم' : (delay >= 60 ? '${(delay / 60).toStringAsFixed(1)} ساعة' : '$delay دقيقة');
      await _addBot(
        ar ? '$reply\n\n🔔 تذكير على موبايلك:\n• $title\n• $body\n• بعد: $whenTxt' : 'Reminder in ${delay}m',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تفعيل الإشعار' : 'Schedule',
        onAction: () async {
          final ok = await OfflineSyncService.scheduleCustomReminder(title: title, body: body, delayMinutes: delay);
          await _addBot(ok ? (ar ? 'تم جدولة التذكير — هيوصلك بعد $whenTxt ✓' : 'Scheduled ✓') : (ar ? 'اسمح بإذن الإشعارات أولًا.' : 'Enable notifications.'));
        },
      );
      return;
    }

    if (type == 'export_subject_excel') {
      final freshSubs = await LocalDb.getAllSubjects();
      final sub = _findSubjectIn(freshSubs, subQuery) ?? (freshSubs.isNotEmpty ? freshSubs.first : null);
      if (sub == null) {
        await _addBot(ar ? 'لا توجد مادة مطابقة للتصدير.' : 'Subject not found.', creditsUsed: creditsUsed);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n📊 جاهز لتصدير تقرير Excel كامل لمادة ${sub.name} (${sub.code}).' : 'Export ${sub.name} Excel.',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'إنشاء Excel الآن' : 'Generate Excel',
        onAction: () async {
          try {
            final path = await ReportService.exportSubjectExcel(sub, shareNow: false);
            final saved = await LocalDbSignalV2.getSavedReports(limit: 1);
            List<String>? h;
            List<List<String>>? r;
            if (saved.isNotEmpty && '${saved.first['preview_json'] ?? ''}'.isNotEmpty) {
              final m = jsonDecode('${saved.first['preview_json']}') as Map<String, dynamic>;
              h = (m['headers'] as List?)?.map((e) => '$e').toList();
              r = (m['rows'] as List?)?.map((row) => (row as List).map((c) => '$c').toList()).toList();
            }
            await _addBot(
              ar ? 'تم إنشاء ملف Excel لمادة ${sub.name} وحفظه في جهازك ✓' : 'Excel saved locally ✓',
              previewTitle: '${sub.name} (${sub.code})',
              previewHeaders: h,
              previewRows: r,
              filePath: path,
              fileIsPdf: false,
            );
          } catch (e) {
            await _addBot(ar ? 'حصلت مشكلة أثناء إنشاء ملف Excel: $e' : 'Excel failed: $e');
          }
        },
      );
      return;
    }

    if (type == 'export_section_excel') {
      final freshSubs = await LocalDb.getAllSubjects();
      final sub = _findSubjectIn(freshSubs, subQuery) ?? (freshSubs.isNotEmpty ? freshSubs.first : null);
      if (sub == null) {
        await _addBot(ar ? 'ملقيتش المادة المطلوبة لتصدير السكشن.' : 'Subject not found.', creditsUsed: creditsUsed);
        return;
      }
      final secs = await LocalDb.getSections(sub.id);
      final secQ = '${action['section_query'] ?? ''}'.trim().toLowerCase();
      final sec = secQ.isEmpty
          ? (secs.isNotEmpty ? secs.first : null)
          : secs.where((s) => s.name.toLowerCase().contains(secQ)).firstOrNull;
      if (sec == null) {
        await _addBot(ar ? 'ملقيتش السكشن المطلوب جوه مادة ${sub.name}.' : 'Section not found.', creditsUsed: creditsUsed);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n📊 جاهز لتصدير Excel شامل لسكشن «${sec.name}» في مادة ${sub.name}.' : 'Export ${sec.name} Excel?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'إنشاء Excel السكشن' : 'Generate Section Excel',
        onAction: () async {
          try {
            final path = await ReportService.exportSectionExcel(subject: sub, section: sec, shareNow: false);
            final saved = await LocalDbSignalV2.getSavedReports(limit: 1);
            List<String>? h;
            List<List<String>>? r;
            if (saved.isNotEmpty && '${saved.first['preview_json'] ?? ''}'.isNotEmpty) {
              final m = jsonDecode('${saved.first['preview_json']}') as Map<String, dynamic>;
              h = (m['headers'] as List?)?.map((e) => '$e').toList();
              r = (m['rows'] as List?)?.map((row) => (row as List).map((c) => '$c').toList()).toList();
            }
            await _addBot(
              ar ? 'تم إنشاء Excel لـ «${sec.name}» وحفظه محليًا ✓' : 'Section Excel saved ✓',
              previewTitle: '${sub.name} - ${sec.name}',
              previewHeaders: h,
              previewRows: r,
              filePath: path,
              fileIsPdf: false,
            );
          } catch (e) {
            await _addBot(ar ? 'تعذر إنشاء Excel السكشن: $e' : 'Failed: $e');
          }
        },
      );
      return;
    }

    if (type == 'export_custom_excel' || type == 'export_custom_pdf') {
      final isPdf = type == 'export_custom_pdf';
      final freshSubs = await LocalDb.getAllSubjects();
      final scopeSubs = subQuery.isEmpty ? freshSubs : [if (_findSubjectIn(freshSubs, subQuery) != null) _findSubjectIn(freshSubs, subQuery)!];
      if (scopeSubs.isEmpty) {
        await _addBot(ar ? 'لا توجد مواد للتصدير.' : 'No subjects.', creditsUsed: creditsUsed);
        return;
      }
      final filter = '${action['filter'] ?? 'all'}';
      final thr = (action['threshold_pct'] is num) ? (action['threshold_pct'] as num).toDouble() : 75.0;
      final sheetQ = '${action['grade_sheet_query'] ?? ''}'.trim();
      final secQ = '${action['section_query'] ?? ''}'.trim();
      final title = '${action['title'] ?? (isPdf ? "تقرير سجّل المخصّص" : "ملف Excel مخصّص")}'.trim();
      final rep = await _buildFilteredReport(scopeSubs: scopeSubs, filter: filter, thresholdPct: thr, gradeSheetQuery: sheetQ, sectionQuery: secQ);
      if (rep.warning != null && rep.rows.isEmpty) {
        await _addBot(rep.warning!, creditsUsed: creditsUsed);
        return;
      }
      if (rep.rows.isEmpty) {
        await _addBot(ar ? 'مفيش طلاب مطابقين للفلتر المطلوب لإنشاء الملف.' : 'No matching rows.', creditsUsed: creditsUsed);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n${isPdf ? "📄 ملف PDF مخصّص" : "📊 ملف Excel مخصّص"}:\n• العنوان: $title\n• عدد الصفوف: ${rep.rows.length}' : 'Export ${rep.rows.length} rows?',
        creditsUsed: creditsUsed,
        actionLabel: isPdf ? (ar ? 'إنشاء PDF الآن' : 'Generate PDF') : (ar ? 'إنشاء Excel الآن' : 'Generate Excel'),
        onAction: () async {
          try {
            final res = isPdf
                ? await ReportService.exportCustomPdf(title: title, subtitle: rep.subtitle, headers: rep.headers, rows: rep.rows, shareNow: false)
                : await ReportService.exportCustomFilteredExcel(title: title, headers: rep.headers, rows: rep.rows, shareNow: false);
            await _addBot(
              ar
                  ? 'تم إنشاء ملف ${isPdf ? "PDF" : "Excel"} (${res.rowCount} صف) وحفظه محليًا على جهازك ✓\nتقدر تعاينه فورًا أو تشاركه بأمان:'
                  : 'Saved ${res.rowCount} rows locally ✓',
              previewTitle: title,
              previewHeaders: rep.headers,
              previewRows: rep.rows,
              filePath: res.path,
              fileIsPdf: isPdf,
            );
          } catch (e) {
            await _addBot(ar ? 'تعذر إنشاء الملف: $e' : 'Failed to create file: $e');
          }
        },
      );
      return;
    }

    if (type == 'change_app_settings') {
      final changes = <String>[];
      final lang = action['lang'];
      final theme = action['theme'];
      final ds = action['data_saver'];
      final orb = action['ai_orb'];
      if (lang == 'ar' || lang == 'en') changes.add(ar ? 'اللغة: ${lang == "ar" ? "العربية" : "English"}' : 'Language: $lang');
      if (theme == 'light' || theme == 'dark' || theme == 'system') {
        changes.add(ar ? 'المظهر: ${theme == "light" ? "فاتح" : (theme == "dark" ? "داكن" : "تلقائي")}' : 'Theme: $theme');
      }
      if (ds is bool) changes.add(ar ? 'توفير الباقة: ${ds ? "تشغيل" : "إيقاف"}' : 'Data Saver: $ds');
      if (orb is bool) changes.add(ar ? 'أيقونة Prof العائمة: ${orb ? "إظهار" : "إخفاء"}' : 'Prof Floating Orb: $orb');
      if (changes.isEmpty) {
        await _addBot(reply, creditsUsed: creditsUsed);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n⚙️ تغيير الإعدادات:\n• ${changes.join("\n• ")}' : 'Apply settings?\n${changes.join("\n")}',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تطبيق الآن' : 'Apply',
        onAction: () async {
          if (lang == 'ar' || lang == 'en') {
            appLang.value = '$lang';
            await LocalDb.setKv('lang', '$lang');
          }
          if (theme == 'light' || theme == 'dark' || theme == 'system') {
            appThemeMode.value = theme == 'light' ? ThemeMode.light : (theme == 'dark' ? ThemeMode.dark : ThemeMode.system);
            await LocalDb.setKv('theme', '$theme');
          }
          if (ds is bool) {
            AdService.dataSaver = ds;
            await LocalDb.setKv('data_saver', ds ? '1' : '0');
          }
          if (orb is bool) {
            aiOrbEnabled.value = orb;
            await LocalDb.setKv('ai_orb_enabled', orb ? '1' : '0');
          }
          await _addBot(ar ? 'تم تطبيق الإعدادات فورًا ✓' : 'Settings updated ✓');
        },
      );
      return;
    }

    if (type == 'mark_student_attendance') {
      final sub = _findSubjectIn(_subjects, subQuery) ?? (_subjects.isNotEmpty ? _subjects.first : null);
      final sq = '${action['student_query'] ?? ''}'.trim().toLowerCase();
      final markPresent = action['present'] != false;
      if (sub == null || sq.isEmpty) {
        await _addBot(ar ? 'حدد المادة واسم الطالب أو رقمه.' : 'Specify subject and student.', creditsUsed: creditsUsed);
        return;
      }
      final lecs = await LocalDb.getSessions(sub.id);
      if (lecs.isEmpty) {
        await _addBot(ar ? 'مفيش محاضرات متسجّلة في ${sub.name} لسه.' : 'No lectures yet.', creditsUsed: creditsUsed);
        return;
      }
      final matches = (await LocalDb.getStudents(sub.id)).where((s) => s.studentId == sq || s.name.toLowerCase().contains(sq)).toList();
      if (matches.isEmpty) {
        await _addBot(ar ? 'ملقيتش الطالب «$sq» في ${sub.name}.' : 'Student not found.', creditsUsed: creditsUsed);
        return;
      }
      final st = matches.first;
      final lec = lecs.first;
      await _addBot(
        ar ? '$reply\n\n📝 آخر محاضرة (${lec.code}) في ${sub.name}:\n• ${markPresent ? "تحضير" : "إلغاء حضور"}: ${st.name} (${st.studentId})' : '${markPresent ? "Mark" : "Unmark"} ${st.name}?',
        isDanger: !markPresent,
        creditsUsed: creditsUsed,
        actionLabel: markPresent ? (ar ? 'تأكيد التحضير' : 'Mark Present') : (ar ? 'إلغاء الحضور' : 'Unmark'),
        onAction: () async {
          if (markPresent) {
            await LocalDb.markPresent(sessionId: lec.id, studentId: st.studentId, method: 'manual');
          } else {
            await LocalDb.unmarkPresent(lec.id, st.studentId);
            await LocalDbSignalV2.blacklistStudent(lec.id, st.studentId);
          }
          await _addBot(ar ? 'تم التحديث في محاضرة ${lec.code} ✓' : 'Updated ✓');
        },
      );
      return;
    }

    if (type == 'save_lecture_note') {
      final sub = _findSubjectIn(_subjects, subQuery) ?? (_subjects.isNotEmpty ? _subjects.first : null);
      final note = '${action['note'] ?? ''}'.trim();
      if (sub == null || note.isEmpty) {
        await _addBot(ar ? 'حدد المادة ونص الملحوظة.' : 'Specify subject and note.', creditsUsed: creditsUsed);
        return;
      }
      final lecs = await LocalDb.getSessions(sub.id);
      if (lecs.isEmpty) {
        await _addBot(ar ? 'مفيش محاضرات في ${sub.name} لسه.' : 'No lectures yet.', creditsUsed: creditsUsed);
        return;
      }
      final lec = lecs.first;
      await _addBot(
        ar ? '$reply\n\n📌 ملحوظة في محاضرة ${lec.code} (${sub.name}):\n«$note»' : 'Save note?',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'حفظ الملحوظة' : 'Save Note',
        onAction: () async {
          await LocalDb.updateSessionNote(lec.id, note);
          await _addBot(ar ? 'اتحفظت الملحوظة وهتظهرلك تلقائيًا في بداية المحاضرة الجاية ✓' : 'Note saved ✓');
        },
      );
      return;
    }

    if (type == 'pick_random_student') {
      final sub = _findSubjectIn(_subjects, subQuery) ?? (_subjects.isNotEmpty ? _subjects.first : null);
      if (sub == null) {
        await _addBot(ar ? 'مفيش مواد مسجلة لسه.' : 'No subjects yet.', creditsUsed: creditsUsed);
        return;
      }
      final stus = await LocalDb.getStudents(sub.id);
      var pool = stus;
      if (action['present_only'] == true) {
        final lecs = await LocalDb.getSessions(sub.id);
        if (lecs.isNotEmpty) {
          final att = (await LocalDb.getAttendance(lecs.first.id)).map((e) => e.studentId).toSet();
          final p = stus.where((s) => att.contains(s.studentId)).toList();
          if (p.isNotEmpty) pool = p;
        }
      }
      if (pool.isEmpty) {
        await _addBot(ar ? 'مفيش طلاب في ${sub.name}.' : 'No students.', creditsUsed: creditsUsed);
        return;
      }
      final picked = pool[Random().nextInt(pool.length)];
      await _addBot(
        ar ? '🎲 اختيار عشوائي من ${sub.name}:\n\n**${picked.name}**\n(${picked.studentId})' : '🎲 ${picked.name} (${picked.studentId})',
        creditsUsed: creditsUsed,
      );
      return;
    }

    if (type == 'open_page') {
      final pg = '${action['page'] ?? ''}'.toLowerCase();
      final sub = _findSubjectIn(_subjects, subQuery) ?? (_subjects.isNotEmpty ? _subjects.first : null);
      Widget? dest;
      if (pg == 'backup') dest = const BackupPage();
      if (pg == 'excuses') dest = const ExcusesInboxPage();
      if (pg == 'settings') dest = SettingsPage(onSwitchRole: () {});
      if (pg == 'profile') dest = ProfilePage(role: 'professor', onSwitchRole: () {});
      if (pg == 'students') dest = const StudentHubPage();
      if (pg == 'account') dest = const AccountPage();
      if (pg == 'support') dest = const SupportPage(role: 'doctor');
      if (pg == 'grades' && sub != null) dest = GradesPage(subject: sub);
      if (pg == 'bonus' && sub != null) dest = BonusPage(subject: sub);
      if (pg == 'surveys' && sub != null) dest = ProfSurveysPage(subject: sub);
      if (dest == null) {
        await _addBot(reply, creditsUsed: creditsUsed, sourcePrompt: sourcePrompt, canTrainFeedback: true);
        return;
      }
      await _addBot(
        reply,
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'فتح الشاشة الآن' : 'Open Screen',
        onAction: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => dest!));
        },
      );
      return;
    }

    if (type == 'find_student') {
      final sq = '${action['student_query'] ?? ''}'.trim();
      final rows = await LocalDb.searchAllStudents(sq, limit: 12);
      if (rows.isEmpty) {
        await _addBot(ar ? 'ملقيتش طالب مطابق لـ «$sq».' : 'No matching student.', creditsUsed: creditsUsed);
      } else {
        final list = rows.map((r) => '• ${r['name']} (${r['student_id']}) — ${r['subjects_count']} مواد').join('\n');
        await _addBot(ar ? 'نتائج البحث عن «$sq»:\n\n$list' : list, creditsUsed: creditsUsed);
      }
      return;
    }

    await _addBot(reply, creditsUsed: creditsUsed, sourcePrompt: sourcePrompt, canTrainFeedback: true);
  }

  // ---- 1-Tap Local-First Smart Actions (FREE — 0 units!) ----
  Future<void> _runAtRiskStudents() async {
    final ar = appLang.value == 'ar';
    await _addUser(ar ? 'مين الطلاب في خطر الغياب (أقل من 75%)؟' : 'At-risk students (below 75%)?');
    final flagged = <String>[];
    for (final s in _subjects) {
      final sessions = await LocalDb.getSessions(s.id);
      if (sessions.isEmpty) continue;
      final students = await LocalDb.getStudents(s.id);
      final present = await LocalDb.getPresentCounts(s.id);
      for (final st in students) {
        final cnt = present[st.studentId] ?? 0;
        final pct = (cnt / sessions.length) * 100;
        if (pct < 75) {
          flagged.add('• ${st.name} (${st.studentId}) — ${s.code}: ${pct.toStringAsFixed(0)}% ($cnt/${sessions.length})');
        }
      }
    }
    if (flagged.isEmpty) {
      await _addBot(_subjects.isEmpty
          ? (ar ? 'لسه مفيش مواد أو محاضرات متسجّلة عشان أحلل الغياب.' : 'No subjects recorded yet.')
          : (ar ? 'ممتاز! مفيش أي طالب حضوره أقل من 75% حاليًا ✓' : 'No students below 75%.'));
      return;
    }
    final shown = flagged.take(25).join('\n');
    final extra = flagged.length > 25 ? '\n...و ${flagged.length - 25} طالب تاني.' : '';
    await _addBot(ar ? 'لقيت ${flagged.length} طالب حضورهم أقل من 75%:\n\n$shown$extra' : '$shown$extra');
  }

  Future<void> _runLastLectureSummary() async {
    final ar = appLang.value == 'ar';
    await _addUser(ar ? 'لخّصلي آخر محاضرة' : 'Summarize last lecture');
    final recent = await LocalDb.getRecentSessions(limit: 1);
    if (recent.isEmpty) {
      await _addBot(ar ? 'لسه مفيش محاضرات متسجّلة.' : 'No lectures yet.');
      return;
    }
    final r = recent.first;
    final subName = '${r['subject_name'] ?? ''}';
    final subCode = '${r['subject_code'] ?? ''}';
    final code = '${r['code'] ?? ''}';
    final mode = '${r['mode'] ?? 'br'}'.toUpperCase();
    final present = (r['present_count'] as int?) ?? 0;
    final total = (r['total_students'] as int?) ?? 0;
    final pct = total > 0 ? ((present / total) * 100).toStringAsFixed(0) : '—';
    final note = '${r['note'] ?? ''}'.trim();
    final synced = ((r['is_synced'] as int?) ?? 1) == 1;
    final buf = StringBuffer()
      ..writeln(ar ? 'آخر محاضرة: $subName ($subCode)' : 'Last: $subName ($subCode)')
      ..writeln(ar ? '• الكود: $code ($mode)' : '• Code: $code ($mode)')
      ..writeln(ar ? '• الحضور: $present / $total ($pct%)' : '• Attendance: $present/$total ($pct%)')
      ..writeln(ar ? '• الحالة: ${synced ? "متزامنة ✓" : "محفوظة أوفلاين"}' : '• Synced: $synced');
    if (note.isNotEmpty) buf.writeln(ar ? '• ملاحظتك: «$note»' : '• Note: "$note"');
    await _addBot(buf.toString().trim());
  }

  Future<void> _runNotesDigest() async {
    final ar = appLang.value == 'ar';
    await _addUser(ar ? 'ملخص آراء الطلبة عن آخر محاضرة' : 'Student feedback digest');
    if (!SupabaseService.isSignedIn) {
      await _addBot(ar ? 'سجّل دخول الأول لعرض آراء الطلبة.' : 'Sign in first.');
      return;
    }
    final recent = await LocalDb.getRecentSessions(limit: 1);
    if (recent.isEmpty) {
      await _addBot(ar ? 'مفيش محاضرات لسه.' : 'No lectures yet.');
      return;
    }
    final code = '${recent.first['code'] ?? ''}';
    final subName = '${recent.first['subject_name'] ?? ''}';
    final digest = await SupabaseService.fetchLectureNotesDigest(code);
    if (digest == null) {
      await _addBot(ar ? 'تعذّر الاتصال بالسيرفر — جرّب تاني.' : 'Server unreachable.');
      return;
    }
    final total = (digest['total'] as num?)?.toInt() ?? 0;
    final flagged = (digest['filtered_out'] as num?)?.toInt() ?? 0;
    final cleanNotes = ((digest['notes'] as List?) ?? []).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
    if (cleanNotes.isEmpty) {
      await _addBot(ar ? 'لسه مفيش ملاحظات مكتوبة لمحاضرة $subName ($code).' : 'No notes yet.');
      return;
    }
    final aiRes = await SupabaseService.invokeAiAssistant(
      mode: 'summarize_notes',
      prompt: 'summarize',
      contextData: {'subject': subName, 'notes': cleanNotes.take(40).toList()},
    );
    if (aiRes != null && aiRes['ok'] == true && '${aiRes['reply'] ?? ''}'.isNotEmpty) {
      if (aiRes['quota'] is Map && mounted) setState(() => _quota = Map<String, dynamic>.from(aiRes['quota'] as Map));
      await _addBot(
        '${aiRes['reply']}\n\n${ar ? "(تم فحص $total رسالة وحجب $flagged رسالة غير لائقة)" : "(Screened $total)"}',
        creditsUsed: (aiRes['credits_charged'] as num?)?.toInt(),
      );
      return;
    }
    await _addBot(cleanNotes.take(8).map((n) => '• $n').join('\n'));
  }

  Future<void> _runDraftCancelAlert() async {
    final ar = appLang.value == 'ar';
    await _addUser(ar ? 'جهّز إشعار إلغاء / تأجيل محاضرة' : 'Draft cancel alert');
    if (_subjects.isEmpty) {
      await _addBot(ar ? 'ضيف مادة الأول.' : 'Add a subject first.');
      return;
    }
    final sub = _subjects.first;
    final draft = ar
        ? 'أعزائي طلاب مادة ${sub.name}، نحيطكم علمًا بأنه تم إلغاء محاضرة اليوم، وسنوافيكم بموعد التعويض قريبًا.'
        : 'Dear ${sub.name} students, today\'s lecture is cancelled.';
    await _addBot(
      ar ? 'مسودة جاهزة لطلاب ${sub.name}:\n\n«$draft»' : draft,
      actionLabel: ar ? 'إرسال للطلاب الآن' : 'Send Now',
      onAction: () async {
        final ok = await SupabaseService.announceLectureAlert(
          subjectId: sub.id,
          subjectName: sub.name,
          subjectCode: sub.code,
          kind: 'cancelled',
          message: draft,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? (ar ? 'تم الإرسال ✓' : 'Sent ✓') : (ar ? 'تأكد من تسجيل الدخول والنت.' : 'Failed.'))),
          );
        }
      },
    );
  }

  Future<void> _runPendingExcuses() async {
    final ar = appLang.value == 'ar';
    await _addUser(ar ? 'كم عذر مستني مراجعة؟' : 'Pending excuses?');
    if (!SupabaseService.isSignedIn) {
      await _addBot(ar ? 'سجّل دخول الأول.' : 'Sign in first.');
      return;
    }
    final cnt = await SupabaseService.fetchPendingExcusesCount();
    await _addBot(
      cnt == 0 ? (ar ? 'مفيش أعذار معلّقة حاليًا ✓' : 'No pending excuses.') : (ar ? 'عندك $cnt عذر مستني مراجعتك.' : '$cnt pending excuse(s).'),
      actionLabel: cnt > 0 ? (ar ? 'فتح صندوق الأعذار' : 'Open Excuses') : null,
      onAction: cnt > 0 ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExcusesInboxPage())) : null,
    );
  }

  Future<void> _flagForTraining(int msgIdx) async {
    final m = _msgs[msgIdx];
    final prompt = m.sourcePrompt ?? '';
    if (prompt.isEmpty) return;
    final ar = appLang.value == 'ar';
    final noteC = TextEditingController();
    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? '🎓 تعليم Prof للمرة الجاية' : 'Teach Prof'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(ar ? 'أمرك: «$prompt»' : 'Prompt: "$prompt"', style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 10),
            TextField(
              controller: noteC,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: ar ? 'كان مفروض يعمل إيه؟ (اختياري)' : 'Expected behavior?',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ar ? 'إرسال للتدريب ✓' : 'Submit'),
          ),
        ],
      ),
    );
    if (sent != true) return;
    await SupabaseService.logAiLearningEvent(
      prompt: prompt,
      aiReply: m.text,
      outcome: 'needs_training',
      feedback: noteC.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _msgs[msgIdx] = _ChatMsg(
        fromUser: m.fromUser,
        text: m.text,
        actionLabel: m.actionLabel,
        onAction: m.onAction,
        isDanger: m.isDanger,
        actionDone: m.actionDone,
        creditsUsed: m.creditsUsed,
        sourcePrompt: m.sourcePrompt,
        canTrainFeedback: true,
        trainSent: true,
      );
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ar ? 'اتسجّل المثال لتدريب Prof ✓' : 'Saved for training ✓')),
    );
  }

  Future<void> _handleCustomPrompt() async {
    final text = _inputC.text.trim();
    if (text.isEmpty || _busy) return;
    final ar = appLang.value == 'ar';
    if (!_canUseAi) {
      await EntitlementService.showProUpgradeSheet(context, featureName: 'Prof', featureKey: 'ai');
      return;
    }

    _inputC.clear();
    HapticFeedback.lightImpact();
    await _addUser(text);

    final freshSubs = await LocalDb.getAllSubjects();
    if (mounted) _subjects = freshSubs;
    final recent = await LocalDb.getRecentSessions(limit: 8);
    final stuCounts = await LocalDb.getStudentCountsBySubject();
    final lecCounts = await LocalDb.getSessionCountsBySubject();
    final unis = await LocalDb.getUniversities();
    final uniNames = {for (final u in unis) u.id: u.name};
    final subsPayload = <Map<String, dynamic>>[];
    for (final s in freshSubs) {
      final secs = await LocalDb.getSections(s.id);
      subsPayload.add({
        'id': s.id,
        'name': s.name,
        'code': s.code,
        'university_id': s.universityId,
        'university': uniNames[s.universityId] ?? '',
        'students': stuCounts[s.id] ?? 0,
        'lectures': lecCounts[s.id] ?? 0,
        'sections': secs.map((sec) => {'name': sec.name, 'time': '${sec.startTime}-${sec.endTime}'}).toList(),
      });
    }
    final ctxData = {
      'universities': unis.map((u) => {'id': u.id, 'name': u.name}).toList(),
      'subjects': subsPayload,
      'recent_lectures': recent
          .map((r) => {
                'subject': r['subject_name'],
                'code': r['code'],
                'title': r['title'],
                'present': r['present_count'],
                'total': r['total_students'],
                'note': r['note'],
              })
          .toList(),
      'app_settings': {
        'lang': appLang.value,
        'theme': appThemeMode.value.name,
        'data_saver': AdService.dataSaver,
        'ai_orb': aiOrbEnabled.value,
      },
    };

    final prior = _msgs.length > 1 ? _msgs.sublist(0, _msgs.length - 1) : <_ChatMsg>[];
    final historyPayload = prior
        .skip(prior.length > 14 ? prior.length - 14 : 0)
        .map((m) => {'role': m.fromUser ? 'user' : 'model', 'text': m.text})
        .toList();

    final aiRes = await SupabaseService.invokeAiAssistant(
      mode: _isAiPro ? 'ai_pro_agent' : 'ask',
      prompt: text,
      contextData: ctxData,
      history: historyPayload,
    );
    if (aiRes != null) {
      if (aiRes['quota'] is Map && mounted) {
        setState(() => _quota = Map<String, dynamic>.from(aiRes['quota'] as Map));
      }
      final charged = (aiRes['credits_charged'] as num?)?.toInt();
      if (aiRes['ok'] == true) {
        final reply = '${aiRes['reply'] ?? ''}'.trim();
        final multi = (aiRes['actions'] is List)
            ? (aiRes['actions'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
            : <Map<String, dynamic>>[];
        if (multi.length > 1) {
          await _prepareBatchActions(reply, multi, charged, text);
          return;
        }
        if (multi.length == 1) {
          await _prepareAgentAction(reply, multi.first, charged, text);
          return;
        }
        if (aiRes['action'] is Map) {
          await _prepareAgentAction(reply, Map<String, dynamic>.from(aiRes['action'] as Map), charged, text);
          return;
        }
        if (reply.isNotEmpty) {
          await _addBot(reply, creditsUsed: charged, sourcePrompt: text, canTrainFeedback: true);
          return;
        }
      } else if ('${aiRes['reply'] ?? ''}'.isNotEmpty) {
        await _addBot('${aiRes['reply']}');
        return;
      }
    }

    await _addBot(
      ar
          ? 'Prof السحابي مش متاح حاليًا — اتأكد من النت وتسجيل الدخول، وكل الأزرار المحلية شغّالة مجانًا!'
          : 'Cloud unavailable — check internet & sign-in.',
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => aiOrbInChat.value = false);
    _inputC.dispose();
    _scrollC.dispose();
    super.dispose();
  }

  Color _quotaColor(double pct) =>
      pct > 0.35 ? SajjilTheme.cobaltSky : (pct > 0.12 ? SajjilTheme.amber : SajjilTheme.crimson);

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: Row(
          children: [
            const ProfMascotAvatar(size: 34),
            const SizedBox(width: 9),
            const Text('Prof', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (_isAiPro ? SajjilTheme.violet : SajjilTheme.cobaltSky).withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                _isAiPro ? 'AI Pro' : 'Pro',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: _isAiPro ? SajjilTheme.violet : SajjilTheme.cobaltSky,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: ar ? 'الملفات المحفوظة' : 'Saved files',
            icon: const Icon(Icons.folder_copy_rounded, color: SajjilTheme.cobaltSky),
            onPressed: _showSavedReportsSheet,
          ),
          IconButton(
            tooltip: ar ? 'مسح المحادثة' : 'Clear chat',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _confirmClearChat,
          ),
        ],
      ),
      body: Column(
        children: [
          // Daily & Weekly Limits ONLY (crystal clear for the doctor!)
          if (_quota != null)
            Builder(builder: (_) {
              final usedToday = (_quota!['used_today'] as num?)?.toInt() ?? 0;
              final dailyCap = (_quota!['daily_cap'] as num?)?.toInt() ?? 0;
              final remToday = (_quota!['remaining_today'] as num?)?.toInt() ?? (_quota!['available_now'] as num?)?.toInt() ?? 0;
              final usedWeek = (_quota!['used_week'] as num?)?.toInt() ?? 0;
              final weeklyCap = (_quota!['weekly_cap'] as num?)?.toInt() ?? 0;
              final remWeek = (_quota!['remaining_week'] as num?)?.toInt() ?? (weeklyCap - usedWeek).clamp(0, weeklyCap);

              final dayPct = dailyCap > 0 ? (remToday / dailyCap).clamp(0.0, 1.0) : 0.0;
              final weekPct = weeklyCap > 0 ? (remWeek / weeklyCap).clamp(0.0, 1.0) : 0.0;
              final dayColor = _quotaColor(dayPct);
              final weekColor = _quotaColor(weekPct);

              return Container(
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: dayColor.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                ar ? 'اليوم: متبقي $remToday / $dailyCap' : 'Today: $remToday / $dailyCap left',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: dayColor),
                              ),
                              const SizedBox(height: 5),
                              LinearProgressIndicator(value: dayPct, minHeight: 6, color: dayColor, borderRadius: BorderRadius.circular(99)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                ar ? 'الأسبوع: متبقي $remWeek / $weeklyCap' : 'Week: $remWeek / $weeklyCap left',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: weekColor),
                              ),
                              const SizedBox(height: 5),
                              LinearProgressIndicator(value: weekPct, minHeight: 6, color: weekColor, borderRadius: BorderRadius.circular(99)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _MiniStat(label: ar ? 'مستهلك اليوم: $usedToday' : 'Used today: $usedToday'),
                        _MiniStat(label: ar ? 'مستهلك الأسبوع: $usedWeek' : 'Used week: $usedWeek'),
                      ],
                    ),
                  ],
                ),
              );
            }),

          // 1-Tap Prompt Chips (FREE local actions!)
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                _PromptChip(label: ar ? '⚠️ أقل من 75% حضور' : 'Below 75%', onTap: _runAtRiskStudents),
                _PromptChip(label: ar ? '📊 ملخص آخر محاضرة' : 'Last Lecture', onTap: _runLastLectureSummary),
                _PromptChip(label: ar ? '✨ آراء الطلبة' : 'Feedback', onTap: _runNotesDigest),
                _PromptChip(label: ar ? '📢 مسودة إلغاء' : 'Cancel Draft', onTap: _runDraftCancelAlert),
                _PromptChip(label: ar ? '📩 الأعذار المعلّقة' : 'Excuses', onTap: _runPendingExcuses),
              ],
            ),
          ),
          const Divider(height: 1),

          // Chat Area
          Expanded(
            child: ListView.builder(
              controller: _scrollC,
              padding: const EdgeInsets.all(14),
              itemCount: _msgs.length + (_busy ? 1 : 0),
              itemBuilder: (ctx, i) {
                if (i == _msgs.length) {
                  return Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ProfMascotAvatar(size: 28),
                          const SizedBox(width: 8),
                          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)),
                        ],
                      ),
                    ),
                  );
                }
                final m = _msgs[i];
                return Align(
                  alignment: m.fromUser ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(13),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(ctx).size.width * 0.86),
                    decoration: BoxDecoration(
                      color: m.fromUser
                          ? SajjilTheme.cobalt.withValues(alpha: 0.2)
                          : Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: m.fromUser
                            ? SajjilTheme.cobalt.withValues(alpha: 0.45)
                            : Theme.of(ctx).dividerColor.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!m.fromUser) ...[
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ProfMascotAvatar(size: 22),
                              SizedBox(width: 6),
                              Text('Prof', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: SajjilTheme.cobaltSky)),
                            ],
                          ),
                          const SizedBox(height: 6),
                        ],
                        SelectableText(m.text, style: const TextStyle(fontSize: 13.5, height: 1.5)),
                        if (!m.fromUser && (m.creditsUsed != null || (m.canTrainFeedback && m.sourcePrompt != null))) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (m.creditsUsed != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: SajjilTheme.cobaltSky.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    ar ? 'الاستهلاك: ${m.creditsUsed} وحدة' : 'Used: ${m.creditsUsed} unit(s)',
                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: SajjilTheme.cobaltSky),
                                  ),
                                ),
                              if (m.canTrainFeedback && m.sourcePrompt != null && !m.trainSent)
                                InkWell(
                                  onTap: () => _flagForTraining(i),
                                  borderRadius: BorderRadius.circular(99),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: SajjilTheme.violet.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      ar ? '🎓 علّم Prof' : 'Train Prof',
                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: SajjilTheme.violet),
                                    ),
                                  ),
                                ),
                              if (m.trainSent)
                                Text(
                                  ar ? '✓ اتبعت للتدريب' : '✓ Sent',
                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: SajjilTheme.cobaltSky),
                                ),
                            ],
                          ),
                        ],
                        if (m.filePath != null && m.filePath!.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              if (m.previewHeaders != null && m.previewHeaders!.isNotEmpty)
                                FilledButton.tonalIcon(
                                  onPressed: () => _showTablePreviewModal(
                                    title: m.previewTitle ?? 'Report',
                                    headers: m.previewHeaders!,
                                    rows: m.previewRows ?? const [],
                                    filePath: m.filePath,
                                    isPdf: m.fileIsPdf,
                                  ),
                                  icon: const Icon(Icons.visibility_rounded, size: 17),
                                  label: Text(ar ? 'معاينة الجدول' : 'Preview'),
                                ),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: m.fileIsPdf ? SajjilTheme.crimson : SajjilTheme.emeraldDark,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () async {
                                  final ok = await ReportService.shareReportFile(
                                    filePath: m.filePath!,
                                    title: m.previewTitle ?? 'Report',
                                    isPdf: m.fileIsPdf,
                                  );
                                  if (!ok && mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(ar ? 'مفيش تطبيق خارجي فتح الملف — تقدر تعاينه من «معاينة الجدول» أو «الملفات المحفوظة».' : 'Saved in archive.')),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.share_rounded, size: 17),
                                label: Text(ar ? 'مشاركة / فتح' : 'Open / Share'),
                              ),
                            ],
                          ),
                        ],
                        if (m.actionLabel != null && m.onAction != null && !m.actionDone) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: m.isDanger ? SajjilTheme.crimson : SajjilTheme.cobalt,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () {
                                  final cb = m.onAction;
                                  setState(() {
                                    _msgs[i] = m.markActionDone();
                                  });
                                  cb?.call();
                                },
                                icon: Icon(m.isDanger ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded, size: 17),
                                label: Text(m.actionLabel!),
                              ),
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    _msgs[i] = m.markActionDone();
                                  });
                                },
                                child: Text(ar ? 'إلغاء' : 'Cancel'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputC,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _handleCustomPrompt(),
                      decoration: InputDecoration(
                        hintText: ar ? 'اكتب طلبك لـ Prof هنا...' : 'Ask Prof anything...',
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: SajjilTheme.cobalt,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(48, 48),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: _busy ? null : _handleCustomPrompt,
                    child: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  const _MiniStat({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
    );
  }
}

class _PromptChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _PromptChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ActionChip(
        label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        onPressed: onTap,
      ),
    );
  }
}
