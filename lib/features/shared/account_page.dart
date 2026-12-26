import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/local_db.dart';
import '../../services/entitlement_service.dart';
import '../../services/supabase_service.dart';
import '../onboarding/onboarding_pages.dart' show showEmailOtpDialog;
import '../professor/backup_page.dart';
import 'support_page.dart';

/// Optional Account, Multi-Account Switcher & Live Sajjil Cloud Page:
///   - Google Sign-In / Account Picker right up front (works for BOTH Sign In & Sign Up)
///   - 1-Tap "Switch Google Account" & "Switch Role"
///   - Expandable Email Sign-In / Sign-Up (never clutters the screen!)
class AccountPage extends StatefulWidget {
  final VoidCallback? onSwitchRole;
  const AccountPage({super.key, this.onSwitchRole});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _emailC = TextEditingController();
  final _passC = TextEditingController();
  final _confirmPassC = TextEditingController();
  final _nameC = TextEditingController();
  bool _isSignUp = false;
  bool _showEmailForm = false;
  bool _showPass = false;
  bool _busy = false;
  String? _msg;
  bool _isError = false;
  String _rawRole = 'doctor';
  String _roleLabel = '';
  String _planLabel = '';

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    if (!SupabaseService.isSignedIn) return;
    final p = await SupabaseService.fetchMyProfile();
    await EntitlementService.load(forceRefresh: true);
    if (!mounted) return;
    final ar = appLang.value == 'ar';
    final r = '${p?['role'] ?? 'doctor'}';
    final pl = '${p?['plan'] ?? 'free'}';
    setState(() {
      _rawRole = r;
      _roleLabel = r == 'assistant' ? (ar ? 'معيد' : 'TA') : (r == 'student' ? (ar ? 'طالب' : 'Student') : (ar ? 'دكتور' : 'Doctor'));
      _planLabel = pl == 'ai_pro' ? 'AI Pro' : (pl == 'pro' ? 'Pro' : (pl == 'institution' ? (ar ? 'مؤسسة' : 'Institution') : (ar ? 'مجاني' : 'Free')));
    });
  }

  Future<void> _switchStaffRoleInPlace() async {
    final ar = appLang.value == 'ar';
    final targetDbRole = _rawRole == 'assistant' ? 'doctor' : 'assistant';
    final targetTitle = targetDbRole == 'doctor' ? (ar ? 'دكتور' : 'Doctor') : (ar ? 'معيد' : 'Teaching Assistant');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'التبديل إلى حساب «$targetTitle»؟' : 'Switch to $targetTitle?'),
        content: Text(
          ar
              ? 'هيتم تحويل نفس حسابك فورًا إلى $targetTitle مع الحفاظ على جميع جامعاتك وموادك والطلاب والمحاضرات وباقتك بدون أي فقد.'
              : 'Keeps your account, subjects, roster, and active plan intact.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SajjilTheme.cobalt, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ar ? 'تأكيد مع حفظ البيانات ✓' : 'Switch & Keep Data ✓'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final res = await SupabaseService.switchStaffRole(targetDbRole);
      if (res != null && res['ok'] == true) {
        await LocalDb.setKv('role', targetDbRole == 'doctor' ? 'professor' : 'assistant');
        await _loadMeta();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: SajjilTheme.emeraldDark,
              content: Text(
                ar ? 'تم التبديل إلى حساب $targetTitle مع الاحتفاظ بكل بياناتك ✓' : 'Switched to $targetTitle ✓',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ar ? 'تعذر التحويل حاليًا — تأكد من الإنترنت.' : 'Switch failed — check connection.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _emailC.dispose();
    _passC.dispose();
    _confirmPassC.dispose();
    _nameC.dispose();
    super.dispose();
  }

  Future<void> _googleAuth({bool switchPicker = false}) async {
    final ar = appLang.value == 'ar';
    setState(() {
      _busy = true;
      _msg = null;
      _isError = false;
    });
    try {
      final res = await SupabaseService.signInWithGoogle(forceAccountPicker: switchPicker);
      if (res != null && mounted) {
        final savedRole = (await LocalDb.getKv('role')) ?? 'professor';
        final gName = '${res.user?.userMetadata?['full_name'] ?? ''}'.trim();
        await SupabaseService.claimOnboardingRole(role: savedRole, fullName: gName);
        await _loadMeta();
        if (mounted) {
          setState(() {
            _isError = false;
            _msg = ar ? 'تم تسجيل الدخول بحساب Google بنجاح ✓' : 'Signed in with Google ✓';
          });
        }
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
      final localRole = (await LocalDb.getKv('role')) ?? 'professor';
      final mappedDbRole = localRole == 'professor' ? 'doctor' : localRole;
      if (_isSignUp) {
        final res = await SupabaseService.signUp(
          email: email,
          password: _passC.text,
          fullName: _nameC.text,
          role: mappedDbRole,
        );
        if (res.session != null) {
          await _loadMeta();
          setState(() => _msg = ar ? 'تم إنشاء الحساب وتسجيل الدخول ✓' : 'Signed in ✓');
        } else if (mounted) {
          setState(() => _msg = ar
              ? 'اتسجل الحساب بنجاح. لو طلب تأكيد تواصل مع الدعم تحت أو أوقف Confirm email في Supabase.'
              : 'Account created.');
        }
      } else {
        await SupabaseService.signIn(email, _passC.text);
        await _loadMeta();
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
          await _loadMeta();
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
      appBar: AppBar(title: Text(ar ? 'الحسابات وتبديل الحساب' : 'Accounts & Cloud')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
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
                    if (_roleLabel.isNotEmpty || _planLabel.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          if (_roleLabel.isNotEmpty)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(_roleLabel, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                          if (_planLabel.isNotEmpty)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: SajjilTheme.emerald.withValues(alpha: 0.16),
                              label: Text(_planLabel, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: SajjilTheme.emerald)),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const BackupPage()),
                      ),
                      icon: const Icon(Icons.backup_rounded),
                      label: Text(ar ? 'النسخ الاحتياطي والاستعادة' : 'Backup & Restore'),
                    ),
                    const SizedBox(height: 10),
                    const Divider(),
                    const SizedBox(height: 6),
                    Text(
                      ar ? 'تبديل الدور (دكتور / معيد) أو الحساب' : 'Switch Role (Doctor / TA) or Account',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    if (_rawRole == 'doctor' || _rawRole == 'assistant') ...[
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        onPressed: _busy ? null : _switchStaffRoleInPlace,
                        style: FilledButton.styleFrom(
                          backgroundColor: SajjilTheme.cobalt.withValues(alpha: 0.14),
                          foregroundColor: SajjilTheme.cobaltSky,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: const Icon(Icons.upgrade_rounded),
                        label: Text(
                          _rawRole == 'assistant'
                              ? (ar ? 'ترقية إلى حساب دكتور (مع حفظ بياناتك)' : 'Upgrade to Doctor (Keep Data)')
                              : (ar ? 'التبديل إلى حساب معيد (مع حفظ بياناتك)' : 'Switch to TA (Keep Data)'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _googleAuth(switchPicker: true),
                      icon: const Icon(Icons.g_mobiledata_rounded, size: 26),
                      label: Text(ar ? 'تبديل لحساب Google آخر' : 'Switch Google Account'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () async {
                              await SupabaseService.signOut();
                              await LocalDb.removeKv('cached_entitlements_v1');
                              if (mounted) {
                                setState(() {
                                  _showEmailForm = true;
                                  _isSignUp = false;
                                  _msg = null;
                                });
                              }
                            },
                      icon: const Icon(Icons.alternate_email_rounded),
                      label: Text(ar ? 'تبديل لحساب بريد إلكتروني آخر' : 'Switch to Another Email'),
                    ),
                    if (widget.onSwitchRole != null) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: widget.onSwitchRole,
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: Text(ar ? 'تبديل الدور (دكتور / معيد / طالب)' : 'Switch Role'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await SupabaseService.signOut();
                        await LocalDb.removeKv('cached_entitlements_v1');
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
                            title: Text(ar ? 'حذف الحساب والبدء من جديد' : 'Delete account permanently'),
                            content: Text(
                              ar
                                  ? 'سيتم حذف حسابك السحابي نهائيًا لتقدر تسجل بحساب جديد كدكتور أو معيد من البداية. متأكد؟'
                                  : 'Deletes your cloud account permanently so you can register fresh as Doctor or TA.',
                            ),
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
                                SnackBar(content: Text(ar ? 'تم حذف حسابك — تقدر دلوقتي تبدأ حساب جديد.' : 'Account deleted.')),
                              );
                              if (widget.onSwitchRole != null) {
                                widget.onSwitchRole!();
                              } else {
                                setState(() {});
                              }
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
                      ar ? 'سجّل الدخول أو أنشئ حسابًا جديدًا بضغطة واحدة' : 'Sign in or create an account in 1 tap',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _googleAuth(switchPicker: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: SajjilTheme.emeraldDark,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
                      label: Text(
                        ar ? 'المتابعة بحساب Google' : 'Continue with Google',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(height: 12),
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
                              _showEmailForm = !(_showEmailForm && !_isSignUp);
                              _isSignUp = false;
                              _msg = null;
                            }),
                            child: Text(ar ? 'دخول بالبريد' : 'Sign In'),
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
                              _showEmailForm = !(_showEmailForm && _isSignUp);
                              _isSignUp = true;
                              _msg = null;
                            }),
                            child: Text(ar ? 'إنشاء حساب جديد' : 'Create Account'),
                          ),
                        ),
                      ],
                    ),
                    if (_msg != null) ...[
                      const SizedBox(height: 12),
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
                    if (_showEmailForm) ...[
                      const SizedBox(height: 14),
                      const Divider(height: 1),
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
                                  await _loadMeta();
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
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(_isSignUp ? (ar ? 'إنشاء الحساب بالبريد' : 'Create Account') : (ar ? 'دخول بالبريد' : 'Sign In')),
                      ),
                    ],
                    const SizedBox(height: 10),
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
