import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show OtpType;

import '../../core/i18n.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/supabase_service.dart';
import '../shared/support_page.dart';

class LanguagePickPage extends StatelessWidget {
  final VoidCallback onPicked;
  const LanguagePickPage({super.key, required this.onPicked});

  Future<void> _select(String code) async {
    appLang.value = code;
    await LocalDb.setKv('lang', code);
    onPicked();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: SajjilTheme.onboardingGradient,
          ),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                SajjilTheme.cobalt.withValues(alpha: 0.28),
                                SajjilTheme.mint.withValues(alpha: 0.16),
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(color: SajjilTheme.mint.withValues(alpha: 0.85), width: 2),
                            boxShadow: [
                              BoxShadow(
                                color: SajjilTheme.cobalt.withValues(alpha: 0.30),
                                blurRadius: 32,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: const Icon(Icons.radar_rounded, size: 50, color: SajjilTheme.mint),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'سجّل  •  Sajjil',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: Colors.white),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'منصة الحضور والحياة الجامعية الذكية\nSmart University Attendance & Campus Hub',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 13.5, height: 1.5),
                      ),
                      const SizedBox(height: 36),
                      FilledButton.icon(
                        onPressed: () => _select('ar'),
                        style: FilledButton.styleFrom(
                          backgroundColor: SajjilTheme.cobalt,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        icon: const Icon(Icons.language_rounded),
                        label: const Text('العربية', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () => _select('en'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white38),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: const Icon(Icons.translate_rounded),
                        label: const Text('English', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Brand-new unified Sign-Up / Sign-In / Quick Offline entry screen!
/// Distinct Sajjil experience: pick your role, create or sign into your real Supabase
/// account in one smooth flow, OR jump straight in offline without an account.
class RolePickPage extends StatefulWidget {
  final void Function(String role) onPicked;
  const RolePickPage({super.key, required this.onPicked});

  @override
  State<RolePickPage> createState() => _RolePickPageState();
}

class _RolePickPageState extends State<RolePickPage> {
  bool _isSignUp = true;
  bool _showEmailForm = false;
  bool _showPassword = false;
  bool _busy = false;
  String _role = 'professor'; // 'professor' | 'assistant' | 'student'
  String? _error;
  String? _success;

  final _nameC = TextEditingController();
  final _idC = TextEditingController();
  final _uniC = TextEditingController();
  final _emailC = TextEditingController();
  final _passC = TextEditingController();
  final _confirmPassC = TextEditingController();

  @override
  void dispose() {
    _nameC.dispose();
    _idC.dispose();
    _uniC.dispose();
    _emailC.dispose();
    _passC.dispose();
    _confirmPassC.dispose();
    super.dispose();
  }

  Future<void> _enterLocally(String role) async {
    await LocalDb.setKv('role', role);
    if (_nameC.text.trim().isNotEmpty) {
      await LocalDb.setKv(role == 'student' ? 'stu_name' : 'prof_name', _nameC.text.trim());
    }
    if (_uniC.text.trim().isNotEmpty) {
      await LocalDb.setKv('prof_uni', _uniC.text.trim());
    }
    final cleanId = normalizeDigits(_idC.text).replaceAll(RegExp(r'\D'), '');
    if (role == 'student' && cleanId.length >= 4) {
      await LocalDb.setKv('stu_id', cleanId);
    }
    widget.onPicked(role);
  }

  Future<void> _submitAuth() async {
    final ar = appLang.value == 'ar';
    final email = _emailC.text.trim();
    final pass = _passC.text;
    final name = _nameC.text.trim();
    final cleanId = normalizeDigits(_idC.text).replaceAll(RegExp(r'\D'), '');

    setState(() {
      _error = null;
      _success = null;
    });

    if (_isSignUp && name.length < 2) {
      setState(() => _error = ar ? 'اكتب اسمك الكامل' : 'Enter your full name');
      return;
    }
    final emailErr = SupabaseService.validateEmailWithTypoHint(email, ar: ar);
    if (emailErr != null) {
      setState(() => _error = emailErr);
      return;
    }
    if (pass.length < 6) {
      setState(() => _error = ar ? 'كلمة المرور لازم 6 حروف أو أرقام على الأقل' : 'Password must be at least 6 characters');
      return;
    }
    if (_isSignUp && _passC.text != _confirmPassC.text) {
      setState(() => _error = ar ? 'كلمتا المرور غير متطابقتين — اكتبها بنفس الشكل مرتين' : 'Passwords do not match');
      return;
    }
    if (_isSignUp && _role == 'student' && (cleanId.length < 4 || cleanId.length > 20)) {
      setState(() => _error = ar ? 'اكتب رقمك الجامعي (4 إلى 20 رقم)' : 'Enter valid university ID (4–20 digits)');
      return;
    }

    setState(() => _busy = true);
    try {
      if (_isSignUp) {
        if (_role == 'student' && cleanId.isNotEmpty) {
          final devId = await LocalDb.getOrCreateDeviceId();
          final lock = await SupabaseService.registerStudentDevice(
            studentId: cleanId,
            deviceTag: SajjilSecurity.shortDeviceTag(devId),
          );
          if (lock != null && lock['ok'] != true) {
            if (mounted) {
              setState(() => _error = SupabaseService.friendlyProofRejectReason('${lock['reason'] ?? ''}', ar: ar));
            }
            return;
          }
        }
        final mappedDbRole = _role == 'professor' ? 'doctor' : _role;
        final res = await SupabaseService.signUp(
          email: email,
          password: pass,
          fullName: name,
          academicId: cleanId,
          role: mappedDbRole,
        );
        if (res.session != null) {
          await _enterLocally(_role);
        } else if (mounted) {
          setState(() => _success = ar
              ? 'تم إنشاء حسابك كـ ${_role == "assistant" ? "معيد" : "دكتور"}! لو لسه مش بتدخل مباشرة، تواصل مع الدعم تحت أو أوقف تأكيد الإيميل من إعدادات Supabase.'
              : 'Account created! Check email or contact Support below.');
        }
      } else {
        await SupabaseService.signIn(email, pass);
        final profile = await SupabaseService.fetchMyProfile();
        final serverName = (profile?['full_name'] as String?) ?? '';
        final serverId = (profile?['academic_id'] as String?) ?? '';
        final serverRole = (profile?['role'] as String?) ?? _role;
        final mappedRole = serverRole == 'doctor' ? 'professor' : serverRole;
        if (mappedRole == 'student' && serverId.length >= 4) {
          final devId = await LocalDb.getOrCreateDeviceId();
          final lock = await SupabaseService.registerStudentDevice(
            studentId: serverId,
            deviceTag: SajjilSecurity.shortDeviceTag(devId),
          );
          if (lock != null && lock['ok'] != true) {
            await SupabaseService.signOut();
            if (mounted) {
              setState(() => _error = SupabaseService.friendlyProofRejectReason('${lock['reason'] ?? ''}', ar: ar));
            }
            return;
          }
        }
        if (serverName.isNotEmpty) {
          await LocalDb.setKv(mappedRole == 'student' ? 'stu_name' : 'prof_name', serverName);
        }
        if (serverId.isNotEmpty) {
          await LocalDb.setKv('stu_id', serverId);
        }
        await LocalDb.setKv('role', mappedRole);
        widget.onPicked(mappedRole);
      }
    } catch (e) {
      final raw = e.toString().toLowerCase();
      setState(() => _error = SupabaseService.friendlyAuthError(e, ar: ar));
      if (raw.contains('email_not_confirmed') || raw.contains('email not confirmed')) {
        if (mounted) {
          final verified = await showEmailOtpDialog(context, email: email, isRecovery: false);
          if (verified && mounted) await _enterLocally(_role);
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgotPassword() async {
    final ar = appLang.value == 'ar';
    final email = _emailC.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = ar ? 'اكتب بريدك الإلكتروني أولاً لاستعادة كلمة المرور' : 'Enter your email first');
      return;
    }
    setState(() {
      _error = null;
      _success = null;
    });
    final ok = await showEmailOtpDialog(context, email: email, isRecovery: true, autoSend: true);
    if (ok && mounted) {
      setState(() => _success = ar ? 'تم تغيير كلمة المرور بنجاح ✓ تقدر تدخل بيها دلوقتي.' : 'Password updated ✓');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: SajjilTheme.onboardingGradient,
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header Brand
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                SajjilTheme.cobalt.withValues(alpha: 0.28),
                                SajjilTheme.mint.withValues(alpha: 0.16),
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: SajjilTheme.cobaltSky.withValues(alpha: 0.7)),
                          ),
                          child: const Icon(Icons.radar_rounded, color: SajjilTheme.mint, size: 26),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          ar ? 'سجّل — حسابك الجامعي' : 'Sajjil Account',
                          style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      ar
                          ? 'سجّل حسابك لمزامنة المحاضرات والبونص والأعذار تلقائيًا، أو كمّل أوفلاين فورًا.'
                          : 'Sign in to sync classes, bonus, and excuses live — or jump right in offline.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 12.8),
                    ),
                    const SizedBox(height: 18),

                    // Role Selector Pills
                    Row(
                      children: [
                        Expanded(
                          child: _RolePill(
                            icon: Icons.school_rounded,
                            label: ar ? 'دكتور' : 'Doctor',
                            selected: _role == 'professor',
                            onTap: () => setState(() => _role = 'professor'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _RolePill(
                            icon: Icons.co_present_rounded,
                            label: ar ? 'معيد' : 'TA',
                            selected: _role == 'assistant',
                            onTap: () => setState(() => _role = 'assistant'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _RolePill(
                            icon: Icons.person_rounded,
                            label: ar ? 'طالب' : 'Student',
                            selected: _role == 'student',
                            onTap: () => setState(() => _role = 'student'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Clean Uncluttered Auth Card (Google 1-tap first; Email form on tap!)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // 1) Primary 1-Tap Google Sign-In / Sign-Up CTA
                            FilledButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      setState(() {
                                        _busy = true;
                                        _error = null;
                                        _success = null;
                                      });
                                      try {
                                        final res = await SupabaseService.signInWithGoogle();
                                        if (res != null && mounted) {
                                          final gName = '${res.user?.userMetadata?['full_name'] ?? _nameC.text}'.trim();
                                          await SupabaseService.claimOnboardingRole(role: _role, fullName: gName);
                                          final profile = await SupabaseService.fetchMyProfile();
                                          final serverId = '${profile?['academic_id'] ?? ''}'.trim();
                                          if (_role == 'student' && serverId.length >= 4) {
                                            final devId = await LocalDb.getOrCreateDeviceId();
                                            final lock = await SupabaseService.registerStudentDevice(
                                              studentId: serverId,
                                              deviceTag: SajjilSecurity.shortDeviceTag(devId),
                                            );
                                            if (lock != null && lock['ok'] != true) {
                                              await SupabaseService.signOut();
                                              if (mounted) {
                                                setState(() => _error = SupabaseService.friendlyProofRejectReason('${lock['reason'] ?? ''}', ar: ar));
                                              }
                                              return;
                                            }
                                            await LocalDb.setKv('stu_id', serverId);
                                          }
                                          if (gName.isNotEmpty) {
                                            await LocalDb.setKv(_role == 'student' ? 'stu_name' : 'prof_name', gName);
                                          }
                                          await _enterLocally(_role);
                                        }
                                      } catch (e) {
                                        if (mounted) {
                                          setState(() => _error = SupabaseService.friendlyAuthError(e, ar: ar));
                                        }
                                      } finally {
                                        if (mounted) setState(() => _busy = false);
                                      }
                                    },
                              style: FilledButton.styleFrom(
                                backgroundColor: SajjilTheme.emeraldDark,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
                              label: Text(
                                ar ? 'المتابعة بحساب Google' : 'Continue with Google',
                                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              ar
                                  ? 'دخول أو إنشاء حساب جديد في ثانية — بدون تعقيد'
                                  : 'Sign in or create account in 1 tap',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                            const SizedBox(height: 12),

                            // 2) Clean Email Sign-In / Sign-Up Expander Buttons
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      backgroundColor: (_showEmailForm && !_isSignUp)
                                          ? SajjilTheme.cobalt.withValues(alpha: 0.14)
                                          : null,
                                    ),
                                    onPressed: () => setState(() {
                                      if (_showEmailForm && !_isSignUp) {
                                        _showEmailForm = false;
                                      } else {
                                        _showEmailForm = true;
                                        _isSignUp = false;
                                      }
                                      _error = null;
                                      _success = null;
                                    }),
                                    child: Text(ar ? 'دخول بالبريد' : 'Email Sign In', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      backgroundColor: (_showEmailForm && _isSignUp)
                                          ? SajjilTheme.cobalt.withValues(alpha: 0.14)
                                          : null,
                                    ),
                                    onPressed: () => setState(() {
                                      if (_showEmailForm && _isSignUp) {
                                        _showEmailForm = false;
                                      } else {
                                        _showEmailForm = true;
                                        _isSignUp = true;
                                      }
                                      _error = null;
                                      _success = null;
                                    }),
                                    child: Text(ar ? 'إنشاء حساب جديد' : 'Create Account', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                                  ),
                                ),
                              ],
                            ),

                            if (_role == 'student') ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: SajjilTheme.emerald.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  ar
                                      ? 'كطالب تقدر تكمل أوفلاين برقمك الجامعي فورًا — وجهازك بيتربط برقمك لمنع التسجيل بالنيابة.'
                                      : 'Students can continue offline with University ID (device locked against proxy check-ins).',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 11.5, color: SajjilTheme.emerald, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],

                            if (_error != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: SajjilTheme.crimson.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: SajjilTheme.crimson, fontSize: 12.5, fontWeight: FontWeight.w600)),
                              ),
                            ],
                            if (_success != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: SajjilTheme.emerald.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(_success!, textAlign: TextAlign.center, style: const TextStyle(color: SajjilTheme.emerald, fontSize: 12.5, fontWeight: FontWeight.w700)),
                              ),
                            ],

                            if (_showEmailForm) ...[
                              const SizedBox(height: 14),
                              const Divider(height: 1),
                              const SizedBox(height: 14),

                              if (_isSignUp) ...[
                                TextField(
                                  controller: _nameC,
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(Icons.person_outline_rounded),
                                    labelText: tr('name'),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                if (_role == 'student') ...[
                                  TextField(
                                    controller: _idC,
                                    keyboardType: TextInputType.number,
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(Icons.badge_outlined),
                                      labelText: tr('student_id'),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                TextField(
                                  controller: _uniC,
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(Icons.account_balance_outlined),
                                    labelText: ar ? 'الجامعة / الكلية (اختياري)' : 'University / Faculty (optional)',
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],

                              TextField(
                                controller: _emailC,
                                keyboardType: TextInputType.emailAddress,
                                textDirection: TextDirection.ltr,
                                decoration: InputDecoration(
                                  prefixIcon: const Icon(Icons.email_outlined),
                                  labelText: ar ? 'البريد الإلكتروني' : 'Email',
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _passC,
                                obscureText: !_showPassword,
                                textDirection: TextDirection.ltr,
                                decoration: InputDecoration(
                                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                                  labelText: ar ? 'كلمة المرور' : 'Password',
                                  suffixIcon: IconButton(
                                    icon: Icon(_showPassword ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                                    onPressed: () => setState(() => _showPassword = !_showPassword),
                                  ),
                                ),
                              ),
                              if (_isSignUp) ...[
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _confirmPassC,
                                  obscureText: !_showPassword,
                                  textDirection: TextDirection.ltr,
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(Icons.lock_reset_rounded),
                                    labelText: ar ? 'تأكيد كلمة المرور (اكتبها مرتين)' : 'Confirm Password',
                                  ),
                                ),
                              ],

                              if (!_isSignUp)
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    TextButton(
                                      onPressed: () async {
                                        final em = _emailC.text.trim();
                                        if (!em.contains('@')) {
                                          setState(() => _error = ar ? 'اكتب بريدك الإلكتروني الأول' : 'Enter email first');
                                          return;
                                        }
                                        final ok = await showEmailOtpDialog(context, email: em, isRecovery: false);
                                        if (ok && mounted) await _enterLocally(_role);
                                      },
                                      child: Text(ar ? 'عندي كود تأكيد' : 'Enter code', style: const TextStyle(fontSize: 12)),
                                    ),
                                    TextButton(
                                      onPressed: _forgotPassword,
                                      child: Text(ar ? 'نسيت كلمة المرور؟' : 'Forgot password?', style: const TextStyle(fontSize: 12.5)),
                                    ),
                                  ],
                                ),

                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: _busy ? null : _submitAuth,
                                style: FilledButton.styleFrom(
                                  backgroundColor: SajjilTheme.cobaltDeep,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                ),
                                child: _busy
                                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                                    : Text(
                                        _isSignUp ? (ar ? 'إنشاء حساب بالبريد' : 'Create Email Account') : (ar ? 'دخول بالبريد' : 'Sign In'),
                                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                                      ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Instant Offline Bypass
                    OutlinedButton.icon(
                      onPressed: () => _enterLocally(_role),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white24),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      icon: const Icon(Icons.cloud_off_rounded, size: 18),
                      label: Text(
                        ar
                            ? 'تخطي والدخول أوفلاين كـ ${_role == "student" ? "طالب" : (_role == "assistant" ? "معيد" : "دكتور")}'
                            : 'Continue Offline as $_role',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Always-available Support button right from the very first screen!
                    TextButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SupportPage(role: _role == 'student' ? 'student' : 'doctor'),
                        ),
                      ),
                      icon: const Icon(Icons.support_agent_rounded, color: SajjilTheme.mint, size: 20),
                      label: Text(
                        ar ? 'واجهت مشكلة في الدخول أو نسيان كلمة السر؟ تواصل مع الدعم' : 'Trouble signing in? Contact Support',
                        style: const TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RolePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _RolePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: selected ? SajjilTheme.cobalt.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.06),
          border: Border.all(
            color: selected ? SajjilTheme.cobaltSky : Colors.white24,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            Icon(icon, color: selected ? SajjilTheme.mint : Colors.white70, size: 24),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                fontSize: 13.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared clean OTP Verification & Password Reset Dialog (reused in Onboarding & AccountPage).
/// Supports:
///   - `isRecovery = false`: Enter 6-digit signup confirmation code + Resend cooldown
///   - `isRecovery = true`: Enter 6-digit recovery code + New Password + Confirm Password!
Future<bool> showEmailOtpDialog(
  BuildContext context, {
  required String email,
  required bool isRecovery,
  bool autoSend = false,
}) async {
  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _EmailOtpSheet(email: email, isRecovery: isRecovery, autoSend: autoSend),
  );
  return res == true;
}

class _EmailOtpSheet extends StatefulWidget {
  final String email;
  final bool isRecovery;
  final bool autoSend;

  const _EmailOtpSheet({
    required this.email,
    required this.isRecovery,
    required this.autoSend,
  });

  @override
  State<_EmailOtpSheet> createState() => _EmailOtpSheetState();
}

class _EmailOtpSheetState extends State<_EmailOtpSheet> {
  final _codeC = TextEditingController();
  final _newPassC = TextEditingController();
  final _confirmC = TextEditingController();
  bool _busy = false;
  bool _showPass = false;
  String? _err;
  String? _info;
  int _cooldown = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.autoSend) {
      _sendCode();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codeC.dispose();
    _newPassC.dispose();
    _confirmC.dispose();
    super.dispose();
  }

  void _startCooldown([int sec = 60]) {
    _timer?.cancel();
    setState(() => _cooldown = sec);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_cooldown <= 1) {
        t.cancel();
        setState(() => _cooldown = 0);
      } else {
        setState(() => _cooldown--);
      }
    });
  }

  Future<void> _sendCode() async {
    final ar = appLang.value == 'ar';
    setState(() {
      _err = null;
      _info = null;
      _busy = true;
    });
    try {
      if (widget.isRecovery) {
        await SupabaseService.resetPassword(widget.email);
      } else {
        await SupabaseService.resendSignupCode(widget.email);
      }
      if (mounted) {
        setState(() => _info = ar ? 'بعتنالك كود التأكيد على ${widget.email} (راجع الـ Spam لو موصلش)' : 'Code sent to ${widget.email}');
        _startCooldown(60);
      }
    } catch (e) {
      if (mounted) setState(() => _err = SupabaseService.friendlyAuthError(e, ar: ar));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final ar = appLang.value == 'ar';
    final code = normalizeDigits(_codeC.text).trim();
    if (code.length < 6) {
      setState(() => _err = ar ? 'اكتب الكود اللي وصلك على الإيميل (6 أرقام)' : 'Enter the 6-digit code');
      return;
    }
    if (widget.isRecovery) {
      if (_newPassC.text.length < 6) {
        setState(() => _err = ar ? 'كلمة المرور الجديدة لازم 6 حروف على الأقل' : 'Password must be 6+ chars');
        return;
      }
      if (_newPassC.text != _confirmC.text) {
        setState(() => _err = ar ? 'كلمتا المرور غير متطابقتين' : 'Passwords do not match');
        return;
      }
    }

    setState(() {
      _err = null;
      _info = null;
      _busy = true;
    });
    try {
      await SupabaseService.verifyEmailOtp(
        email: widget.email,
        token: code,
        type: widget.isRecovery ? OtpType.recovery : OtpType.signup,
      );
      if (widget.isRecovery) {
        await SupabaseService.updatePassword(_newPassC.text);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _err = SupabaseService.friendlyAuthError(e, ar: ar));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.isRecovery
                ? (ar ? 'استعادة كلمة المرور بالكود' : 'Reset Password with Code')
                : (ar ? 'تأكيد البريد الإلكتروني' : 'Verify Your Email'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            widget.email,
            textDirection: TextDirection.ltr,
            style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _codeC,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: 6),
            decoration: InputDecoration(
              labelText: ar ? 'كود التأكيد (6 أرقام)' : 'Verification Code',
              hintText: '123456',
            ),
          ),
          if (widget.isRecovery) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _newPassC,
              obscureText: !_showPass,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                labelText: ar ? 'كلمة المرور الجديدة' : 'New Password',
                suffixIcon: IconButton(
                  icon: Icon(_showPass ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                  onPressed: () => setState(() => _showPass = !_showPass),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _confirmC,
              obscureText: !_showPass,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.lock_reset_rounded),
                labelText: ar ? 'تأكيد كلمة المرور الجديدة' : 'Confirm New Password',
              ),
            ),
          ],
          if (_info != null) ...[
            const SizedBox(height: 10),
            Text(_info!, textAlign: TextAlign.center, style: const TextStyle(color: SajjilTheme.emerald, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ],
          if (_err != null) ...[
            const SizedBox(height: 10),
            Text(_err!, textAlign: TextAlign.center, style: const TextStyle(color: SajjilTheme.crimson, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _busy ? null : _verify,
            style: FilledButton.styleFrom(
              backgroundColor: SajjilTheme.emeraldDark,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(widget.isRecovery ? (ar ? 'تأكيد وتغيير كلمة المرور' : 'Reset Password') : (ar ? 'تأكيد الحساب' : 'Verify Account')),
          ),
          TextButton(
            onPressed: (_busy || _cooldown > 0) ? null : _sendCode,
            child: Text(
              _cooldown > 0
                  ? (ar ? 'إعادة الإرسال بعد $_cooldown ثانية' : 'Resend in ${_cooldown}s')
                  : (ar ? 'إعادة إرسال الكود' : 'Resend Code'),
            ),
          ),
        ],
      ),
    );
  }
}
