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

  Widget _sectionHeader(BuildContext context, IconData icon, String title, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
      child: Row(
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 7),
          Text(
            title,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: color, letterSpacing: 0.2),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final tag = _deviceId == '...' ? '...' : SajjilSecurity.shortDeviceTag(_deviceId);
    final pendingAll = _pendingProofs + _unsyncedLectures;
    return Scaffold(
      appBar: AppBar(title: Text(tr('settings'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
        children: [
          // 1. APPEARANCE & ASSISTANT (compact grouped card)
          _sectionHeader(context, Icons.palette_outlined, ar ? 'المظهر والمساعد الذكي' : 'Appearance & Assistant', SajjilTheme.cobaltSky),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.translate_rounded, size: 18, color: SajjilTheme.cobaltSky),
                          const SizedBox(width: 8),
                          Text(tr('language'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                          const Spacer(),
                          SegmentedButton<String>(
                            style: const ButtonStyle(visualDensity: VisualDensity.compact),
                            segments: const [
                              ButtonSegment(value: 'ar', label: Text('العربية')),
                              ButtonSegment(value: 'en', label: Text('English')),
                            ],
                            selected: {appLang.value},
                            onSelectionChanged: (s) => _setLang(s.first),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(tr('theme'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      const SizedBox(height: 8),
                      SegmentedButton<ThemeMode>(
                        style: const ButtonStyle(visualDensity: VisualDensity.compact),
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
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.auto_awesome_rounded, color: SajjilTheme.cobaltSky),
                  title: Text(ar ? 'كرة Prof العائمة' : 'Floating AI Orb', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    ar ? 'تظهر في واجهات الدكتور وتُحرك بالسحب.' : 'Draggable assistant bubble.',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: aiOrbEnabled.value,
                  onChanged: (v) async {
                    setState(() => aiOrbEnabled.value = v);
                    await LocalDb.setKv('ai_orb_enabled', v ? '1' : '0');
                  },
                ),
              ],
            ),
          ),

          // 2. CONNECTIVITY, SIGNAL & SYNC (compact grouped card)
          _sectionHeader(context, Icons.cell_tower_rounded, ar ? 'الباقة والإشارة والمزامنة' : 'Data, Signal & Sync', SajjilTheme.emerald),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.data_saver_on_rounded, color: SajjilTheme.emerald),
                  title: Text(ar ? 'توفير الباقة' : 'Data Saver Mode', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    ar
                        ? 'حد 10 MB/يوم للوسائط على الموبايل (Wi-Fi مفتوح).'
                        : '10 MB/day media cap on cellular (Wi-Fi unlimited).',
                    style: const TextStyle(fontSize: 12),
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
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.phone_iphone_rounded, color: SajjilTheme.emerald),
                  title: Text(ar ? 'إشارات الآيفون (SigV2)' : 'Receive iPhone signals', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    ar ? 'فعّلها لو فيه طلاب أو دكاترة بآيفون داخل القاعة.' : 'Enable when iOS devices are in the hall.',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: _sigV2,
                  onChanged: _setSigV2,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    pendingAll == 0 ? Icons.verified_rounded : Icons.sync_problem_rounded,
                    color: pendingAll == 0 ? SajjilTheme.emerald : SajjilTheme.amber,
                  ),
                  title: Text(ar ? 'حالة المزامنة والأوفلاين' : 'Offline Sync Status', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    ar
                        ? 'إثباتات معلّقة: $_pendingProofs • محاضرات غير متزامنة: $_unsyncedLectures'
                        : 'Pending: $_pendingProofs • Unsynced: $_unsyncedLectures',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: SizedBox(
                    height: 36,
                    child: FilledButton.tonal(
                      onPressed: _syncing ? null : _runManualSync,
                      child: Text(_syncing ? '...' : (ar ? 'مزامنة' : 'Sync')),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 3. ACCOUNT, BACKUP & SUPPORT (compact grouped card)
          _sectionHeader(context, Icons.manage_accounts_rounded, ar ? 'الحساب والنسخ الاحتياطي والدعم' : 'Account, Backup & Support', SajjilTheme.amber),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: Icon(
                    SupabaseService.isReady ? Icons.cloud_done_rounded : Icons.cloud_outlined,
                    color: SupabaseService.isReady ? SajjilTheme.emerald : SajjilTheme.amber,
                  ),
                  title: Text(ar ? 'الحساب والسحابة (دكتور / معيد)' : 'Account & Cloud Role', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    SupabaseService.currentUser?.email ??
                        (ar ? 'اضغط للدخول، تبديل دكتور/معيد، أو حذف الحساب' : 'Sign in, switch Doctor/TA, or manage account'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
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
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.backup_rounded, color: SajjilTheme.emerald),
                  title: Text(ar ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(ar ? 'سحابي تلقائي أو ملف مضغوط' : 'Cloud sync or compressed archive', style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const BackupPage()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.support_agent_rounded, color: SajjilTheme.amber),
                  title: Text(ar ? 'الدعم الفني' : 'Support', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(ar ? 'تواصل مع فريق سجّل لأي مشكلة' : 'Message the Sajjil team', style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SupportPage(role: 'user')),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.swap_horiz_rounded, color: SajjilTheme.emeraldDark),
                  title: Text(tr('switch_role'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onSwitchRole();
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),
          // 4. COMPACT SECURITY TAG FOOTER
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.phonelink_lock_rounded, color: SajjilTheme.cobaltSky, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ar
                        ? 'بصمة حماية الجهاز: $tag (للحماية الداخلية فقط وليست رقمك الجامعي)'
                        : 'Device Security Tag: $tag (internal anti-proxy guard)',
                    style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
