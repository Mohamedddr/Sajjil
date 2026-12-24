import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../services/supabase_service.dart';

/// Full Bonus & Minus Management Page — NOW FULLY SYNCED WITH SAJJIL SUPABASE!
/// Every add, bulk add, and delete updates BOTH local SQLite AND `public.adjustments`!
class BonusPage extends StatefulWidget {
  final Subject subject;
  const BonusPage({super.key, required this.subject});

  @override
  State<BonusPage> createState() => _BonusPageState();
}

class _BonusPageState extends State<BonusPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  List<StudentRecord> _students = [];
  Map<String, int> _totals = {};
  List<AdjustmentEntry> _history = [];
  String _search = '';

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
    final totals = await LocalDb.getAdjustmentTotals(widget.subject.id);
    final rows = await LocalDb.db.query(
      'adjustments',
      where: 'subject_id = ? AND deleted = 0',
      whereArgs: [widget.subject.id],
      orderBy: 'created_at DESC',
    );
    if (mounted) {
      setState(() {
        _students = students;
        _totals = totals;
        _history = rows.map(AdjustmentEntry.fromMap).toList();
      });
    }
  }

  String _studentName(String sid) {
    final hit = _students.where((s) => s.studentId == sid).firstOrNull;
    return hit?.name ?? sid;
  }

  Future<void> _openAdjustDialog({StudentRecord? student, bool bulk = false}) async {
    final ar = appLang.value == 'ar';
    int pts = 1;
    final ptsCtrl = TextEditingController(text: '1');
    final rsnCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            bulk
                ? (ar ? 'بونص / خصم جماعي (${_students.length})' : 'Bulk adjust (${_students.length})')
                : '${tr('bonus')} • ${student!.name}',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [-5, -2, -1, 1, 2, 5].map((v) {
                  final sel = pts == v;
                  final c = v > 0 ? SajjilTheme.emerald : SajjilTheme.crimson;
                  return ChoiceChip(
                    label: Text(v > 0 ? '+$v' : '$v', style: TextStyle(fontWeight: FontWeight.w800, color: sel ? Colors.white : c)),
                    selected: sel,
                    selectedColor: c,
                    onSelected: (_) => setD(() {
                      pts = v;
                      ptsCtrl.text = v.toString();
                    }),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ptsCtrl,
                keyboardType: const TextInputType.numberWithOptions(signed: true),
                decoration: InputDecoration(labelText: tr('bonus_hint')),
                onChanged: (v) => pts = int.tryParse(normalizeDigits(v).trim()) ?? pts,
              ),
              const SizedBox(height: 10),
              TextField(controller: rsnCtrl, decoration: InputDecoration(labelText: tr('reason'))),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: pts >= 0 ? SajjilTheme.emeraldDark : SajjilTheme.crimson),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('save')),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final cleanPts = int.tryParse(normalizeDigits(ptsCtrl.text).trim()) ?? 0;
    if (cleanPts == 0) return;

    final targets = bulk ? _students : (student != null ? [student] : <StudentRecord>[]);
    final reasonText = rsnCtrl.text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final batchItems = <Map<String, dynamic>>[];
    final batch = LocalDb.db.batch();
    for (final st in targets) {
      final newId = LocalDb.newId();
      batch.insert('adjustments', {
        'id': newId,
        'subject_id': widget.subject.id,
        'student_id': st.studentId,
        'points': cleanPts,
        'reason': reasonText,
        'created_at': now,
        'updated_at': now,
        'deleted': 0,
      });
      batchItems.add({
        'id': newId,
        'student_id': st.studentId,
        'points': cleanPts,
        'reason': reasonText,
      });
    }
    await batch.commit(noResult: true);

    int synced = 0;
    if (SupabaseService.isSignedIn && batchItems.isNotEmpty) {
      synced = await SupabaseService.pushAdjustmentsBulk(
        subjectId: widget.subject.id,
        subjectName: widget.subject.name,
        subjectCode: widget.subject.code,
        items: batchItems,
      );
    }

    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ar
                ? 'تم حفظ ${cleanPts > 0 ? "+$cleanPts" : "$cleanPts"} نقطة لـ ${targets.length} طالب${SupabaseService.isSignedIn ? " (اترفعت على السيرفر: $synced ✓)" : " (محلي)"}'
                : 'Saved $cleanPts pts for ${targets.length} student(s)',
          ),
        ),
      );
    }
  }

  Future<void> _deleteAdjustment(AdjustmentEntry e) async {
    await LocalDb.db.update(
      'adjustments',
      {'deleted': 1, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [e.id],
    );
    if (SupabaseService.isSignedIn) {
      await SupabaseService.deleteAdjustmentRemote(e.id);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final q = _search.toLowerCase();
    final filtered = _students
        .where((s) => q.isEmpty || s.name.toLowerCase().contains(q) || s.studentId.contains(q))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('${ar ? "البونص والماينص" : "Bonus / Minus"} • ${widget.subject.code}'),
        actions: [
          IconButton(
            tooltip: ar ? 'تطبيق جماعي' : 'Bulk adjust',
            onPressed: _students.isEmpty ? null : () => _openAdjustDialog(bulk: true),
            icon: const Icon(Icons.group_add_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: SajjilTheme.emerald,
          unselectedLabelColor: Colors.white70,
          indicatorColor: SajjilTheme.emerald,
          tabs: [
            Tab(text: '${tr('students')} (${_students.length})'),
            Tab(text: '${ar ? "السجل" : "Log"} (${_history.length})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: ar ? 'ابحث بالاسم أو الرقم' : 'Search name or ID',
                  ),
                  onChanged: (v) => setState(() => _search = v.trim()),
                ),
              ),
              Expanded(
                child: filtered.isEmpty
                    ? Center(child: Text(tr('no_students')))
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final st = filtered[i];
                          final total = _totals[st.studentId] ?? 0;
                          final c = total > 0 ? SajjilTheme.emerald : (total < 0 ? SajjilTheme.crimson : Colors.grey);
                          return Card(
                            child: ListTile(
                              title: Text(st.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(st.studentId),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
                                    child: Text(total > 0 ? '+$total' : '$total', style: TextStyle(color: c, fontWeight: FontWeight.w900)),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline_rounded, color: SajjilTheme.emerald),
                                    onPressed: () => _openAdjustDialog(student: st),
                                  ),
                                ],
                              ),
                              onTap: () => _openAdjustDialog(student: st),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
          _history.isEmpty
              ? Center(child: Text(ar ? 'لا توجد حركات بعد' : 'No adjustments yet'))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _history.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final e = _history[i];
                    final c = e.points >= 0 ? SajjilTheme.emerald : SajjilTheme.crimson;
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: c.withValues(alpha: 0.16),
                          child: Text(e.points > 0 ? '+${e.points}' : '${e.points}', style: TextStyle(color: c, fontWeight: FontWeight.w900, fontSize: 13)),
                        ),
                        title: Text(_studentName(e.studentId), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${e.reason.isEmpty ? "—" : e.reason} • ${fmtDateTime(e.createdAt)}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson),
                          onPressed: () => _deleteAdjustment(e),
                        ),
                      ),
                    );
                  },
                ),
        ],
      ),
    );
  }
}
