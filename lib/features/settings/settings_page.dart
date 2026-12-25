import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/ad_service.dart';
import '../../services/ble_service.dart';
import '../../services/offline_sync_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/floating_ai_orb.dart';
import '../professor/backup_page.dart';
import '../shared/account_page.dart';
import '../shared/support_page.dart';

class SettingsPage extends StatefulWidget {
  final VoidCallback onSwitchRole;
  const SettingsPage({super.key, required this.onSwitchRole});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String _deviceId = '...';
  bool _sigV2 = BleService.sigV2Enabled;
  bool _dataSaver = AdService.dataSaver;
  int _pendingProofs = 0;
  int _unsyncedLectures = 0;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _refreshSyncStats();
    LocalDb.getOrCreateDeviceId().then((id) {
      if (mounted) setState(() => _deviceId = id);
    });
    LocalDb.getKv('sig_v2').then((v) {
      if (v != null && mounted) {
        setState(() {
          _sigV2 = v == '1';
          BleService.sigV2Enabled = _sigV2;
        });
      }
    });
    LocalDb.getKv('data_saver').then((v) {
      if (v != null && mounted) {
        setState(() {
          _dataSaver = v == '1';
          AdService.dataSaver = _dataSaver;
        });
      }
    });
  }

  Future<void> _refreshSyncStats() async {
    try {
      final p = await OfflineSyncService.pendingProofCount();
      final d = await OfflineSyncService.unsyncedDoctorSessionCount();
      if (mounted) {
        setState(() {
          _pendingProofs = p;
          _unsyncedLectures = d;
        });
      }
    } catch (_) {}
  }

  Future<void> _runManualSync() async {
    final ar = appLang.value == 'ar';
    setState(() => _syncing = true);
    try {
      final p = await OfflineSyncService.flushStudentProofs();
      final d = await OfflineSyncService.flushDoctorOfflineSessions();
      await _refreshSyncStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ar
                  ? 'تمت المزامنة (إثباتات مؤكدة: $p • محاضرات متطابقة: $d)'
                  : 'Sync done (proofs: $p • matched: $d)',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _setLang(String code) async {
    appLang.value = code;
    await LocalDb.setKv('lang', code);
    if (mounted) setState(() {});
  }

  Future<void> _setTheme(ThemeMode mode) async {
    appThemeMode.value = mode;
    final val = mode == ThemeMode.light ? 'light' : (mode == ThemeMode.dark ? 'dark' : 'system');
    await LocalDb.setKv('theme', val);
    if (mounted) setState(() {});
  }

  Future<void> _setSigV2(bool v) async {
    setState(() {
      _sigV2 = v;
      BleService.sigV2Enabled = v;
    });
    await LocalDb.setKv('sig_v2', v ? '1' : '0');
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final tag = _deviceId == '...' ? '...' : SajjilSecurity.shortDeviceTag(_deviceId);
    return Scaffold(
      appBar: AppBar(title: Text(tr('settings'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('language'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'ar', label: Text('العربية')),
                      ButtonSegment(value: 'en', label: Text('English')),
                    ],
                    selected: {appLang.value},
                    onSelectionChanged: (s) => _setLang(s.first),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('theme'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 12),
                  SegmentedButton<ThemeMode>(
                    segments: [
                      ButtonSegment(value: ThemeMode.system, label: Text(tr('theme_system'))),
                      ButtonSegment(value: ThemeMode.light, label: Text(tr('theme_light'))),
                      ButtonSegment(value: ThemeMode.dark, label: Text(tr('theme_dark'))),
                    ],
                    selected: {appThemeMode.value},
                    onSelectionChanged: (s) => _setTheme(s.first),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: SwitchListTile(
              secondary: const Icon(Icons.auto_awesome_rounded, color: SajjilTheme.cobaltSky),
              title: Text(ar ? 'كرة المساعد الذكي العائمة' : 'Floating AI Orb'),
              subtitle: Text(
                ar
                    ? 'بتظهر على جنب الشاشة في كل الواجهات وتقدر تسحبها لأي مكان.'
                    : 'Draggable assistant bubble shown across doctor screens.',
              ),
              value: aiOrbEnabled.value,
              onChanged: (v) async {
                setState(() => aiOrbEnabled.value = v);
                await LocalDb.setKv('ai_orb_enabled', v ? '1' : '0');
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: SwitchListTile(
              secondary: const Icon(Icons.data_saver_on_rounded, color: SajjilTheme.emerald),
              title: Text(ar ? 'توفير الباقة (للإنترنت المحدود)' : 'Data Saver Mode'),
              subtitle: Text(
                ar
                    ? 'على Wi-Fi: مفتوح. على باقة الموبايل: حد أقصى 10 MB يوميًا للإعلانات (وحجب الفيديو عند التفعيل). الحضور أقل من 50 KB.'
                    : 'Wi-Fi: open. Mobile Data: 10 MB/day media cap (videos skipped when ON). Attendance < 50 KB.',
              ),
              value: _dataSaver,
              onChanged: (v) async {
                setState(() {
                  _dataSaver = v;
                  AdService.dataSaver = v;
                });
                await LocalDb.setKv('data_saver', v ? '1' : '0');
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: SwitchListTile(
              secondary: const Icon(Icons.phone_iphone_rounded, color: SajjilTheme.emerald),
              title: Text(ar ? 'استقبال إشارات الآيفون (SigV2)' : 'Receive iPhone signals (SigV2)'),
              subtitle: Text(
                ar
                    ? 'شغّلها لو فيه طلاب أو دكتور بآيفون (إشارة 128-bit UUID بـ CRC8). بتزود استهلاك البطارية شوية.'
                    : 'Enable when iPhone users broadcast in the hall (128-bit UUID + CRC8).',
              ),
              value: _sigV2,
              onChanged: _setSigV2,
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.backup_rounded, color: SajjilTheme.emerald),
              title: Text(ar ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore'),
              subtitle: Text(ar ? 'حفظ أو استعادة بياناتك من السحابة أو ملف مضغوط (Google Drive)' : 'Cloud or compressed file backup/restore'),
              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const BackupPage()),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: Icon(
                SupabaseService.isReady ? Icons.cloud_done_rounded : Icons.cloud_outlined,
                color: SupabaseService.isReady ? SajjilTheme.emerald : SajjilTheme.amber,
              ),
              title: Text(ar ? 'الحساب والسحابة (Sajjil)' : 'Account & Cloud'),
              subtitle: Text(
                SupabaseService.currentUser?.email ??
                    (ar ? 'متصل بسيرفر Sajjil المستقل — اضغط للدخول' : 'Connected to Sajjil — tap to sign in'),
              ),
              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => AccountPage(
                    onSwitchRole: () {
                      Navigator.of(context).popUntil((r) => r.isFirst);
                      widget.onSwitchRole();
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.support_agent_rounded, color: SajjilTheme.amber),
              title: Text(ar ? 'الدعم الفني' : 'Support'),
              subtitle: Text(ar ? 'تواصل مع فريق سجّل لأي مشكلة أو اقتراح' : 'Message the Sajjil team'),
              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SupportPage(role: 'user')),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.swap_horiz_rounded, color: SajjilTheme.emeraldDark),
              title: Text(tr('switch_role')),
              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
              onTap: () {
                Navigator.of(context).pop();
                widget.onSwitchRole();
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: Icon(
                (_pendingProofs + _unsyncedLectures) == 0 ? Icons.verified_rounded : Icons.sync_problem_rounded,
                color: (_pendingProofs + _unsyncedLectures) == 0 ? SajjilTheme.emerald : SajjilTheme.amber,
              ),
              title: Text(ar ? 'حالة المزامنة والأوفلاين' : 'Offline Sync Status'),
              subtitle: Text(
                ar
                    ? 'إثباتات معلّقة: $_pendingProofs • محاضرات غير متزامنة: $_unsyncedLectures'
                    : 'Pending proofs: $_pendingProofs • Unsynced lectures: $_unsyncedLectures',
              ),
              trailing: FilledButton.tonal(
                onPressed: _syncing ? null : _runManualSync,
                child: Text(_syncing ? '...' : (ar ? 'مزامنة' : 'Sync')),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.phonelink_lock_rounded, color: SajjilTheme.cobaltSky),
              title: Text(ar ? 'بصمة حماية الجهاز (ليست رقمك الجامعي)' : 'Device Security Tag (not Student ID)'),
              subtitle: Text(
                ar
                    ? 'الكود: $tag\nيُستخدم داخليًا فقط لمنع تسجيل الحضور نيابةً عن زميل.'
                    : 'Tag: $tag\nUsed internally to prevent proxy check-ins.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
