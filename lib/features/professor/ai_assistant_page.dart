import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/entitlement_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/floating_ai_orb.dart';
import 'excuses_inbox_page.dart';

class _ChatMsg {
  final bool fromUser;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _ChatMsg({required this.fromUser, required this.text, this.actionLabel, this.onAction});
}

/// «مساعد سجّل الذكي ✨»
/// Scoped strictly to lecture management, attendance insights, schedules, excuses & clean student feedback.
///   - Works **IMMEDIATELY 100% locally** using real SQLite + Supabase RPC data.
///   - Automatically upgrades to Gemini Flash when Edge Function `sajjil-assistant` is deployed.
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => aiOrbInChat.value = true);
    _init();
  }

  Future<void> _init() async {
    final ent = await EntitlementService.load();
    final subs = widget.subjects.isNotEmpty ? widget.subjects : await LocalDb.getAllSubjects();
    final ar = appLang.value == 'ar';
    final allowed = EntitlementService.canUse('ai') || ent.role == 'doctor' || ent.role == 'assistant' || !ent.signedIn;
    if (!mounted) return;
    setState(() {
      _subjects = subs;
      _canUseAi = allowed;
      _msgs.add(_ChatMsg(
        fromUser: false,
        text: ar
            ? 'أهلًا يا دكتور! أنا مساعد سجّل الذكي داخل محاضراتك فقط.\n'
                'اختار أي مهمة سريعة تحت أو اكتبلي سؤالك عن الحضور، المواعيد، الأعذار، أو ملخص آراء الطلبة (بدون أي ألفاظ مسيئة).'
            : 'Hi Professor! I am your scoped Sajjil lecture assistant.\n'
                'Pick a quick task below or ask about attendance, notes, excuses, or clean student feedback.',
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

  Future<void> _addBot(String text, {String? actionLabel, VoidCallback? onAction}) async {
    if (!mounted) return;
    setState(() {
      _msgs.add(_ChatMsg(fromUser: false, text: text, actionLabel: actionLabel, onAction: onAction));
      _busy = false;
    });
    _scrollEnd();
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
    final flagged = (digest['flagged_hidden'] as num?)?.toInt() ?? 0;
    final rawClean = (digest['clean_notes'] as List?) ?? [];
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

    // 1. Try smart local keyword routing first for instant 0-data answers!
    final lower = text.toLowerCase();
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

    // 2. Try cloud Gemini Flash Edge Function if deployed!
    final recent = await LocalDb.getRecentSessions(limit: 5);
    final ctxData = {
      'subjects': _subjects.map((s) => {'name': s.name, 'code': s.code}).toList(),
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
    final aiRes = await SupabaseService.invokeAiAssistant(mode: 'ask', prompt: text, contextData: ctxData);
    if (aiRes != null && aiRes['ok'] == true && '${aiRes['reply'] ?? ''}'.isNotEmpty) {
      await _addBot('${aiRes['reply']}');
      return;
    }

    // 3. Honest, helpful local response if cloud AI isn't deployed yet
    await _addBot(
      ar
          ? 'أنا شغّال حاليًا بالوضع المحلي السريع (صفر إنترنت تقريبًا!). جرّب الأزرار السريعة فوق زي «طلاب في خطر الغياب»، «ملخص آخر محاضرة»، «آراء الطلبة»، أو «مسودة إلغاء».\n'
              '(ولما تفعّل مفتاح Gemini على السيرفر هرد على أي سؤال حر عن محاضراتك فورًا!)'
          : 'Currently running in fast local mode! Use the quick chips above for instant lecture insights.',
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
            Text(ar ? 'مساعد سجّل الذكي' : 'Sajjil Smart Assistant'),
          ],
        ),
      ),
      body: Column(
        children: [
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
                        if (m.actionLabel != null && m.onAction != null) ...[
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
                            onPressed: m.onAction,
                            icon: const Icon(Icons.bolt_rounded, size: 17),
                            label: Text(m.actionLabel!),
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
