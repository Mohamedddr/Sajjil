import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/entitlement_service.dart';
import '../../services/report_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/floating_ai_orb.dart';
import 'excuses_inbox_page.dart';

class _ChatMsg {
  final bool fromUser;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isDanger;
  final bool actionDone;
  final int? creditsUsed;
  const _ChatMsg({
    required this.fromUser,
    required this.text,
    this.actionLabel,
    this.onAction,
    this.isDanger = false,
    this.actionDone = false,
    this.creditsUsed,
  });
}

/// «مساعد سجّل الذكي ✨»
///   - Weighted Token/Credit Quota Bar (capped 4-week rollover — unused Fri/Sat rolls forward!)
///   - Real `AI Pro` Action Agent with mandatory Confirm Cards before ANY destructive/bulk action!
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
    final ar = appLang.value == 'ar';
    final allowed = EntitlementService.canUse('ai') || ent.role == 'doctor' || ent.role == 'assistant' || !ent.signedIn;
    if (!mounted) return;
    setState(() {
      _subjects = subs;
      _canUseAi = allowed;
      _isAiPro = ent.isAiProActive;
      _quota = quota;
      _msgs.add(_ChatMsg(
        fromUser: false,
        text: ar
            ? (_isAiPro
                ? 'أهلًا يا دكتور! إنت على باقة AI Pro — أقدر أجهزلك أوامر حقيقية (حذف مادة/طالب، بونص لكل اللي حضروا ≥ 90% عبر كل المواد، إشعار إلغاء، أو تصدير Excel) بكارت تأكيد قبل أي تنفيذ!\nرصيدك محسوب بالوزن الفعلي لكل أمر وبيترحّل تلقائيًا طول الشهر.'
                : 'أهلًا يا دكتور! أنا مساعد سجّل الذكي داخل محاضراتك فقط.\nاختار أي مهمة سريعة تحت أو اكتبلي سؤالك عن الحضور، المواعيد، الأعذار، أو ملخص آراء الطلبة.')
            : 'Hi Professor! I am your scoped Sajjil assistant.',
      ));
    });
  }

  void _scrollEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollC.hasClients) {
        _scrollC.animateTo(
          _scrollC.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _addBot(
    String text, {
    String? actionLabel,
    VoidCallback? onAction,
    bool isDanger = false,
    int? creditsUsed,
  }) async {
    if (!mounted) return;
    setState(() {
      _msgs.add(_ChatMsg(
        fromUser: false,
        text: text,
        actionLabel: actionLabel,
        onAction: onAction,
        isDanger: isDanger,
        creditsUsed: creditsUsed,
      ));
      _busy = false;
    });
    _scrollEnd();
  }

  Subject? _findSubject(String q) {
    final clean = q.trim().toLowerCase();
    if (clean.isEmpty) return null;
    for (final s in _subjects) {
      if (s.code.toLowerCase() == clean || s.name.toLowerCase() == clean) return s;
    }
    for (final s in _subjects) {
      if (s.code.toLowerCase().contains(clean) || s.name.toLowerCase().contains(clean)) return s;
    }
    return null;
  }

  /// Prepares a SAFE Confirm Card for every `AI Pro` structured action (ZERO silent mutations!).
  Future<void> _prepareAgentAction(String reply, Map<String, dynamic> action, int? creditsUsed) async {
    final ar = appLang.value == 'ar';
    final type = '${action['type'] ?? ''}';
    final subQuery = '${action['subject_query'] ?? ''}'.trim();

    if (type == 'delete_subject') {
      final sub = _findSubject(subQuery);
      if (sub == null) {
        await _addBot(
          ar ? 'ملقيتش مادة مطابقة لـ «$subQuery». المواد المتاحة: ${_subjects.map((s) => "${s.name} (${s.code})").join("، ")}' : 'Subject not found: $subQuery',
          creditsUsed: creditsUsed,
        );
        return;
      }
      final stu = await LocalDb.getStudents(sub.id);
      await _addBot(
        ar
            ? '$reply\n\n⚠️ تأكيد حذف المادة:\n• الاسم: ${sub.name} (${sub.code})\n• عدد الطلاب المسجلين: ${stu.length}'
            : '$reply\n\nConfirm delete: ${sub.name} (${sub.code}) — ${stu.length} students',
        isDanger: true,
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد حذف ${sub.code}' : 'Confirm Delete',
        onAction: () async {
          await LocalDb.deleteSubject(sub.id);
          final fresh = await LocalDb.getAllSubjects();
          if (mounted) setState(() => _subjects = fresh);
          await _addBot(ar ? 'تم حذف مادة ${sub.name} (${sub.code}) من جهازك ✓' : 'Deleted ${sub.name} ✓');
        },
      );
      return;
    }

    if (type == 'delete_student') {
      final sq = '${action['student_query'] ?? ''}'.trim().toLowerCase();
      final scopeSubs = subQuery.isEmpty ? _subjects : [if (_findSubject(subQuery) != null) _findSubject(subQuery)!];
      final matches = <(Subject, StudentRecord)>[];
      for (final s in scopeSubs) {
        final students = await LocalDb.getStudents(s.id);
        for (final st in students) {
          if (st.studentId == sq || st.name.toLowerCase().contains(sq)) {
            matches.add((s, st));
          }
        }
      }
      if (matches.isEmpty) {
        await _addBot(ar ? 'ملقيتش طالب مطابق لـ «$sq».' : 'No matching student.', creditsUsed: creditsUsed);
        return;
      }
      if (matches.length > 1) {
        final list = matches.take(8).map((m) => '• ${m.$2.name} (${m.$2.studentId}) — ${m.$1.code}').join('\n');
        await _addBot(
          ar
              ? 'لقيت أكتر من طالب بنفس الاسم! اكتبلي الرقم الجامعي بالظبط عشان ما أحذفش حد بالغلط:\n\n$list'
              : 'Multiple matches found — specify exact student ID:\n\n$list',
          creditsUsed: creditsUsed,
        );
        return;
      }
      final hit = matches.first;
      await _addBot(
        ar
            ? '$reply\n\n⚠️ تأكيد حذف الطالب:\n• الاسم: ${hit.$2.name}\n• الرقم الجامعي: ${hit.$2.studentId}\n• المادة: ${hit.$1.name} (${hit.$1.code})'
            : 'Confirm delete ${hit.$2.name} (${hit.$2.studentId}) from ${hit.$1.code}?',
        isDanger: true,
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تأكيد حذف الطالب' : 'Confirm Delete',
        onAction: () async {
          await LocalDb.deleteStudent(hit.$1.id, hit.$2.studentId);
          await _addBot(ar ? 'تم حذف ${hit.$2.name} (${hit.$2.studentId}) من ${hit.$1.name} ✓' : 'Removed ✓');
        },
      );
      return;
    }

    if (type == 'bulk_bonus_rule') {
      final minPct = (action['min_attendance_pct'] is num) ? (action['min_attendance_pct'] as num).toDouble() : 90.0;
      final pts = (action['points'] is num) ? (action['points'] as num).toInt() : 1;
      final reason = '${action['reason'] ?? ''}'.trim().isNotEmpty ? '${action['reason']}'.trim() : 'قاعدة ذكية ($minPct%+)';
      if (pts == 0) {
        await _addBot(reply, creditsUsed: creditsUsed);
        return;
      }
      final scopeSubs = subQuery.isEmpty ? _subjects : [if (_findSubject(subQuery) != null) _findSubject(subQuery)!];
      final hits = <(Subject, StudentRecord, double)>[];
      for (final s in scopeSubs) {
        final lecs = await LocalDb.getSessions(s.id);
        if (lecs.isEmpty) continue;
        final stus = await LocalDb.getStudents(s.id);
        final present = await LocalDb.getPresentCounts(s.id);
        for (final st in stus) {
          final pct = ((present[st.studentId] ?? 0) / lecs.length) * 100;
          if (pct >= minPct) hits.add((s, st, pct));
        }
      }
      if (hits.isEmpty) {
        await _addBot(
          ar ? 'نفّذت البحث عبر ${scopeSubs.length} مادة — مفيش طلاب حضورهم ≥ ${minPct.toStringAsFixed(0)}% حاليًا.' : 'No students match ≥ $minPct%.',
          creditsUsed: creditsUsed,
        );
        return;
      }
      final tag = pts > 0 ? '+$pts' : '$pts';
      final preview = hits.take(6).map((h) => '• ${h.$2.name} (${h.$1.code}: ${h.$3.toStringAsFixed(0)}%)').join('\n');
      final more = hits.length > 6 ? '\n...و ${hits.length - 6} طالب تاني.' : '';
      await _addBot(
        ar
            ? '$reply\n\n🎯 معاينة القاعدة الذكية:\n• الشرط: حضور ≥ ${minPct.toStringAsFixed(0)}%\n• الإجراء: $tag نقطة (${reason})\n• العدد المطابق: ${hits.length} طالب عبر ${hits.map((h) => h.$1.id).toSet().length} مادة\n\n$preview$more'
            : 'Rule preview: $tag pts to ${hits.length} student(s) (≥ $minPct%).',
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
          await _addBot(
            ar
                ? 'تم تنفيذ $tag نقطة على ${hits.length} طالب عبر ${bySub.length} مادة ✓${SupabaseService.isSignedIn ? " (اترفعت للسيرفر: $synced)" : ""}'
                : 'Applied $tag pts to ${hits.length} student(s) ✓',
          );
        },
      );
      return;
    }

    if (type == 'send_lecture_alert') {
      final sub = _findSubject(subQuery) ?? (_subjects.isNotEmpty ? _subjects.first : null);
      if (sub == null) {
        await _addBot(ar ? 'لا توجد مواد مسجلة لإرسال إشعار.' : 'No subjects found.', creditsUsed: creditsUsed);
        return;
      }
      final kind = '${action['kind'] ?? 'info'}';
      final msg = '${action['message'] ?? ''}'.trim();
      await _addBot(
        ar
            ? '$reply\n\n📢 تأكيد الإشعار:\n• المادة: ${sub.name} (${sub.code})\n• النص: «$msg»'
            : 'Confirm alert to ${sub.name}: "$msg"',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'إرسال الإشعار الآن' : 'Send Alert',
        onAction: () async {
          final ok = await SupabaseService.announceLectureAlert(
            subjectId: sub.id,
            subjectName: sub.name,
            subjectCode: sub.code,
            kind: kind == 'cancelled' || kind == 'delayed' ? kind : 'info',
            message: msg,
          );
          await _addBot(ok ? (ar ? 'تم إرسال الإشعار لكل طلاب ${sub.name} ✓' : 'Alert sent ✓') : (ar ? 'تعذّر الإرسال — تأكد من تسجيل الدخول والإنترنت.' : 'Send failed.'));
        },
      );
      return;
    }

    if (type == 'export_subject_excel') {
      final sub = _findSubject(subQuery) ?? (_subjects.isNotEmpty ? _subjects.first : null);
      if (sub == null) {
        await _addBot(ar ? 'لا توجد مادة مطابقة للتصدير.' : 'Subject not found.', creditsUsed: creditsUsed);
        return;
      }
      await _addBot(
        ar ? '$reply\n\n📊 جاهز لتصدير تقرير Excel لمادة ${sub.name} (${sub.code}).' : 'Ready to export ${sub.name} Excel.',
        creditsUsed: creditsUsed,
        actionLabel: ar ? 'تصدير Excel الآن' : 'Export Excel',
        onAction: () async {
          await ReportService.exportSubjectExcel(sub);
        },
      );
      return;
    }

    if (type == 'find_student') {
      final sq = '${action['student_query'] ?? ''}'.trim();
      final rows = await LocalDb.searchAllStudents(sq, limit: 10);
      if (rows.isEmpty) {
        await _addBot(ar ? 'ملقيتش طالب مطابق لـ «$sq».' : 'No matching student.', creditsUsed: creditsUsed);
      } else {
        final list = rows.map((r) => '• ${r['name']} (${r['student_id']}) — ${r['subjects_count']} مواد').join('\n');
        await _addBot(ar ? 'نتائج البحث عن «$sq»:\n\n$list' : list, creditsUsed: creditsUsed);
      }
      return;
    }

    await _addBot(reply, creditsUsed: creditsUsed);
  }

  // ---- 1-Tap Local-First Smart Actions ----
  Future<void> _runAtRiskStudents() async {
    final ar = appLang.value == 'ar';
    setState(() {
      _msgs.add(_ChatMsg(fromUser: true, text: ar ? 'مين الطلاب في خطر الغياب (< 75%)؟' : 'At-risk students (< 75%)?'));
      _busy = true;
    });
    _scrollEnd();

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
      await _addBot(
        _subjects.isEmpty
            ? (ar ? 'لسه مفيش مواد أو محاضرات متسجّلة عشان أحلل الغياب.' : 'No subjects/lectures recorded yet.')
            : (ar ? 'ممتاز! مفيش أي طالب أقل من 75% حضور في موادك حاليًا ✓' : 'Great! No students below 75% attendance.'),
      );
      return;
    }
    final shown = flagged.take(15).join('\n');
    final extra = flagged.length > 15 ? '\n...و ${flagged.length - 15} طالب تاني.' : '';
    await _addBot(
      ar
          ? 'لقيت ${flagged.length} طالب حضورهم أقل من 75%:\n\n$shown$extra'
          : 'Found ${flagged.length} students below 75%:\n\n$shown$extra',
    );
  }

  Future<void> _runLastLectureSummary() async {
    final ar = appLang.value == 'ar';
    setState(() {
      _msgs.add(_ChatMsg(fromUser: true, text: ar ? 'لخّصلي آخر محاضرة' : 'Summarize last lecture'));
      _busy = true;
    });
    _scrollEnd();

    final recent = await LocalDb.getRecentSessions(limit: 1);
    if (recent.isEmpty) {
      await _addBot(ar ? 'لسه مفيش محاضرات متسجّلة لحد دلوقتي.' : 'No lectures recorded yet.');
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
      ..writeln(ar ? 'آخر محاضرة: $subName ($subCode)' : 'Last lecture: $subName ($subCode)')
      ..writeln(ar ? '• الكود: $code ($mode)' : '• Code: $code ($mode)')
      ..writeln(ar ? '• الحضور: $present / $total ($pct%)' : '• Attendance: $present / $total ($pct%)')
      ..writeln(ar ? '• الحالة: ${synced ? "متزامنة مع السيرفر ✓" : "محفوظة أوفلاين (مستنية نت)"}' : '• Status: ${synced ? "Synced ✓" : "Offline"}');
    if (note.isNotEmpty) {
      buf.writeln(ar ? '• ملاحظتك للمحاضرة الجاية: «$note»' : '• Your next-lecture note: "$note"');
    }
    await _addBot(buf.toString().trim());
  }

  Future<void> _runNotesDigest() async {
    final ar = appLang.value == 'ar';
    setState(() {
      _msgs.add(_ChatMsg(fromUser: true, text: ar ? 'ملخص آراء الطلبة عن آخر محاضرة' : 'Student feedback digest'));
      _busy = true;
    });
    _scrollEnd();

    if (!SupabaseService.isSignedIn) {
      await _addBot(ar ? 'سجّل دخول الأول عشان أجيبلك ملخص آراء الطلبة من السيرفر.' : 'Sign in first to fetch student feedback.');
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
      await _addBot(ar ? 'تعذّر الاتصال بالسيرفر دلوقتي — جرّب تاني بعد شوية.' : 'Server unreachable right now.');
      return;
    }
    final total = (digest['total'] as num?)?.toInt() ?? 0;
    final flagged = (digest['filtered_out'] as num?)?.toInt() ?? 0;
    final rawClean = (digest['notes'] as List?) ?? [];
    final cleanNotes = rawClean.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();

    if (cleanNotes.isEmpty) {
      await _addBot(
        ar
            ? 'لسه مفيش ملاحظات مكتوبة لمحاضرة $subName (كود $code).'
                '${flagged > 0 ? "\n(تم حجب $flagged رسالة غير لائقة تلقائيًا ✓)" : ""}'
            : 'No student notes submitted yet for $subName.',
      );
      return;
    }

    // Try cloud Gemini summarization if Edge Function is deployed!
    final aiRes = await SupabaseService.invokeAiAssistant(
      mode: 'summarize_notes',
      prompt: 'summarize',
      contextData: {'subject': subName, 'notes': cleanNotes.take(40).toList()},
    );
    if (aiRes != null && aiRes['ok'] == true && '${aiRes['reply'] ?? ''}'.isNotEmpty) {
      await _addBot(
        '${aiRes['reply']}\n\n${ar ? "(تم فحص $total رسالة وحجب $flagged رسالة غير لائقة تلقائيًا ✓)" : "(Screened $total notes, hidden $flagged)"}',
      );
      return;
    }

    // Clean local fallback digest
    final bullets = cleanNotes.take(8).map((n) => '• $n').join('\n');
    await _addBot(
      ar
          ? 'ملخص ملاحظات الطلاب لمحاضرة $subName ($total مشاركة${flagged > 0 ? "، تم حجب $flagged لفظ غير لائق" : ""}):\n\n$bullets'
          : 'Student feedback for $subName ($total notes):\n\n$bullets',
    );
  }

  Future<void> _runDraftCancelAlert() async {
    final ar = appLang.value == 'ar';
    setState(() {
      _msgs.add(_ChatMsg(fromUser: true, text: ar ? 'جهّز إشعار إلغاء / تأجيل محاضرة' : 'Draft cancel/delay alert'));
      _busy = true;
    });
    _scrollEnd();

    if (_subjects.isEmpty) {
      await _addBot(ar ? 'ضيف مادة الأول عشان أجهّزلك إشعار لطلابها.' : 'Add a subject first.');
      return;
    }
    final sub = _subjects.first;
    final draft = ar
        ? 'أعزائي طلاب مادة ${sub.name}، نحيطكم علمًا بأنه تم إلغاء محاضرة اليوم، وسنوافيكم بموعد التعويض قريبًا. بالتوفيق!'
        : 'Dear ${sub.name} students, today\'s lecture is cancelled. A make-up date will be announced soon.';

    await _addBot(
      ar ? 'مسودة جاهزة لطلاب ${sub.name}:\n\n«$draft»' : 'Draft for ${sub.name}:\n\n"$draft"',
      actionLabel: ar ? 'إرسال للطلاب الآن' : 'Send Now',
      onAction: () async {
        final ok = await SupabaseService.announceLectureAlert(
          subjectId: sub.id,
          subjectName: sub.name,
          subjectCode: sub.code,
          kind: 'cancelled',
          message: draft,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ok
                  ? (ar ? 'تم إرسال الإشعار لكل طلاب ${sub.name} ✓' : 'Alert sent ✓')
                  : (ar ? 'تأكد من تسجيل الدخول والإنترنت أولًا.' : 'Check sign-in and internet.'),
            ),
          ),
        );
      },
    );
  }

  Future<void> _runPendingExcuses() async {
    final ar = appLang.value == 'ar';
    setState(() {
      _msgs.add(_ChatMsg(fromUser: true, text: ar ? 'كم عذر مستني مراجعة؟' : 'Pending excuses count?'));
      _busy = true;
    });
    _scrollEnd();

    if (!SupabaseService.isSignedIn) {
      await _addBot(ar ? 'سجّل دخول الأول لعرض الأعذار المعلّقة.' : 'Sign in first.');
      return;
    }
    final cnt = await SupabaseService.fetchPendingExcusesCount();
    await _addBot(
      cnt == 0
          ? (ar ? 'مفيش أعذار معلّقة حاليًا — كل حاجة تمام ✓' : 'No pending excuses ✓')
          : (ar ? 'عندك $cnt عذر مستني موافقتك أو رفضك.' : '$cnt pending excuse(s) waiting for review.'),
      actionLabel: cnt > 0 ? (ar ? 'فتح صندوق الأعذار' : 'Open Excuses') : null,
      onAction: cnt > 0
          ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExcusesInboxPage()))
          : null,
    );
  }

  Future<void> _handleCustomPrompt() async {
    final text = _inputC.text.trim();
    if (text.isEmpty || _busy) return;
    final ar = appLang.value == 'ar';
    if (!_canUseAi) {
      await EntitlementService.showProUpgradeSheet(context, featureName: ar ? 'مساعد سجّل الذكي' : 'Sajjil AI Assistant', featureKey: 'ai');
      return;
    }

    _inputC.clear();
    HapticFeedback.lightImpact();
    setState(() {
      _msgs.add(_ChatMsg(fromUser: true, text: text));
      _busy = true;
    });
    _scrollEnd();

    // 1. Try smart local keyword routing ONLY for read-only quick buttons (NOT agent mutations!)
    final lower = text.toLowerCase();
    final looksLikeAction = _isAiPro &&
        (lower.contains('امسح') ||
            lower.contains('احذف') ||
            lower.contains('حذف') ||
            lower.contains('شيل') ||
            lower.contains('بونص') ||
            lower.contains('ماينص') ||
            lower.contains('درجات') ||
            lower.contains('ابعت') ||
            lower.contains('ارسل') ||
            lower.contains('تصدير') ||
            lower.contains('excel') ||
            lower.contains('delete') ||
            lower.contains('remove'));

    if (!looksLikeAction) {
      if (lower.contains('خطر') || lower.contains('غايب') || lower.contains('75') || lower.contains('risk')) {
        setState(() => _msgs.removeLast());
        await _runAtRiskStudents();
        return;
      }
      if (lower.contains('آخر محاضرة') || lower.contains('ملخص') || lower.contains('summary')) {
        setState(() => _msgs.removeLast());
        await _runLastLectureSummary();
        return;
      }
      if (lower.contains('رأي') || lower.contains('ملاحظات') || lower.contains('آراء') || lower.contains('feedback')) {
        setState(() => _msgs.removeLast());
        await _runNotesDigest();
        return;
      }
      if (lower.contains('إلغاء') || lower.contains('الغاء') || lower.contains('تأجيل') || lower.contains('cancel')) {
        setState(() => _msgs.removeLast());
        await _runDraftCancelAlert();
        return;
      }
      if (lower.contains('عذر') || lower.contains('أعذار') || lower.contains('excuse')) {
        setState(() => _msgs.removeLast());
        await _runPendingExcuses();
        return;
      }
    }

    // 2. Call Supabase Edge Function `sajjil-assistant` (v4: weighted credits + real AI Pro actions!)
    final recent = await LocalDb.getRecentSessions(limit: 5);
    final ctxData = {
      'subjects': _subjects.map((s) => {'id': s.id, 'name': s.name, 'code': s.code}).toList(),
      'recent_lectures': recent
          .map((r) => {
                'subject': r['subject_name'],
                'code': r['code'],
                'present': r['present_count'],
                'total': r['total_students'],
                'note': r['note'],
              })
          .toList(),
    };
    final aiRes = await SupabaseService.invokeAiAssistant(
      mode: _isAiPro ? 'ai_pro_agent' : 'ask',
      prompt: text,
      contextData: ctxData,
    );
    if (aiRes != null) {
      if (aiRes['quota'] is Map && mounted) {
        setState(() => _quota = Map<String, dynamic>.from(aiRes['quota'] as Map));
      }
      final charged = (aiRes['credits_charged'] as num?)?.toInt();
      if (aiRes['ok'] == true) {
        final reply = '${aiRes['reply'] ?? ''}'.trim();
        if (aiRes['action'] is Map) {
          await _prepareAgentAction(reply, Map<String, dynamic>.from(aiRes['action'] as Map), charged);
          return;
        }
        if (reply.isNotEmpty) {
          await _addBot(reply, creditsUsed: charged);
          return;
        }
      } else if ('${aiRes['reply'] ?? ''}'.isNotEmpty) {
        await _addBot('${aiRes['reply']}');
        return;
      }
    }

    // 3. Honest fallback when offline
    await _addBot(
      ar
          ? 'أنا شغّال حاليًا بالوضع المحلي السريع. اتأكد من النت وتسجيل الدخول لتفعيل أوامر AI Pro الذكية.'
          : 'Running in fast local mode. Check internet & sign-in for AI Pro actions.',
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => aiOrbInChat.value = false);
    _inputC.dispose();
    _scrollC.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Icon(Icons.auto_awesome_rounded, color: SajjilTheme.cobaltSky, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(ar ? 'مساعد سجّل الذكي' : 'Sajjil Smart Assistant', overflow: TextOverflow.ellipsis),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (_isAiPro ? SajjilTheme.violet : SajjilTheme.emerald).withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                _isAiPro ? 'AI Pro' : 'Pro',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: _isAiPro ? SajjilTheme.violet : SajjilTheme.emerald),
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (_quota != null) ...[
            Builder(builder: (_) {
              final rem = (_quota!['remaining'] as num?)?.toInt() ?? 0;
              final unl = (_quota!['unlocked_so_far'] as num?)?.toInt() ?? 0;
              final cap = (_quota!['monthly_cap'] as num?)?.toInt() ?? 0;
              final used = (_quota!['used_month'] as num?)?.toInt() ?? 0;
              final wk = (_quota!['week_index'] as num?)?.toInt() ?? 1;
              final pct = unl > 0 ? (rem / unl).clamp(0.0, 1.0) : 0.0;
              final barC = pct > 0.35 ? SajjilTheme.emerald : (pct > 0.1 ? SajjilTheme.amber : SajjilTheme.crimson);
              return Container(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          ar ? 'الرصيد المتاح الآن: $rem / $unl وحدة' : 'Available: $rem / $unl credits',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: barC),
                        ),
                        Text(
                          ar ? 'أسبوع $wk/4 • الشهر: $used/$cap' : 'Wk $wk/4 • Mo: $used/$cap',
                          style: const TextStyle(fontSize: 10.5),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    LinearProgressIndicator(value: pct, minHeight: 5, color: barC, borderRadius: BorderRadius.circular(99)),
                  ],
                ),
              );
            }),
          ],
          // 1-Tap Prompt Chips
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                _PromptChip(label: ar ? '⚠️ خطر الغياب (<75%)' : 'At-Risk (<75%)', onTap: _runAtRiskStudents),
                _PromptChip(label: ar ? '📊 ملخص آخر محاضرة' : 'Last Lecture', onTap: _runLastLectureSummary),
                _PromptChip(label: ar ? '✨ ملخص آراء الطلبة' : 'Clean Feedback', onTap: _runNotesDigest),
                _PromptChip(label: ar ? '📢 مسودة إلغاء' : 'Cancel Draft', onTap: _runDraftCancelAlert),
                _PromptChip(label: ar ? '📩 الأعذار المعلّقة' : 'Pending Excuses', onTap: _runPendingExcuses),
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
                  return const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: EdgeInsets.all(10),
                      child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2)),
                    ),
                  );
                }
                final m = _msgs[i];
                return Align(
                  alignment: m.fromUser ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(13),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(ctx).size.width * 0.84),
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
                        Text(m.text, style: const TextStyle(fontSize: 13.5, height: 1.5)),
                        if (m.creditsUsed != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            ar ? 'استهلك: ${m.creditsUsed} وحدة ذكية' : 'Used: ${m.creditsUsed} credits',
                            style: TextStyle(fontSize: 10, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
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
                                  backgroundColor: m.isDanger ? SajjilTheme.crimson : SajjilTheme.emeraldDark,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () {
                                  final cb = m.onAction;
                                  setState(() {
                                    _msgs[i] = _ChatMsg(
                                      fromUser: m.fromUser,
                                      text: m.text,
                                      actionLabel: m.actionLabel,
                                      onAction: m.onAction,
                                      isDanger: m.isDanger,
                                      actionDone: true,
                                      creditsUsed: m.creditsUsed,
                                    );
                                  });
                                  cb?.call();
                                },
                                icon: Icon(m.isDanger ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded, size: 17),
                                label: Text(m.actionLabel!),
                              ),
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    _msgs[i] = _ChatMsg(
                                      fromUser: m.fromUser,
                                      text: m.text,
                                      actionLabel: m.actionLabel,
                                      onAction: m.onAction,
                                      isDanger: m.isDanger,
                                      actionDone: true,
                                      creditsUsed: m.creditsUsed,
                                    );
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

          // Input Bar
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
                        hintText: ar ? 'اسأل عن محاضراتك أو مواعيدك...' : 'Ask about your lectures...',
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: SajjilTheme.emeraldDark,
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
