import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/supabase_service.dart';
import '../onboarding/onboarding_pages.dart' show showEmailOtpDialog;
import '../professor/backup_page.dart';
import 'support_page.dart';

/// Optional Account & Live Sajjil Supabase Sync Page.
/// Students do NOT need an account (zero Auth MAU burn).
/// Doctors can sign in to back up sessions, sync offline BR lectures, and manage excuses/surveys!
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _emailC = TextEditingController();
  final _passC = TextEditingController();
  final _confirmPassC = TextEditingController();
  final _nameC = TextEditingController();
  bool _isSignUp = false;
  bool _showPass = false;
  bool _busy = false;
  String? _msg;
  bool _isError = false;

  @override
  void dispose() {
    _emailC.dispose();
    _passC.dispose();
    _confirmPassC.dispose();
    _nameC.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ar = appLang.value == 'ar';
    final email = _emailC.text.trim();
    final emailErr = SupabaseService.validateEmailWithTypoHint(email, ar: ar);
    if (emailErr != null) {
      setState(() {
        _isError = true;
        _msg = emailErr;
      });
      return;
    }
    if (_passC.text.length < 6) {
      setState(() {
        _isError = true;
        _msg = ar ? 'كلمة المرور 6 حروف فأكثر' : 'Password must be 6+ chars';
      });
      return;
    }
    if (_isSignUp && _passC.text != _confirmPassC.text) {
      setState(() {
        _isError = true;
        _msg = ar ? 'كلمتا المرور غير متطابقتين — اكتبها مرتين بنفس الشكل' : 'Passwords do not match';
      });
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
      _isError = false;
    });
    try {
      if (_isSignUp) {
        final res = await SupabaseService.signUp(
          email: email,
          password: _passC.text,
          fullName: _nameC.text,
          role: 'doctor',
        );
        if (res.session != null) {
          setState(() => _msg = ar ? 'تم إنشاء الحساب وتسجيل الدخول ✓' : 'Signed in ✓');
        } else if (mounted) {
          setState(() => _msg = ar
              ? 'اتسجل الحساب بنجاح. لو طلب تأكيد تواصل مع الدعم تحت أو أوقف Confirm email في Supabase.'
              : 'Account created.');
        }
      } else {
        await SupabaseService.signIn(email, _passC.text);
        setState(() => _msg = ar ? 'تم تسجيل الدخول بنجاح ✓' : 'Signed in ✓');
      }
    } catch (e) {
      final raw = e.toString().toLowerCase();
      setState(() {
        _isError = true;
        _msg = SupabaseService.friendlyAuthError(e, ar: ar);
      });
      if ((raw.contains('email_not_confirmed') || raw.contains('email not confirmed')) && mounted) {
        final verified = await showEmailOtpDialog(context, email: email, isRecovery: false);
        if (verified && mounted) {
          setState(() {
            _isError = false;
            _msg = ar ? 'تم تأكيد الإيميل وتسجيل الدخول ✓' : 'Verified ✓';
          });
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final user = SupabaseService.currentUser;

    return Scaffold(
      appBar: AppBar(title: Text(ar ? 'الحساب والسحابة (Sajjil)' : 'Account & Cloud')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Live Supabase connection badge
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: (SupabaseService.isReady ? SajjilTheme.emerald : SajjilTheme.amber).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: SupabaseService.isReady ? SajjilTheme.emerald : SajjilTheme.amber),
            ),
            child: Row(
              children: [
                Icon(
                  SupabaseService.isReady ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                  color: SupabaseService.isReady ? SajjilTheme.emerald : SajjilTheme.amber,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    SupabaseService.isReady
                        ? (ar ? 'متصل بمشروع Sajjil المستقل على Supabase ✓' : 'Connected to dedicated Sajjil Supabase ✓')
                        : (ar ? 'وضع أوفلاين — سيُعاد الاتصال تلقائيًا' : 'Offline mode — will reconnect automatically'),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (user != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CircleAvatar(
                      radius: 30,
                      backgroundColor: Color(0x282DD4BF),
                      child: Icon(Icons.verified_user_rounded, size: 32, color: SajjilTheme.emerald),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      user.email ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const BackupPage()),
                      ),
                      icon: const Icon(Icons.backup_rounded),
                      label: Text(ar ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await SupabaseService.signOut();
                        if (mounted) setState(() {});
                      },
                      icon: const Icon(Icons.logout_rounded),
                      label: Text(ar ? 'تسجيل الخروج' : 'Sign out'),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: SajjilTheme.crimson),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(ar ? 'حذف الحساب نهائيًا' : 'Delete account permanently'),
                            content: Text(ar ? 'سيتم حذف حسابك وبياناتك السحابية نهائيًا. متأكد؟' : 'This cannot be undone.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
                              FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: SajjilTheme.crimson),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: Text(tr('delete')),
                              ),
                            ],
                          ),
                        );
                        if (ok == true) {
                          try {
                            await SupabaseService.deleteMyAccount();
                            await LocalDb.removeKv('cached_entitlements_v1');
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(ar ? 'تم حذف حسابك السحابي بنجاح.' : 'Account deleted.')),
                              );
                              setState(() {});
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: SajjilTheme.crimson,
                                  content: Text(SupabaseService.friendlyAuthError(e, ar: ar), style: const TextStyle(color: Colors.white)),
                                ),
                              );
                            }
                          }
                        }
                      },
                      icon: const Icon(Icons.delete_forever_rounded),
                      label: Text(ar ? 'حذف حسابي نهائيًا' : 'Delete my account'),
                    ),
                  ],
                ),
              ),
            ),
          ] else ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      ar ? 'الحساب اختياري — الحضور بيشتغل أوفلاين من غيره!' : 'Account is optional — attendance works offline!',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 16),
                    SegmentedButton<bool>(
                      segments: [
                        ButtonSegment(value: false, label: Text(ar ? 'دخول' : 'Sign In')),
                        ButtonSegment(value: true, label: Text(ar ? 'حساب جديد' : 'Sign Up')),
                      ],
                      selected: {_isSignUp},
                      onSelectionChanged: (s) => setState(() => _isSignUp = s.first),
                    ),
                    const SizedBox(height: 14),
                    if (_isSignUp) ...[
                      TextField(controller: _nameC, decoration: InputDecoration(labelText: tr('name'))),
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
                      obscureText: !_showPass,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        labelText: ar ? 'كلمة المرور' : 'Password',
                        suffixIcon: IconButton(
                          icon: Icon(_showPass ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                          onPressed: () => setState(() => _showPass = !_showPass),
                        ),
                      ),
                    ),
                    if (_isSignUp) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _confirmPassC,
                        obscureText: !_showPass,
                        textDirection: TextDirection.ltr,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.lock_reset_rounded),
                          labelText: ar ? 'تأكيد كلمة المرور (اكتبها مرتين)' : 'Confirm Password',
                        ),
                      ),
                    ] else ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          TextButton(
                            onPressed: () async {
                              final em = _emailC.text.trim();
                              if (!em.contains('@')) {
                                setState(() {
                                  _isError = true;
                                  _msg = ar ? 'اكتب بريدك الإلكتروني أولًا' : 'Enter email first';
                                });
                                return;
                              }
                              final ok = await showEmailOtpDialog(context, email: em, isRecovery: false);
                              if (ok && mounted) {
                                setState(() {
                                  _isError = false;
                                  _msg = ar ? 'تم تأكيد الإيميل وتسجيل الدخول ✓' : 'Verified ✓';
                                });
                              }
                            },
                            child: Text(ar ? 'عندي كود تأكيد' : 'Enter code', style: const TextStyle(fontSize: 12)),
                          ),
                          TextButton(
                            onPressed: () async {
                              final em = _emailC.text.trim();
                              if (!em.contains('@')) {
                                setState(() {
                                  _isError = true;
                                  _msg = ar ? 'اكتب بريدك الإلكتروني أولًا' : 'Enter email first';
                                });
                                return;
                              }
                              final ok = await showEmailOtpDialog(context, email: em, isRecovery: true, autoSend: true);
                              if (ok && mounted) {
                                setState(() {
                                  _isError = false;
                                  _msg = ar ? 'تم تغيير كلمة المرور بنجاح ✓' : 'Password updated ✓';
                                });
                              }
                            },
                            child: Text(ar ? 'نسيت كلمة المرور؟' : 'Forgot password?', style: const TextStyle(fontSize: 12.5)),
                          ),
                        ],
                      ),
                    ],
                    if (_msg != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (_isError ? SajjilTheme.crimson : SajjilTheme.emerald).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _msg!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _isError ? SajjilTheme.crimson : SajjilTheme.emerald, fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_isSignUp ? (ar ? 'إنشاء الحساب' : 'Create Account') : (ar ? 'دخول' : 'Sign In')),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () async {
                              setState(() {
                                _busy = true;
                                _msg = null;
                                _isError = false;
                              });
                              try {
                                final res = await SupabaseService.signInWithGoogle();
                                if (res != null && mounted) {
                                  setState(() {
                                    _isError = false;
                                    _msg = ar ? 'تم تسجيل الدخول بحساب Google بنجاح ✓' : 'Signed in with Google ✓';
                                  });
                                }
                              } catch (e) {
                                if (mounted) {
                                  setState(() {
                                    _isError = true;
                                    _msg = SupabaseService.friendlyAuthError(e, ar: ar);
                                  });
                                }
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                      icon: const Icon(Icons.g_mobiledata_rounded, size: 26),
                      label: Text(
                        ar ? 'المتابعة بحساب Google' : 'Continue with Google',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SupportPage(role: 'doctor')),
                      ),
                      icon: const Icon(Icons.support_agent_rounded, size: 19),
                      label: Text(ar ? 'محتاج مساعدة؟ تواصل مع الدعم فورًا' : 'Need help? Contact Support'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
