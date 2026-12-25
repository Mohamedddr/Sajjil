import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/catalog_service.dart';
import '../../services/supabase_service.dart';
import '../professor/backup_page.dart';
import '../shared/account_page.dart';

/// Unified University Life Profile page — now synced with live Sajjil Supabase profiles!
class ProfilePage extends StatefulWidget {
  final String role;
  final VoidCallback onSwitchRole;

  const ProfilePage({super.key, required this.role, required this.onSwitchRole});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String _name = '';
  String _email = '';
  String _plan = 'free';
  String _academicId = '';
  String _university = '';
  String _faculty = '';
  String _deviceTag = '----';
  int _countA = 0;
  int _countB = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final localName = widget.role == 'student'
        ? (await LocalDb.getKv('stu_name') ?? '')
        : (await LocalDb.getKv('prof_name') ?? '');
    final aid = await LocalDb.getKv('stu_id') ?? '';
    final uni = await LocalDb.getKv('prof_uni') ?? '';
    final fac = await LocalDb.getKv('prof_fac') ?? '';
    final dev = await LocalDb.getOrCreateDeviceId();

    String email = SupabaseService.currentUser?.email ?? '';
    String plan = 'free';
    String finalName = localName;
    String finalAid = aid;

    if (SupabaseService.isSignedIn) {
      final p = await SupabaseService.fetchMyProfile();
      if (p != null) {
        if ('${p['full_name'] ?? ''}'.isNotEmpty) finalName = '${p['full_name']}';
        if ('${p['academic_id'] ?? ''}'.isNotEmpty) finalAid = '${p['academic_id']}';
        plan = '${p['plan'] ?? 'free'}';
      }
    }

    int a = 0;
    int b = 0;
    if (widget.role == 'student') {
      a = (await LocalDb.getStudentHistory()).length;
      b = (await LocalDb.getExcuses()).length;
    } else {
      a = (await LocalDb.getUniversities()).length;
      b = (await LocalDbSignalV2.getProofQueue()).length;
    }

