import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/supabase_service.dart';

/// Full Support Tickets page (works for BOTH anonymous Students & Doctors!).
class SupportPage extends StatefulWidget {
  final String role; // 'student' | 'doctor' | 'assistant'
  const SupportPage({super.key, required this.role});

  @override
  State<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends State<SupportPage> {
  String _anonId = '';
  List<Map<String, dynamic>> _tickets = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _anonId = await LocalDb.getOrCreateDeviceId();
    final c = SupabaseService.client;
    if (c != null) {
      try {
        final res = await c.rpc('support_my', params: {'p_anon_id': _anonId});
        if (res is List) {
          _tickets = res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _newTicket() async {
    final ar = appLang.value == 'ar';
    final subjC = TextEditingController();
    final bodyC = TextEditingController();
    final contactC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'رسالة دعم جديدة' : 'New Support Ticket'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: subjC, decoration: InputDecoration(labelText: ar ? 'الموضوع' : 'Subject')),
            const SizedBox(height: 8),
            TextField(controller: contactC, decoration: InputDecoration(labelText: ar ? 'رقم للتواصل / بريد (اختياري)' : 'Contact (optional)')),
            const SizedBox(height: 8),
            TextField(controller: bodyC, maxLines: 4, decoration: InputDecoration(labelText: ar ? 'اكتب مشكلتك أو اقتراحك' : 'Message')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'إرسال' : 'Send')),
        ],
      ),
    );
    if (ok != true || subjC.text.trim().isEmpty || bodyC.text.trim().isEmpty) return;

    final c = SupabaseService.client;
    if (c == null) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ar ? 'لا يوجد اتصال بالسيرفر حالياً' : 'Offline')));
      return;
    }
    final name = (await LocalDb.getKv(widget.role == 'student' ? 'stu_name' : 'prof_name')) ?? '';
    try {
      await c.rpc('support_send', params: {
        'p_anon_id': _anonId,
        'p_role': widget.role == 'student' ? 'student' : 'doctor',
        'p_name': name,
        'p_contact': contactC.text.trim(),
        'p_subject': subjC.text.trim(),
        'p_body': bodyC.text.trim(),
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ar ? 'تم إرسال رسالتك لفريق سجّل ✓' : 'Support ticket sent ✓')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ar ? 'تعذّر الإرسال — تأكد من الإنترنت وجرب تاني' : 'Could not send — check internet')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(title: Text(ar ? 'الدعم الفني' : 'Support')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newTicket,
        backgroundColor: SajjilTheme.emeraldDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.support_agent_rounded),
        label: Text(ar ? 'تذكرة جديدة' : 'New Ticket'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _tickets.isEmpty
              ? Center(child: Text(ar ? 'مفيش رسائل دعم لسه — اضغط "تذكرة جديدة" لأي مساعدة.' : 'No support tickets yet.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _tickets.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final t = _tickets[i];
                    final status = '${t['status'] ?? 'open'}';
                    final msgs = (t['messages'] as List?) ?? [];
                    final badgeColor = status == 'answered'
                        ? SajjilTheme.emerald
                        : (status == 'closed' ? Colors.grey : SajjilTheme.amber);
                    return Card(
                      child: ExpansionTile(
                        title: Text('${t['subject'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text(
                          status == 'answered'
                              ? (ar ? 'تم الرد ✓' : 'Answered')
                              : (status == 'closed' ? (ar ? 'مغلقة' : 'Closed') : (ar ? 'قيد المراجعة' : 'Open')),
                          style: TextStyle(color: badgeColor, fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                        children: msgs.map((m) {
                          final mm = Map<String, dynamic>.from(m as Map);
                          final isStaff = mm['is_staff'] == true;
                          return Container(
                            width: double.infinity,
                            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: (isStaff ? SajjilTheme.emerald : Colors.blueGrey).withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isStaff ? (ar ? 'فريق سجّل' : 'Sajjil Team') : (ar ? 'أنت' : 'You'),
                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: isStaff ? SajjilTheme.emerald : Colors.white70),
                                ),
                                const SizedBox(height: 3),
                                Text('${mm['body'] ?? ''}'),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    );
                  },
                ),
    );
  }
}
