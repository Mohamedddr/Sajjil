import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../services/backup_service.dart';
import '../../services/supabase_service.dart';
import '../shared/account_page.dart';

/// Crystal-clear Doctor Backup & Restore Center:
///   - Shows EXACT real compressed size (usually KB, NOT MB!)
///   - 1-tap Save to Cloud (`public.archives`, keeps latest 5 per doctor)
///   - 1-tap Export tiny `.json.gz` file to Phone / Google Drive
///   - 1-tap Restore from Cloud Snapshot OR from local file / Admin export
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _busy = false;
  int _estBytes = 0;
  List<Map<String, dynamic>> _cloudBackups = [];
  String? _statusMsg;
  bool _statusErr = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final est = await BackupService.estimateCompressedBytes();
    final cloud = SupabaseService.isSignedIn ? await SupabaseService.listDoctorCloudBackups() : <Map<String, dynamic>>[];
    if (mounted) {
      setState(() {
        _estBytes = est;
        _cloudBackups = cloud;
      });
    }
  }

  Future<void> _run(Future<BackupResult> Function() fn) async {
    setState(() {
      _busy = true;
      _statusMsg = null;
      _statusErr = false;
    });
    try {
      final res = await fn();
      if (!mounted) return;
      setState(() {
        _statusMsg = res.message;
        _statusErr = !res.ok;
      });
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndRestoreCloud(Map<String, dynamic> row) async {
    final ar = appLang.value == 'ar';
    final label = '${row['label'] ?? 'Backup'}';
    final bytes = (row['bytes'] as num?)?.toInt() ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'استعادة هذه النسخة؟' : 'Restore this backup?'),
        content: Text(
          ar
              ? 'هيتم دمج بيانات «$label» (${BackupService.formatBytes(bytes)}) مع بيانات جهازك بدون ما نمسح حاجة مش موجودة في النسخة.'
              : 'Merge "$label" (${BackupService.formatBytes(bytes)}) into this device?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'استعادة الآن' : 'Restore')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() => BackupService.restoreFromCloud('${row['id']}', ar: ar));
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final signedIn = SupabaseService.isSignedIn;

    return Scaffold(
      appBar: AppBar(title: Text(ar ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Live Size Banner
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: SajjilTheme.emerald.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: SajjilTheme.emerald.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.inventory_2_rounded, color: SajjilTheme.emerald, size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ar
                              ? 'حجم بياناتك الفعلي (مضغوط): ${BackupService.formatBytes(_estBytes)}'
                              : 'Estimated compressed size: ${BackupService.formatBytes(_estBytes)}',
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5, color: SajjilTheme.emerald),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          ar
                              ? 'بتشمل الجامعات، المواد، السكاشن، الطلاب، المحاضرات، الحضور، والبونص. خفيفة جدًا ومبتستهلكش الباقة!'
                              : 'Includes universities, subjects, sections, students, lectures, attendance & bonus.',
                          style: const TextStyle(fontSize: 11.8, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            if (_statusMsg != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: (_statusErr ? SajjilTheme.crimson : SajjilTheme.emerald).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _statusErr ? SajjilTheme.crimson : SajjilTheme.emerald),
                ),
                child: Text(
                  _statusMsg!,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: _statusErr ? SajjilTheme.crimson : SajjilTheme.emerald,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),
            Text(ar ? 'أولًا: نسخة ملف على موبايلك / Google Drive' : '1. Local File / Google Drive',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: SajjilTheme.emeraldDark, foregroundColor: Colors.white),
                        onPressed: _busy ? null : () => _run(() => BackupService.exportToFile(ar: ar)),
                        icon: const Icon(Icons.download_rounded, size: 19),
                        label: Text(ar ? 'حفظ ملف نسخة' : 'Export File'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : () => _run(() => BackupService.restoreFromFile(ar: ar)),
                        icon: const Icon(Icons.upload_file_rounded, size: 19),
                        label: Text(ar ? 'استعادة من ملف' : 'Restore File'),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(ar ? 'ثانيًا: النسخ السحابية (آخر 5 نسخ)' : '2. Cloud Backups (latest 5)',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                if (signedIn)
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _run(() => BackupService.saveToCloud(ar: ar)),
                    icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                    label: Text(ar ? 'نسخ الآن' : 'Backup Now'),
                  ),
              ],
            ),
            const SizedBox(height: 8),

            if (!signedIn)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cloud_off_rounded, color: SajjilTheme.amber),
                  title: Text(ar ? 'سجّل دخول لتفعيل النسخ السحابي' : 'Sign in for cloud backups'),
                  subtitle: Text(ar ? 'تقدر لسه تحفظ وتستعيد ملفات على موبايلك أو Google Drive أوفلاين.' : 'Local file backup works offline.'),
                  trailing: FilledButton.tonal(
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountPage()));
                      await _load();
                    },
                    child: Text(ar ? 'دخول' : 'Sign In'),
                  ),
                ),
              )
            else if (_cloudBackups.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    ar ? 'مفيش نسخ سحابية محفوظة لسه — اضغط «نسخ الآن» فوق.' : 'No cloud backups yet.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              ..._cloudBackups.map((row) {
                final id = '${row['id']}';
                final label = '${row['label'] ?? 'Backup'}';
                final bytes = (row['bytes'] as num?)?.toInt() ?? 0;
                final created = '${row['created_at'] ?? ''}'.replaceAll('T', ' ');
                final shortDate = created.length >= 16 ? created.substring(0, 16) : created;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0x2238BDF8),
                        child: Icon(Icons.cloud_done_rounded, color: SajjilTheme.cobaltSky),
                      ),
                      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                      subtitle: Text('$shortDate • ${BackupService.formatBytes(bytes)}', style: const TextStyle(fontSize: 11.5)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton.tonal(
                            onPressed: _busy ? null : () => _confirmAndRestoreCloud(row),
                            child: Text(ar ? 'استعادة' : 'Restore', style: const TextStyle(fontSize: 12)),
                          ),
                          IconButton(
                            tooltip: tr('delete'),
                            icon: const Icon(Icons.delete_outline_rounded, color: SajjilTheme.crimson, size: 20),
                            onPressed: _busy
                                ? null
                                : () async {
                                    await SupabaseService.deleteDoctorCloudBackup(id);
                                    await _load();
                                  },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),

            if (_busy) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
            ],
          ],
        ),
      ),
    );
  }
}
