import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/i18n.dart';
import 'core/theme.dart';
import 'data/local_db.dart';
import 'features/onboarding/onboarding_pages.dart';
import 'features/professor/prof_home_page.dart';
import 'features/student/student_home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalDb.init();

  final savedLang = await LocalDb.getKv('lang');
  if (savedLang != null) appLang.value = savedLang;

  final savedTheme = await LocalDb.getKv('theme');
  if (savedTheme == 'light') {
    appThemeMode.value = ThemeMode.light;
  } else if (savedTheme == 'dark') {
    appThemeMode.value = ThemeMode.dark;
  }

  final savedRole = await LocalDb.getKv('role');
  runApp(SajjilApp(initialLangChosen: savedLang != null, initialRole: savedRole));
}

class SajjilApp extends StatelessWidget {
  final bool initialLangChosen;
  final String? initialRole;

  const SajjilApp({
    super.key,
    required this.initialLangChosen,
    required this.initialRole,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLang,
      builder: (_, lang, __) => ValueListenableBuilder<ThemeMode>(
        valueListenable: appThemeMode,
        builder: (_, themeMode, __) => MaterialApp(
          debugShowCheckedModeBanner: false,
          title: tr('app_name'),
          theme: SajjilTheme.light(),
          darkTheme: SajjilTheme.dark(),
          themeMode: themeMode,
          locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (_, child) => Directionality(
            textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
            child: child ?? const SizedBox.shrink(),
          ),
          home: _RootGate(
            initialLangChosen: initialLangChosen,
            initialRole: initialRole,
          ),
        ),
      ),
    );
  }
}

class _RootGate extends StatefulWidget {
  final bool initialLangChosen;
  final String? initialRole;

  const _RootGate({
    required this.initialLangChosen,
    required this.initialRole,
  });

  @override
  State<_RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<_RootGate> {
  late bool _langChosen;
  String? _role;

  @override
  void initState() {
    super.initState();
    _langChosen = widget.initialLangChosen;
    _role = widget.initialRole;
  }

  void _switchRole() {
    setState(() => _role = null);
    LocalDb.removeKv('role');
  }

  @override
  Widget build(BuildContext context) {
    if (!_langChosen) {
      return LanguagePickPage(onPicked: () => setState(() => _langChosen = true));
    }
    if (_role == null) {
      return RolePickPage(onPicked: (r) => setState(() => _role = r));
    }
    if (_role == 'professor') {
      return ProfHomePage(onSwitchRole: _switchRole);
    }
    return StudentHomePage(onSwitchRole: _switchRole);
  }
}
