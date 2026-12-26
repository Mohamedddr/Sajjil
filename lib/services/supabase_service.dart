import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/supabase_config.dart';

/// Complete live Supabase client wrapper for Sajjil (`ewnvyqsmrxtvszhogjtm`).
/// Every method fails gracefully offline so local SQLite always keeps working!
class SupabaseService {
  static bool _ready = false;

  static bool get isReady => _ready;
  static SupabaseClient? get client => _ready ? Supabase.instance.client : null;
  static User? get currentUser => client?.auth.currentUser;
  static bool get isSignedIn => currentUser != null;

  static Future<void> init() async {
    if (_ready) return;
    try {
      await Supabase.initialize(
        url: SajjilSupabaseConfig.url,
        publishableKey: SajjilSupabaseConfig.publishableKey,
      );
      _ready = true;
    } catch (e) {
      debugPrint('Supabase init deferred (offline?): $e');
    }
  }

  // ---- Auth ----
  static Future<AuthResponse> signIn(String email, String password) async {
    final c = client;
    if (c == null) throw StateError('لا يوجد اتصال بالسيرفر حاليًا');
    return c.auth.signInWithPassword(email: email.trim(), password: password);
  }

  static Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String fullName,
    String academicId = '',
    String role = 'student', // 'doctor' | 'assistant' | 'student'
  }) async {
    final c = client;
    if (c == null) throw StateError('لا يوجد اتصال بالسيرفر حاليًا');
    final safeRole = (role == 'doctor' || role == 'assistant') ? role : 'student';
    final res = await c.auth.signUp(
      email: email.trim().toLowerCase(),
      password: password,
      data: {
        'full_name': fullName.trim(),
        'role': safeRole,
      },
    );
    if (res.user != null && res.session != null) {
      await updateMyProfile(fullName: fullName, academicId: academicId);
    }
    return res;
  }

  /// Validates email format AND catches common typos (e.g. `gmal.com`, `yaho.com`)
  /// so real contactable emails are collected without forcing a slow confirmation email!
  static String? validateEmailWithTypoHint(String email, {bool ar = true}) {
    final clean = email.trim().toLowerCase();
    final re = RegExp(r'^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$');
    if (!re.hasMatch(clean)) {
      return ar
          ? 'اكتب بريد إلكتروني حقيقي وصحيح (مثال: name@gmail.com)'
          : 'Enter a valid email address (e.g. name@gmail.com)';
    }
    final domain = clean.split('@').last;
    const typos = {
      'gmal.com': 'gmail.com',
      'gmial.com': 'gmail.com',
      'gnail.com': 'gmail.com',
      'gamil.com': 'gmail.com',
      'gmail.co': 'gmail.com',
      'gmail.con': 'gmail.com',
      'gmai.com': 'gmail.com',
      'yaho.com': 'yahoo.com',
      'yahooo.com': 'yahoo.com',
      'yahoo.co': 'yahoo.com',
      'hotmal.com': 'hotmail.com',
      'hotmial.com': 'hotmail.com',
      'outlok.com': 'outlook.com',
      'outlook.co': 'outlook.com',
      'icloud.con': 'icloud.com',
    };
    final fix = typos[domain];
    if (fix != null) {
      return ar ? 'تأكد من كتابة الإيميل — هل تقصد @$fix ؟' : 'Check email spelling — did you mean @$fix?';
    }
    return null;
  }

  static Future<void> resetPassword(String email) async {
    final c = client;
    if (c == null) throw StateError('لا يوجد اتصال بالسيرفر حاليًا');
    await c.auth.resetPasswordForEmail(email.trim());
  }

  static Future<void> resendSignupCode(String email) async {
    final c = client;
    if (c == null) throw StateError('لا يوجد اتصال بالسيرفر حاليًا');
    await c.auth.resend(type: OtpType.signup, email: email.trim());
  }

  static Future<AuthResponse> verifyEmailOtp({
    required String email,
    required String token,
    required OtpType type,
  }) async {
    final c = client;
    if (c == null) throw StateError('لا يوجد اتصال بالسيرفر حاليًا');
    return c.auth.verifyOTP(
      email: email.trim(),
      token: token.trim(),
      type: type,
    );
  }

  static Future<UserResponse> updatePassword(String newPassword) async {
    final c = client;
    if (c == null) throw StateError('لا يوجد اتصال بالسيرفر حاليًا');
    return c.auth.updateUser(UserAttributes(password: newPassword));
  }

  /// Translates raw Supabase Auth errors into clear, human Egyptian Arabic / English.
  static String friendlyAuthError(Object e, {bool ar = true}) {
    final raw = e.toString().toLowerCase();
    if (raw.contains('over_email_send_rate_limit') || raw.contains('rate limit') || raw.contains('429')) {
      return ar
          ? 'وصلنا للحد الأقصى لإرسال الإيميلات مؤقتًا من السيرفر المجاني. استنى شوية وجرب تاني (أو ركّب SMTP خاص في Supabase عشان يبعت بسرعة وبلا حدود).'
          : 'Email send rate limit reached temporarily. Please wait a bit and try again.';
    }
    if (raw.contains('email_not_confirmed') || raw.contains('email not confirmed')) {
      return ar
          ? 'الإيميل ده متسجّل فعلًا بس لسه ما اتأكدش. اضغط «عندي كود تأكيد» عشان تدخله وتفعّل حسابك.'
          : 'This email is not confirmed yet. Tap "Enter confirmation code" to verify it.';
    }
    if (raw.contains('invalid login credentials') || raw.contains('invalid_credentials')) {
      return ar
          ? 'الإيميل أو كلمة المرور غير صحيحة. راجعهم أو اضغط «نسيت كلمة المرور؟».'
          : 'Invalid email or password.';
    }
    if (raw.contains('user already registered') || raw.contains('user_already_exists') || raw.contains('already exists')) {
      return ar
          ? 'الإيميل ده متسجّل قبل كده. ادخل من تبويب «تسجيل دخول» أو اعمل استعادة كلمة المرور.'
          : 'Email already registered. Try signing in instead.';
    }
    if (raw.contains('otp_expired') || raw.contains('token has expired') || raw.contains('invalid otp') || raw.contains('token is expired')) {
      return ar
          ? 'الكود غير صحيح أو انتهت صلاحيته. اطلب كود جديد وجرب تاني.'
          : 'Code is invalid or expired. Request a new one.';
    }
    if (raw.contains('weak_password') || raw.contains('password should be at least')) {
      return ar
          ? 'كلمة المرور ضعيفة — اكتب 6 حروف أو أرقام على الأقل.'
          : 'Password is too weak (minimum 6 characters).';
    }
    if (raw.contains('socketexception') || raw.contains('failed host lookup') || raw.contains('timeout') || raw.contains('لا يوجد اتصال')) {
      return ar
          ? 'مفيش اتصال بالإنترنت حاليًا — تأكد من النت أو كمّل أوفلاين.'
          : 'No internet connection right now.';
    }
    if (raw.contains('same_password') || raw.contains('should be different from the old password')) {
      return ar
          ? 'كلمة المرور الجديدة لازم تكون مختلفة عن القديمة.'
          : 'New password must differ from the old password.';
    }
    return ar ? 'حصل خطأ غير متوقع، حاول تاني بعد شوية.' : e.toString();
  }

  /// Native Google Sign-In via Supabase `signInWithIdToken` (no browser redirect loops!).
  /// Set [forceAccountPicker] true when switching Google accounts so the picker always opens.
  static Future<AuthResponse?> signInWithGoogle({bool forceAccountPicker = false}) async {
    final c = client;
    if (c == null) throw StateError('لا يوجد اتصال بالسيرفر حاليًا');
    final googleSignIn = GoogleSignIn(
      serverClientId: SajjilSupabaseConfig.googleWebClientId,
    );
    if (forceAccountPicker) {
      try {
        await googleSignIn.signOut();
      } catch (_) {}
    }
    final googleUser = await googleSignIn.signIn();
    if (googleUser == null) return null; // User cancelled picker
    final googleAuth = await googleUser.authentication;
    final idToken = googleAuth.idToken;
    final accessToken = googleAuth.accessToken;
    if (idToken == null || idToken.isEmpty) {
      throw StateError('تعذّر استلام رمز التحقق من Google.');
    }
    return c.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
      accessToken: accessToken,
    );
  }

  /// Claims initial role ('professor'|'assistant'|'student') right after first Google Sign-In
  /// so new doctors/TAs get their real server role & Founding Promo automatically.
  static Future<Map<String, dynamic>?> claimOnboardingRole({
    required String role,
    String fullName = '',
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    final dbRole = role == 'professor' ? 'doctor' : (role == 'assistant' ? 'assistant' : 'student');
    try {
      final res = await c.rpc('claim_onboarding_role', params: {
        'p_role': dbRole,
        'p_full_name': fullName.trim(),
      }).timeout(const Duration(seconds: 10));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  /// Switches an authenticated Doctor <-> TA (`doctor` <-> `assistant`) while KEEPING
  /// the exact same account, subjects, and cloud data intact!
  static Future<Map<String, dynamic>?> switchStaffRole(String role) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    final dbRole = (role == 'professor' || role == 'doctor') ? 'doctor' : 'assistant';
    try {
      final res = await c.rpc('switch_staff_role', params: {
        'p_new_role': dbRole,
      }).timeout(const Duration(seconds: 10));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  /// Enforces two-way anti-proxy binding (1 Student ID <-> 1 Phone) on Supabase.
  static Future<Map<String, dynamic>?> registerStudentDevice({
    required String studentId,
    required String deviceTag,
  }) async {
    final c = client;
    if (c == null) return null;
    try {
      final res = await c.rpc('register_student_device', params: {
        'p_student_id': studentId.trim(),
        'p_device_tag': deviceTag.trim(),
      }).timeout(const Duration(seconds: 10));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  /// Allows professor/admin to release a student's server device lock when they buy a new phone.
  static Future<bool> unbindStudentDevice(String studentId) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      final res = await c.rpc('doctor_unbind_student_device', params: {
        'p_student_id': studentId.trim(),
      }).timeout(const Duration(seconds: 10));
      return res is Map && res['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Translates server proof/device-lock rejection codes into clear Egyptian Arabic or English.
  static String friendlyProofRejectReason(String? reason, {bool ar = true}) {
    switch ((reason ?? '').trim()) {
      case 'device_used_by_another_student':
        return ar
            ? 'هذا الموبايل سجّل حضور لطالب تاني — ممنوع تسجيل حضور زميلك من نفس الجهاز!'
            : 'This device already checked in another student.';
      case 'student_bound_to_other_device':
        return ar
            ? 'الرقم الجامعي ده مربوط بموبايل تاني حاليًا — تقدر تنقله بعد 7 أيام أو اطلب من الدكتور «فك ربط الجهاز».'
            : 'Student ID is bound to another device (ask professor to unbind).';
      case 'outside_broadcast_window':
        return ar ? 'توقيت الإشارة خارج وقت بث المحاضرة.' : 'Signal captured outside broadcast window.';
      case 'window_expired':
        return ar ? 'انتهت مهلة رفع الإثبات لهذه المحاضرة.' : 'Proof upload window expired.';
      case 'hop_limit_exceeded':
        return ar ? 'تجاوزت حد قفزات إعادة البث المسموح للمحاضرة.' : 'Relay hop limit exceeded.';
      case 'removed_by_doctor':
        return ar ? 'الدكتور استبعد هذا التسجيل من الكشف.' : 'Removed by professor.';
      case 'bad_timestamp':
        return ar ? 'توقيت الهاتف غير مضبوط — اضبط الساعة وحاول تاني.' : 'Phone clock mismatch.';
      default:
        return ar ? 'تعذّر اعتماد الإثبات من السيرفر.' : 'Rejected by server.';
    }
  }

  static Future<void> signOut() async {
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await client?.auth.signOut();
  }

  static Future<void> deleteMyAccount() async {
    final c = client;
    if (c == null) return;
    await c.rpc('delete_my_account');
    await c.auth.signOut();
  }

  // ---- User Profile ----
  static Future<Map<String, dynamic>?> fetchMyProfile() async {
    final c = client;
    final u = currentUser;
    if (c == null || u == null) return null;
    try {
      return await c.from('profiles').select().eq('id', u.id).maybeSingle().timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    }
  }

  static Future<bool> updateMyProfile({
    String? fullName,
    String? academicId,
    String? bio,
    String? phone,
    String? deviceTag,
  }) async {
    final c = client;
    final u = currentUser;
    if (c == null || u == null) return false;
    final data = <String, dynamic>{};
    if (fullName != null) data['full_name'] = fullName.trim();
    if (academicId != null) data['academic_id'] = academicId.trim();
    if (bio != null) data['bio'] = bio.trim();
    if (phone != null) data['phone'] = phone.trim();
    if (deviceTag != null) data['device_tag'] = deviceTag.trim();
    if (data.isEmpty) return true;
    try {
      await c.from('profiles').update(data).eq('id', u.id).timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---- Professor Cloud Sync: Subjects, Share Codes, Adjustments, Surveys, Excuses ----
  /// Mirrors a local subject into `public.subjects` using the exact same UUID
  /// and returns its real `share_code` so students can scan QR & receive Bonus/Surveys/Excuses!
  static Future<String?> ensureSubjectSynced({
    required String subjectId,
    required String name,
    required String code,
  }) async {
    final c = client;
    final u = currentUser;
    if (c == null || u == null) return null;
    try {
      await c.from('subjects').upsert({
        'id': subjectId,
        'owner': u.id,
        'name': name.trim(),
        'code': code.trim().toUpperCase(),
        'deleted': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'id').timeout(const Duration(seconds: 12));
      final row = await c.from('subjects').select('share_code').eq('id', subjectId).maybeSingle();
      return row?['share_code'] as String?;
    } catch (e) {
      debugPrint('ensureSubjectSynced error: $e');
      return null;
    }
  }

  static Future<bool> pushEnrollment({
    required String subjectId,
    required String studentId,
    required String name,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      await c.from('enrollments').upsert({
        'subject_id': subjectId,
        'student_id': studentId.trim(),
        'name': name.trim(),
        'deleted': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'subject_id,student_id').timeout(const Duration(seconds: 12));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Bulk-pushes an imported Excel roster in chunks so students automatically see
  /// the subject by their University ID!
  static Future<int> pushEnrollmentsBulk({
    required String subjectId,
    required String subjectName,
    required String subjectCode,
    required List<Map<String, String>> students,
  }) async {
    final c = client;
    if (c == null || !isSignedIn || students.isEmpty) return 0;
    try {
      await ensureSubjectSynced(subjectId: subjectId, name: subjectName, code: subjectCode);
      final nowIso = DateTime.now().toUtc().toIso8601String();
      int pushed = 0;
      for (var i = 0; i < students.length; i += 200) {
        final chunk = students.sublist(i, (i + 200).clamp(0, students.length));
        final payload = chunk
            .map((s) => {
                  'subject_id': subjectId,
                  'student_id': (s['id'] ?? '').trim(),
                  'name': (s['name'] ?? '').trim(),
                  'deleted': false,
                  'updated_at': nowIso,
                })
            .where((r) => '${r['student_id']}'.length >= 4)
            .toList();
        if (payload.isEmpty) continue;
        await c
            .from('enrollments')
            .upsert(payload, onConflict: 'subject_id,student_id')
            .timeout(const Duration(seconds: 25));
        pushed += payload.length;
      }
      return pushed;
    } catch (e) {
      debugPrint('pushEnrollmentsBulk deferred: $e');
      return 0;
    }
  }

  /// Mirrors student deletions (`deleteStudent` / `deleteAllStudents`) to Supabase `enrollments`.
  static Future<bool> deleteEnrollmentsRemote({
    required String subjectId,
    List<String>? studentIds,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      if (studentIds == null) {
        await c
            .from('enrollments')
            .update({'deleted': true, 'updated_at': nowIso})
            .eq('subject_id', subjectId)
            .timeout(const Duration(seconds: 15));
      } else if (studentIds.isNotEmpty) {
        for (var i = 0; i < studentIds.length; i += 200) {
          final chunk = studentIds.sublist(i, (i + 200).clamp(0, studentIds.length));
          await c
              .from('enrollments')
              .update({'deleted': true, 'updated_at': nowIso})
              .eq('subject_id', subjectId)
              .inFilter('student_id', chunk)
              .timeout(const Duration(seconds: 15));
        }
      }
      return true;
    } catch (e) {
      debugPrint('deleteEnrollmentsRemote deferred: $e');
      return false;
    }
  }

  /// Anonymous student RPC: fetches every subject where the professor enrolled [studentId].
  static Future<List<Map<String, dynamic>>> fetchStudentEnrolledSubjects(String studentId) async {
    final c = client;
    if (c == null) return [];
    final clean = studentId.replaceAll(RegExp(r'\D'), '');
    if (clean.length < 4) return [];
    try {
      final res = await c.rpc('student_my_subjects', params: {
        'p_student_id': clean,
      }).timeout(const Duration(seconds: 12));
      if (res is List) {
        return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('fetchStudentEnrolledSubjects error: $e');
    }
    return [];
  }

  static Future<bool> pushAdjustment({
    required String id,
    required String subjectId,
    required String subjectName,
    required String subjectCode,
    required String studentId,
    required num points,
    required String reason,
  }) async {
    final c = client;
    final u = currentUser;
    if (c == null || u == null) return false;
    try {
      await ensureSubjectSynced(subjectId: subjectId, name: subjectName, code: subjectCode);
      await c.from('adjustments').upsert({
        'id': id,
        'subject_id': subjectId,
        'student_id': studentId.trim(),
        'created_by': u.id,
        'points': points,
        'reason': reason.trim(),
        'status': 'active',
        'deleted': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'id').timeout(const Duration(seconds: 12));
      return true;
    } catch (e) {
      debugPrint('pushAdjustment error: $e');
      return false;
    }
  }

  /// Bulk-pushes bonus/minus adjustments in chunks of 200 (1 fast request instead of N!).
  static Future<int> pushAdjustmentsBulk({
    required String subjectId,
    required String subjectName,
    required String subjectCode,
    required List<Map<String, dynamic>> items, // [{id, student_id, points, reason}]
  }) async {
    final c = client;
    final u = currentUser;
    if (c == null || u == null || items.isEmpty) return 0;
    try {
      await ensureSubjectSynced(subjectId: subjectId, name: subjectName, code: subjectCode);
      final nowIso = DateTime.now().toUtc().toIso8601String();
      int pushed = 0;
      for (var i = 0; i < items.length; i += 200) {
        final chunk = items.sublist(i, (i + 200).clamp(0, items.length));
        final payload = chunk
            .map((e) => {
                  'id': '${e['id']}',
                  'subject_id': subjectId,
                  'student_id': '${e['student_id']}'.trim(),
                  'created_by': u.id,
                  'points': e['points'],
                  'reason': '${e['reason'] ?? ''}'.trim(),
                  'status': 'active',
                  'deleted': false,
                  'updated_at': nowIso,
                })
            .toList();
        await c.from('adjustments').upsert(payload, onConflict: 'id').timeout(const Duration(seconds: 20));
        pushed += payload.length;
      }
      return pushed;
    } catch (e) {
      debugPrint('pushAdjustmentsBulk deferred: $e');
      return 0;
    }
  }

  static Future<bool> deleteAdjustmentRemote(String id) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      await c.from('adjustments').update({
        'deleted': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> fetchProfSurveys(String subjectId) async {
    final c = client;
    if (c == null || !isSignedIn) return [];
    try {
      final rows = await c
          .from('surveys')
          .select('id,title,questions,active,created_at')
          .eq('subject_id', subjectId)
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 12));
      return (rows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<bool> createSurveyRemote({
    required String subjectId,
    required String subjectName,
    required String subjectCode,
    required String title,
    required List<String> options,
  }) async {
    final c = client;
    final u = currentUser;
    if (c == null || u == null) return false;
    try {
      await ensureSubjectSynced(subjectId: subjectId, name: subjectName, code: subjectCode);
      await c.from('surveys').insert({
        'subject_id': subjectId,
        'owner': u.id,
        'title': title.trim(),
        'questions': [
          {'q': title.trim(), 'options': options},
        ],
        'active': true,
      }).timeout(const Duration(seconds: 12));
      return true;
    } catch (e) {
      debugPrint('createSurveyRemote error: $e');
      return false;
    }
  }

  static Future<void> toggleSurveyActive(String surveyId, bool active) async {
    final c = client;
    if (c == null || !isSignedIn) return;
    try {
      await c.from('surveys').update({'active': active}).eq('id', surveyId);
    } catch (_) {}
  }

  static Future<Map<String, int>> fetchSurveyResults(String surveyId) async {
    final c = client;
    if (c == null || !isSignedIn) return {};
    try {
      final rows = await c.from('survey_responses').select('answers').eq('survey_id', surveyId);
      final counts = <String, int>{};
      for (final r in (rows as List)) {
        final ans = (r as Map)['answers'];
        if (ans is Map && ans['choice'] != null) {
          final key = '${ans['choice']}';
          counts[key] = (counts[key] ?? 0) + 1;
        }
      }
      return counts;
    } catch (_) {
      return {};
    }
  }

  static Future<int> fetchPendingExcusesCount() async {
    final c = client;
    if (c == null || !isSignedIn) return 0;
    try {
      final res = await c.from('excuses').select('id').eq('status', 'pending').timeout(const Duration(seconds: 8));
      return (res as List).length;
    } catch (_) {
      return 0;
    }
  }

  // ---- Anonymous Student RPCs (ZERO Auth MAU burn!) ----
  static Future<Map<String, dynamic>?> submitProofAnywhere({
    required String lectureCode,
    required String studentId,
    required String studentName,
    required int slot,
    required String token,
    required int hop,
    required String deviceTag,
  }) async {
    final c = client;
    if (c == null) return null;
    try {
      final res = await c.rpc('submit_proof_anywhere', params: {
        'p_lecture_code': lectureCode,
        'p_student_id': studentId,
        'p_student_name': studentName,
        'p_slot': slot,
        'p_token': token,
        'p_hop': hop,
        'p_device_tag': deviceTag,
      }).timeout(const Duration(seconds: 15));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>?> joinSubjectByShareCode({
    required String shareCode,
    required String studentId,
    required String studentName,
  }) async {
    final c = client;
    if (c == null) return null;
    try {
      final res = await c.rpc('student_join_share', params: {
        'p_share_code': shareCode.trim(),
        'p_student_id': studentId.trim(),
        'p_name': studentName.trim(),
      }).timeout(const Duration(seconds: 15));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  static Future<List<Map<String, dynamic>>> fetchStudentAdjustments({
    required String shareCode,
    required String studentId,
  }) async {
    final c = client;
    if (c == null) return [];
    try {
      final res = await c.rpc('student_my_adjustments', params: {
        'p_share_code': shareCode,
        'p_student_id': studentId,
      }).timeout(const Duration(seconds: 15));
      if (res is List) {
        return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    return [];
  }

  /// Fetches EVERY bonus/minus entry across ALL courses by University ID (no manual QR join needed!).
  static Future<List<Map<String, dynamic>>> fetchAllStudentAdjustments(String studentId) async {
    final c = client;
    if (c == null) return [];
    final clean = studentId.replaceAll(RegExp(r'\D'), '');
    if (clean.length < 4) return [];
    try {
      final res = await c.rpc('student_all_my_adjustments', params: {
        'p_student_id': clean,
      }).timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  /// Fetches live status & doctor reply for every excuse submitted by [studentId].
  static Future<List<Map<String, dynamic>>> fetchStudentMyExcuses(String studentId) async {
    final c = client;
    if (c == null) return [];
    final clean = studentId.replaceAll(RegExp(r'\D'), '');
    if (clean.length < 4) return [];
    try {
      final res = await c.rpc('student_my_excuses', params: {
        'p_student_id': clean,
      }).timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  static Future<bool> submitStudentExcuse({
    required String shareCode,
    required String studentId,
    required String studentName,
    required String excuseType,
    required String details,
  }) async {
    final c = client;
    if (c == null) return false;
    try {
      final res = await c.rpc('student_submit_excuse', params: {
        'p_share_code': shareCode,
        'p_student_id': studentId,
        'p_student_name': studentName,
        'p_excuse_type': excuseType,
        'p_details': details,
      }).timeout(const Duration(seconds: 15));
      return res is Map && res['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> fetchStudentSurveys({
    required List<String> shareCodes,
    required String studentId,
  }) async {
    final c = client;
    if (c == null || shareCodes.isEmpty) return [];
    try {
      final res = await c.rpc('student_list_surveys', params: {
        'p_share_codes': shareCodes,
        'p_student_id': studentId,
      }).timeout(const Duration(seconds: 15));
      if (res is List) {
        return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    return [];
  }

  /// Fetches EVERY active survey across ALL courses where [studentId] is enrolled (no QR join needed!).
  static Future<List<Map<String, dynamic>>> fetchAllStudentSurveys(String studentId) async {
    final c = client;
    if (c == null) return [];
    final clean = studentId.replaceAll(RegExp(r'\D'), '');
    if (clean.length < 4) return [];
    try {
      final res = await c.rpc('student_all_my_surveys', params: {
        'p_student_id': clean,
      }).timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  /// Syncs a doctor's attendance removal to Supabase `public.removed_attendance`
  /// so late offline proofs cannot silently re-add the removed student!
  static Future<bool> pushRemovedAttendance({
    required String sessionId,
    required String studentId,
  }) async {
    final c = client;
    final u = currentUser;
    if (c == null || u == null) return false;
    try {
      await c.from('removed_attendance').upsert({
        'session_id': sessionId,
        'student_id': studentId.trim(),
        'removed_by': u.id,
        'removed_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'session_id,student_id').timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---- Partner Courses & Training Directory (non-intrusive indirect ads!) ----
  static Future<List<Map<String, dynamic>>> fetchPartnerCourses({
    String query = '',
    String category = '',
  }) async {
    final c = client;
    if (c == null) return [];
    try {
      final res = await c.rpc('list_partner_courses', params: {
        'p_query': query.trim(),
        'p_category': category.trim(),
      }).timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  static Future<void> trackCourseClick(String courseId) async {
    final c = client;
    if (c == null) return;
    try {
      await c.rpc('track_course_click', params: {'p_course_id': courseId});
    } catch (_) {}
  }

  /// Compact public RPC: returns official Egyptian universities & nested faculties in 1 tiny payload.
  static Future<List<Map<String, dynamic>>> fetchUniversitiesCatalog() async {
    final c = client;
    if (c == null) return [];
    try {
      final res = await c.rpc('list_universities_catalog').timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  static Future<bool> answerSurvey({
    required String surveyId,
    required String studentId,
    required Map<String, dynamic> answers,
  }) async {
    final c = client;
    if (c == null) return false;
    try {
      final res = await c.rpc('student_answer_survey', params: {
        'p_survey_id': surveyId,
        'p_student_id': studentId,
        'p_answers': answers,
      }).timeout(const Duration(seconds: 15));
      return res is Map && res['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>?> syncOfflineSession({
    required String remoteSubjectId,
    required String code,
    required String secret,
    required DateTime startedAt,
    DateTime? endedAt,
    required int maxHops,
    required int windowHours,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.rpc('sync_offline_session', params: {
        'p_subject_id': remoteSubjectId,
        'p_code': code,
        'p_secret': secret,
        'p_started_at': startedAt.toUtc().toIso8601String(),
        'p_ended_at': endedAt?.toUtc().toIso8601String(),
        'p_max_hops': maxHops,
        'p_proof_window_hours': windowHours,
      }).timeout(const Duration(seconds: 25));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  /// Idempotent live/offline session upsert + retroactive matching of waiting proofs!
  static Future<Map<String, dynamic>?> upsertLiveSession({
    required String sessionId,
    required String subjectId,
    required String subjectName,
    required String subjectCode,
    required String code,
    required String secret,
    required DateTime startedAt,
    DateTime? endedAt,
    required int maxHops,
    required int windowHours,
    required bool liveActive,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      await ensureSubjectSynced(subjectId: subjectId, name: subjectName, code: subjectCode);
      final res = await c.rpc('upsert_live_session', params: {
        'p_session_id': sessionId,
        'p_subject_id': subjectId,
        'p_code': code,
        'p_secret': secret,
        'p_started_at': startedAt.toUtc().toIso8601String(),
        'p_ended_at': endedAt?.toUtc().toIso8601String(),
        'p_max_hops': maxHops,
        'p_proof_window_hours': windowHours,
        'p_live_active': liveActive,
      }).timeout(const Duration(seconds: 15));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint('upsertLiveSession deferred: $e');
    }
    return null;
  }

  /// Real-time doctor pull of every verified student proof for [sessionId].
  static Future<List<Map<String, dynamic>>?> pullLiveProofs(String sessionId) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.rpc('pull_live_proofs', params: {
        'p_session_id': sessionId,
      }).timeout(const Duration(seconds: 10));
      if (res is List) {
        return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      return [];
    } catch (_) {
      return null;
    }
  }

  /// Returns count of student proofs parked in `pending_offline_proofs` waiting for this doctor.
  static Future<int> fetchDoctorWaitingProofsCount() async {
    final c = client;
    if (c == null || !isSignedIn) return 0;
    try {
      final res = await c.rpc('doctor_waiting_proofs_summary').timeout(const Duration(seconds: 8));
      if (res is List) {
        int sum = 0;
        for (final row in res) {
          if (row is Map) {
            sum += ((row['waiting'] ?? row['count'] ?? row['waiting_count'] ?? 0) as num).toInt();
          }
        }
        return sum;
      }
      if (res is Map) {
        return ((res['total'] ?? res['waiting'] ?? 0) as num).toInt();
      }
    } catch (_) {}
    return 0;
  }

  // ---- Private Grade Drop (Doctor -> Student by University ID) ----
  static Future<Map<String, dynamic>?> publishGradeSheet({
    required String subjectId,
    required String subjectName,
    required String subjectCode,
    required String title,
    required num maxScore,
    required List<Map<String, dynamic>> rows,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      await ensureSubjectSynced(subjectId: subjectId, name: subjectName, code: subjectCode);
      final res = await c.rpc('publish_grade_sheet', params: {
        'p_subject_id': subjectId,
        'p_title': title.trim(),
        'p_max_score': maxScore,
        'p_rows': rows,
      }).timeout(const Duration(seconds: 25));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint('publishGradeSheet error: $e');
    }
    return null;
  }

  static Future<List<Map<String, dynamic>>> listSubjectGradeSheets(String subjectId) async {
    final c = client;
    if (c == null || !isSignedIn) return [];
    try {
      final res = await c.rpc('list_subject_grade_sheets', params: {
        'p_subject_id': subjectId,
      }).timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  static Future<bool> deleteGradeSheet(String sheetId) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      await c.rpc('delete_grade_sheet', params: {'p_sheet_id': sheetId});
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> fetchStudentGrades(String studentId) async {
    final c = client;
    if (c == null) return [];
    final clean = studentId.replaceAll(RegExp(r'\D'), '');
    if (clean.length < 4) return [];
    try {
      final res = await c.rpc('student_my_grades', params: {'p_student_id': clean}).timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  static Future<List<Map<String, dynamic>>> fetchSubjectGradeEntries(String subjectId) async {
    final c = client;
    if (c == null || !isSignedIn) return [];
    try {
      final res = await c.rpc('fetch_subject_grade_entries', params: {
        'p_subject_id': subjectId,
      }).timeout(const Duration(seconds: 15));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  // ---- Lecture Alerts & Targeted Student Messages ----
  static Future<bool> announceLectureAlert({
    required String subjectId,
    required String subjectName,
    required String subjectCode,
    required String kind, // 'cancelled' | 'delayed' | 'info'
    required String message,
    List<String>? targetStudentIds,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      await ensureSubjectSynced(subjectId: subjectId, name: subjectName, code: subjectCode);
      final cleanTargets = targetStudentIds
          ?.map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final res = await c.rpc('announce_lecture_alert', params: {
        'p_subject_id': subjectId,
        'p_kind': kind,
        'p_message': message.trim(),
        'p_target_student_ids': (cleanTargets != null && cleanTargets.isNotEmpty) ? cleanTargets : null,
      }).timeout(const Duration(seconds: 12));
      return res is Map && res['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> fetchStudentAnnouncements(String studentId) async {
    final c = client;
    if (c == null) return [];
    final clean = studentId.replaceAll(RegExp(r'\D'), '');
    if (clean.length < 4) return [];
    try {
      final res = await c.rpc('student_my_announcements', params: {'p_student_id': clean}).timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  // ---- Post-Lecture Info Notes (AI-ready anonymous summary + profanity screen) ----
  static Future<bool> submitLectureNote({
    required String lectureCode,
    required String studentId,
    required String body,
  }) async {
    final c = client;
    if (c == null) return false;
    try {
      final res = await c.rpc('submit_lecture_note', params: {
        'p_lecture_code': lectureCode.replaceAll(RegExp(r'\D'), ''),
        'p_student_id': studentId.replaceAll(RegExp(r'\D'), ''),
        'p_body': body.trim(),
      }).timeout(const Duration(seconds: 12));
      return res is Map && res['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>?> fetchLectureNotesDigest(String lectureCode) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.rpc('get_lecture_notes_digest', params: {
        'p_lecture_code': lectureCode.replaceAll(RegExp(r'\D'), ''),
      }).timeout(const Duration(seconds: 12));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>?> fetchAppConfig() async {
    final c = client;
    if (c == null) return null;
    try {
      final res = await c.rpc('get_app_config').timeout(const Duration(seconds: 10));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  /// Fetches live doctor/user entitlements (promo, grace days, overrides, AI Pro status).
  static Future<Map<String, dynamic>?> fetchMyEntitlements() async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.rpc('get_my_entitlements').timeout(const Duration(seconds: 10));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint('fetchMyEntitlements deferred: $e');
    }
    return null;
  }

  /// Fetches live weighted AI credit quota (true daily rollover + transparent monthly balance!).
  static Future<Map<String, dynamic>?> fetchMyAiQuota() async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.rpc('ai_get_my_quota').timeout(const Duration(seconds: 10));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  // ---- Doctor Subject Remote Rename / Delete Sync ----
  static Future<bool> renameSubjectRemote({
    required String subjectId,
    required String name,
    required String code,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      await c.from('subjects').update({
        'name': name.trim(),
        'code': code.trim().toUpperCase(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', subjectId).timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> deleteSubjectRemote(String subjectId) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      await c.from('subjects').update({
        'deleted': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', subjectId).timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---- Doctor Self-Service Cloud Backup & Restore (`public.archives`) ----
  static Future<Map<String, dynamic>?> saveDoctorCloudBackup({
    String label = '',
    required Map<String, dynamic> payload,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.rpc('doctor_save_backup', params: {
        'p_label': label.trim(),
        'p_payload': payload,
      }).timeout(const Duration(seconds: 25));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint('saveDoctorCloudBackup error: $e');
    }
    return null;
  }

  static Future<List<Map<String, dynamic>>> listDoctorCloudBackups() async {
    final c = client;
    if (c == null || !isSignedIn) return [];
    try {
      final res = await c.rpc('doctor_list_backups').timeout(const Duration(seconds: 12));
      if (res is List) return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    return [];
  }

  static Future<Map<String, dynamic>?> getDoctorCloudBackup(String id) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.rpc('doctor_get_backup', params: {'p_id': id}).timeout(const Duration(seconds: 20));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  static Future<bool> deleteDoctorCloudBackup(String id) async {
    final c = client;
    if (c == null || !isSignedIn) return false;
    try {
      await c.rpc('doctor_delete_backup', params: {'p_id': id}).timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Logs an unmatched or user-flagged Prof prompt for continuous training in Admin OS.
  static Future<bool> logAiLearningEvent({
    required String prompt,
    String aiReply = '',
    String outcome = 'needs_training',
    String feedback = '',
  }) async {
    final c = client;
    if (c == null || !isSignedIn || prompt.trim().isEmpty) return false;
    try {
      final res = await c.rpc('log_ai_learning_event', params: {
        'p_prompt': prompt.trim(),
        'p_ai_reply': aiReply.trim(),
        'p_outcome': outcome,
        'p_feedback': feedback.trim(),
      }).timeout(const Duration(seconds: 8));
      return res is Map && res['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Optional live AI call via Supabase Edge Function `sajjil-assistant` (Gemini Flash).
  /// Returns null cleanly if the Edge Function isn't deployed yet or user is offline.
  static Future<Map<String, dynamic>?> invokeAiAssistant({
    required String mode, // 'ask' | 'summarize_notes' | 'ai_pro_agent'
    required String prompt,
    Map<String, dynamic>? contextData,
    List<Map<String, String>>? history,
  }) async {
    final c = client;
    if (c == null || !isSignedIn) return null;
    try {
      final res = await c.functions.invoke(
        'sajjil-assistant',
        body: {
          'mode': mode,
          'prompt': prompt.trim(),
          if (contextData != null) 'context': contextData,
          if (history != null && history.isNotEmpty) 'history': history,
        },
      ).timeout(const Duration(seconds: 25));
      if (res.data is Map) return Map<String, dynamic>.from(res.data as Map);
    } catch (e) {
      debugPrint('AI Edge Function unavailable (using local mode): $e');
    }
    return null;
  }
}