    if (mounted) {
      setState(() {
        _name = finalName;
        _email = email;
        _plan = plan;
        _academicId = finalAid;
        _university = uni;
        _faculty = fac;
        _deviceTag = SajjilSecurity.shortDeviceTag(dev);
        _countA = a;
        _countB = b;
      });
    }
  }

  String _roleLabel() {
    if (widget.role == 'assistant') return appLang.value == 'ar' ? 'معيد / TA' : 'Teaching Assistant';
    if (widget.role == 'student') return tr('role_student');
    return tr('role_prof');
  }

  Future<void> _editMeta() async {
    final ar = appLang.value == 'ar';
    final catalog = await CatalogService.load();
    if (!mounted) return;
    final nCtrl = TextEditingController(text: _name);
    final uCtrl = TextEditingController(text: _university);
    final fCtrl = TextEditingController(text: _faculty);
    CatalogUniversity? pickedUni = catalog.where((u) => u.nameAr == _university || u.nameEn == _university).firstOrNull;
    String? pickedFac = _faculty.isNotEmpty ? _faculty : null;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final facOptions = pickedUni?.faculties ?? (catalog.isNotEmpty ? catalog.first.faculties : const <CatalogFaculty>[]);
          final facLabels = facOptions.map((f) => f.label(ar)).toList();
          final curFacValue = (pickedFac != null && facLabels.contains(pickedFac)) ? pickedFac : null;
          return AlertDialog(
            scrollable: true,
            title: Text(ar ? 'تعديل بياناتي' : 'Edit Profile'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(controller: nCtrl, decoration: InputDecoration(labelText: tr('name'))),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: pickedUni?.id,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: ar ? 'اختر الجامعة (اختياري)' : 'Pick university (optional)'),
                  items: catalog
                      .map((u) => DropdownMenuItem(value: u.id, child: Text(u.label(ar), overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (id) => setD(() {
                    pickedUni = catalog.where((u) => u.id == id).firstOrNull;
                    if (pickedUni != null) uCtrl.text = pickedUni!.label(ar);
                    pickedFac = null;
                  }),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: uCtrl,
                  decoration: InputDecoration(labelText: ar ? 'أو اكتب اسم الجامعة يدويًا' : 'Or type university name'),
                ),
                const SizedBox(height: 10),
                if (facLabels.isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    initialValue: curFacValue,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: ar ? 'اختر الكلية' : 'Pick faculty'),
                    items: facLabels
                        .map((lbl) => DropdownMenuItem(value: lbl, child: Text(lbl, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (val) => setD(() {
                      pickedFac = val;
                      if (val != null) fCtrl.text = val;
                    }),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(controller: fCtrl, decoration: InputDecoration(labelText: ar ? 'الكلية / القسم' : 'Faculty / Department')),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    final cleanName = nCtrl.text.trim();
    if (cleanName.isNotEmpty) {
      await LocalDb.setKv(widget.role == 'student' ? 'stu_name' : 'prof_name', cleanName);
      if (SupabaseService.isSignedIn) {
        await SupabaseService.updateMyProfile(fullName: cleanName, deviceTag: _deviceTag);
      }
    }
    await LocalDb.setKv('prof_uni', uCtrl.text.trim());
    await LocalDb.setKv('prof_fac', fCtrl.text.trim());
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final isAr = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(title: Text(isAr ? 'البروفايل الجامعي' : 'University Profile')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 36,
                    backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                    child: const Icon(Icons.person_rounded, size: 40, color: SajjilTheme.emerald),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _name.isEmpty ? (isAr ? 'مستخدم سجّل' : 'Sajjil User') : _name,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  if (_email.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(_email, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.verified_rounded, size: 16, color: SajjilTheme.emerald),
                        label: Text(_roleLabel(), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      Chip(
                        label: Text('Plan: ${_plan.toUpperCase()}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      Chip(
                        avatar: const Icon(Icons.phonelink_lock_rounded, size: 16),
                        label: Text(isAr ? 'بصمة الحماية: $_deviceTag' : 'Security Tag: $_deviceTag'),
                      ),
                    ],
                  ),
                  if (_academicId.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text('${tr('student_id')}: $_academicId'),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    [_university, _faculty].where((e) => e.isNotEmpty).join(' • ').isEmpty
                        ? (isAr ? 'اضغط تعديل لتحديد الجامعة والكلية' : 'Tap edit to set university & faculty')
                        : [_university, _faculty].where((e) => e.isNotEmpty).join(' • '),
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _editMeta,
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    label: Text(isAr ? 'تعديل البيانات' : 'Edit Profile'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Text('$_countA', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                        Text(widget.role == 'student' ? tr('history') : tr('universities')),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Text('$_countB', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                        Text(widget.role == 'student' ? tr('excuses') : (isAr ? 'إثباتات' : 'Proofs')),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (widget.role != 'student') ...[
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.backup_rounded, color: SajjilTheme.emerald),
                title: Text(isAr ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore'),
                subtitle: Text(isAr ? 'حفظ واسترجاع بياناتك من السحابة أو Google Drive' : 'Save & restore cloud or file backups'),
                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupPage()));
                  await _load();
                },
              ),
            ),
          ],
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                SupabaseService.isSignedIn ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                color: SupabaseService.isSignedIn ? SajjilTheme.emerald : SajjilTheme.amber,
              ),
              title: Text(isAr ? 'حساب السحابة (Supabase)' : 'Cloud Account'),
              subtitle: Text(SupabaseService.isSignedIn ? _email : (isAr ? 'اضغط لتسجيل الدخول أو إنشاء حساب' : 'Tap to sign in')),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountPage()));
                await _load();
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: const Icon(Icons.swap_horiz_rounded, color: SajjilTheme.emerald),
              title: Text(tr('switch_role')),
              onTap: () {
                Navigator.of(context).pop();
                widget.onSwitchRole();
              },
            ),
          ),
        ],
      ),
    );
  }
}
