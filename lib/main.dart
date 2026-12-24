import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/i18n.dart';
import 'core/theme.dart';
import 'data/local_db.dart';
import 'features/onboarding/onboarding_pages.dart';
import 'features/professor/prof_home_page.dart';
import 'features/student/student_home_page.dart';
import 'services/offline_sync_service.dart';
import 'services/supabase_service.dart';
import 'widgets/floating_ai_orb.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Never let an unhandled widget/async error silently crash or freeze the app!
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('Sajjil FlutterError: ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Sajjil PlatformError: $error');
    return true;
  };
  ErrorWidget.builder = (details) => Material(
        color: const Color(0xFF090D16),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.error_outline_rounded, color: Color(0xFFF43F5E), size: 44),
                  const SizedBox(height: 12),
                  const Text(
                    'حصل خطأ في الشاشة — صوّر الرسالة دي وابعتها لنا:',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF131B2E),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SelectableText(
                      details.exceptionAsString(),
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  String? initError;
  String? savedLang;
  String? savedRole;

  try {
    await LocalDb.init().timeout(const Duration(seconds: 8));
    savedLang = await LocalDb.getKv('lang');
    if (savedLang != null) appLang.value = savedLang;

    final savedTheme = await LocalDb.getKv('theme');
    if (savedTheme == 'light') {
      appThemeMode.value = ThemeMode.light;
    } else if (savedTheme == 'dark') {
      appThemeMode.value = ThemeMode.dark;
    }
    savedRole = await LocalDb.getKv('role');
  } catch (e) {
    initError = '$e';
  }

  // Launch UI IMMEDIATELY so the app NEVER hangs on a black/splash screen!
  runApp(SajjilApp(
    initialLangChosen: savedLang != null,
    initialRole: savedRole,
    initError: initError,
  ));

  // Initialize network & background services safely AFTER first frame renders.
  unawaited(() async {
    try {
      await SupabaseService.init().timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Supabase deferred: $e');
    }
    try {
      await OfflineSyncService.init().timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('OfflineSync deferred: $e');
    }
  }());
}

class SajjilApp extends StatelessWidget {
  final bool initialLangChosen;
  final String? initialRole;
  final String? initError;

  const SajjilApp({
    super.key,
    required this.initialLangChosen,
    required this.initialRole,
    this.initError,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLang,
      builder: (_, lang, __) => ValueListenableBuilder<ThemeMode>(
        valueListenable: appThemeMode,
        builder: (_, themeMode, __) => MaterialApp(
          navigatorKey: sajjilNavKey,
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
            child: FloatingAiOrbHost(child: child ?? const SizedBox.shrink()),
          ),
          home: initError != null
              ? Scaffold(
                  body: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.warning_amber_rounded, color: SajjilTheme.amber, size: 48),
                            const SizedBox(height: 12),
                            const Text(
                              'تعذّر تهيئة قاعدة البيانات المحلية',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 8),
                            SelectableText(initError!, textAlign: TextAlign.center),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              : _RootGate(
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
    final isDoc = _langChosen && (_role == 'professor' || _role == 'assistant');
    if (aiOrbRoleAllowed.value != isDoc) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        aiOrbRoleAllowed.value = isDoc;
      });
    }
    if (!_langChosen) {
      return LanguagePickPage(onPicked: () => setState(() => _langChosen = true));
    }
    if (_role == null) {
      return RolePickPage(onPicked: (r) => setState(() => _role = r));
    }
    if (_role == 'professor' || _role == 'assistant') {
      return ProfHomePage(onSwitchRole: _switchRole, role: _role!);
    }
    return StudentHomePage(onSwitchRole: _switchRole);
  }
}
