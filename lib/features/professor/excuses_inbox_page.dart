import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../services/supabase_service.dart';

/// Doctor Excuses Inbox (Official university categories):
///   Filters: الكل / معلّق / مقبول / مرفوض
///   Supports one-tap Approve / Reject with optional doctor reply!
class ExcusesInboxPage extends StatefulWidget {
  const ExcusesInboxPage({super.key});

  @override
  State<ExcusesInboxPage> createState() => _ExcusesInboxPageState();
}

class _ExcusesInboxPageState extends State<ExcusesInboxPage> {
  String _filter = 'pending';
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final c = SupabaseService.client;
    final list = <Map<String, dynamic>>[];
    if (c != null && SupabaseService.isSignedIn) {
      try {
        var q = c.from('excuses').select('id,student_id,student_name,excuse_type,details,status,reply,created_at');
        if (_filter != 'all') q = q.eq('status', _filter);
        final res = await q.order('created_at', ascending: false);
        for (final r in (res as List)) {
          list.add(Map<String, dynamic>.from(r as Map));
        }
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _rows = list;
        _loading = false;
      });
    }
  }

  String _excuseTitle(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    final normalized = clean == 'sudden_birth' ? 'family_emergency' : clean;
    final key = normalized.startsWith('ex_') ? normalized : 'ex_$normalized';
    final label = tr(key);
    final docKey = 'exd_${key.replaceFirst('ex_', '')}';
    final doc = tr(docKey);
    if (label == key) return clean;
    return doc != docKey ? '$label ($doc)' : label;
  }

  Future<void> _decide(String id, String newStatus) async {
    final ar = appLang.value == 'ar';
    final replyC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(newStatus == 'approved' ? (ar ? 'قبول العذر' : 'Approve excuse') : (ar ? 'رفض العذر' : 'Reject excuse')),
        content: TextField(controller: replyC, decoration: InputDecoration(labelText: ar ? 'رد للطالب (اختياري)' : 'Reply (optional)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: newStatus == 'approved' ? SajjilTheme.emeraldDark : SajjilTheme.crimson),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('confirm')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final c = SupabaseService.client;
    if (c == null) return;
    await c.from('excuses').update({'status': newStatus, 'reply': replyC.text.trim()}).eq('id', id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(title: Text(tr('excuses'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'pending', label: Text(ar ? 'معلّق' : 'Pending')),
                ButtonSegment(value: 'approved', label: Text(ar ? 'مقبول' : 'Approved')),
                ButtonSegment(value: 'rejected', label: Text(ar ? 'مرفوض' : 'Rejected')),
                ButtonSegment(value: 'all', label: Text(ar ? 'الكل' : 'All')),
              ],
              selected: {_filter},
              showSelectedIcon: false,
              onSelectionChanged: (s) {
                setState(() => _filter = s.first);
                _load();
              },
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : !SupabaseService.isSignedIn
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            ar ? 'سجّل دخول من الإعدادات ← الحساب والسحابة عشان تشوف أعذار الطلاب المربوطة بـ Supabase.' : 'Sign in from Settings to view synced excuses.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : _rows.isEmpty
                        ? Center(child: Text(ar ? 'لا توجد أعذار في هذا التصنيف' : 'No excuses here'))
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _rows.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 10),
                              itemBuilder: (_, i) {
                                final r = _rows[i];
                                final status = '${r['status']}';
                                final reply = '${r['reply'] ?? ''}'.trim();
                                final chipColor = status == 'approved'
                                    ? SajjilTheme.emerald
                                    : (status == 'rejected' ? SajjilTheme.crimson : SajjilTheme.amber);
                                final chipLabel = status == 'approved'
                                    ? (ar ? 'مقبول' : 'Approved')
                                    : (status == 'rejected' ? (ar ? 'مرفوض' : 'Rejected') : (ar ? 'معلّق' : 'Pending'));
                                return Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${r['student_name']?.toString().isNotEmpty == true ? r['student_name'] : r['student_id']} (${r['student_id']})',
                                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                              ),
                                            ),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: chipColor.withValues(alpha: 0.16),
                                                borderRadius: BorderRadius.circular(99),
                                              ),
                                              child: Text(chipLabel, style: TextStyle(color: chipColor, fontSize: 11, fontWeight: FontWeight.w800)),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _excuseTitle('${r['excuse_type'] ?? ''}'),
                                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: SajjilTheme.cobaltSky),
                                        ),
                                        if ('${r['details'] ?? ''}'.trim().isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text('${r['details']}'),
                                        ],
                                        if (reply.isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Text(
                                            '${ar ? "ردك:" : "Your reply:"} $reply',
                                            style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant, fontStyle: FontStyle.italic),
                                          ),
                                        ],
                                        if (status == 'pending') ...[
                                          const SizedBox(height: 10),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: FilledButton.icon(
                                                  style: FilledButton.styleFrom(backgroundColor: SajjilTheme.emeraldDark),
                                                  onPressed: () => _decide('${r['id']}', 'approved'),
                                                  icon: const Icon(Icons.check_rounded, size: 18),
                                                  label: Text(ar ? 'قبول' : 'Approve'),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: OutlinedButton.icon(
                                                  style: OutlinedButton.styleFrom(foregroundColor: SajjilTheme.crimson),
                                                  onPressed: () => _decide('${r['id']}', 'rejected'),
                                                  icon: const Icon(Icons.close_rounded, size: 18),
                                                  label: Text(ar ? 'رفض' : 'Reject'),
                                                ),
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
          ),
        ],
      ),
    );
  }
}
