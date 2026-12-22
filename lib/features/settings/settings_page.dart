import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';

class SettingsPage extends StatefulWidget {
  final VoidCallback onSwitchRole;
  const SettingsPage({super.key, required this.onSwitchRole});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String _deviceId = '...';

  @override
  void initState() {
    super.initState();
    LocalDb.getOrCreateDeviceId().then((id) {
      if (mounted) setState(() => _deviceId = id);
    });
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

  @override
  Widget build(BuildContext context) {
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
              leading: const Icon(Icons.phonelink_lock_rounded),
              title: Text(tr('device_id')),
              subtitle: Text('Tag: $tag\n$trSync'),
            ),
          ),
        ],
      ),
    );
  }

  String get trSync => tr('sync_ready');
}
