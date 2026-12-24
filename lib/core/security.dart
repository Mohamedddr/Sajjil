import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'signal_v2.dart';

/// Security utilities for Sajjil:
/// 1. Rotating Dynamic QR payloads (changes every 10 seconds, signed with HMAC-SHA256)
/// 2. Compact BLE attendance packet encoding with device fingerprint tag
/// 3. Anti-cheat timing constants
class SajjilSecurity {
  static const int qrWindowSeconds = 10;
  static const int editCooldownMs = 180000; // 3 minutes before student can change bound ID
  static const int bleManufacturerId = 0x534A; // 'SJ' for Sajjil

  /// Generates a 4-digit random AT lecture code (1000..4999).
  static String generateLectureCode() {
    final rng = Random.secure();
    return (1000 + rng.nextInt(4000)).toString();
  }

  /// Generates a random hex session secret used to sign rotating QR & BR tokens.
  static String generateSessionSecret() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Current 10-second slot index.
  static int currentSlot([DateTime? now]) {
    final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return ms ~/ (qrWindowSeconds * 1000);
  }

  /// Remaining seconds in current 10-second QR slot.
  static int secondsLeftInSlot([DateTime? now]) {
    final sec = ((now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000) % qrWindowSeconds;
    return qrWindowSeconds - sec;
  }

  /// Computes a short 10-hex HMAC-SHA256 signature for (sessionId, code, slot).
  static String signQrSlot({
    required String sessionId,
    required String code,
    required String secret,
    required int slot,
  }) {
    final key = utf8.encode(secret);
    final msg = utf8.encode('$sessionId|$code|$slot');
    final digest = Hmac(sha256, key).convert(msg).toString();
    return digest.substring(0, 10);
  }

  /// Payload shown inside the professor's rotating QR code.
  /// Also embeds the current 12s HMAC BR token (`bslot` + `btok`) so scanned QR
  /// attendance uploads straight to `submit_proof_anywhere` (live AND offline!).
  static String buildQrPayload({
    required String sessionId,
    required String subjectName,
    required String code,
    required String secret,
  }) {
    final slot = currentSlot();
    final sig = signQrSlot(
      sessionId: sessionId,
      code: code,
      secret: secret,
      slot: slot,
    );
    final bslot = SignalV2.currentSlot();
    final btok = SignalV2.signToken(secret: secret, slot: bslot);
    return jsonEncode({
      'app': 'sajjil',
      'v': 1,
      'sid': sessionId,
      'sub': subjectName,
      'code': code,
      'slot': slot,
      'sig': sig,
      'bslot': bslot,
      'btok': btok,
    });
  }

  /// Payload for sharing a subject enroll QR code with students.
  static String buildSubjectShareQr({
    required String subjectId,
    required String subjectName,
    required String subjectCode,
  }) {
    return jsonEncode({
      'app': 'sajjil_sub',
      'v': 1,
      'id': subjectId,
      'name': subjectName,
      'code': subjectCode,
    });
  }

  /// Validates a scanned QR payload (allows ±20s clock drift for smooth scanning).
  static Map<String, dynamic>? parseQrPayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['app'] == 'sajjil_sub') return decoded;
      if (decoded['app'] != 'sajjil' || decoded['v'] != 1) return null;
      final slot = decoded['slot'];
      final sid = decoded['sid'];
      final code = decoded['code'];
      if (slot is! int || sid is! String || code is! String) return null;
      final nowSlot = currentSlot();
      if ((nowSlot - slot).abs() > 3) return null;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// Compact BLE manufacturer payload:
  /// Format: "SJ|<4-or-5 digit code>|<studentId>|<4-char deviceTag>"
  static String buildBleText({
    required String code,
    required String studentId,
    required String deviceId,
  }) {
    final tag = shortDeviceTag(deviceId);
    return 'SJ|$code|$studentId|$tag';
  }

  /// Parses incoming BLE payload from a student phone.
  static ({String code, String studentId, String deviceTag})? parseBleText(String raw) {
    final parts = raw.split('|');
    if (parts.length != 4 || parts[0] != 'SJ') return null;
    final code = parts[1].trim();
    final studentId = parts[2].trim();
    final tag = parts[3].trim();
    if (!RegExp(r'^\d{4,5}$').hasMatch(code)) return null;
    if (!RegExp(r'^\d{4,20}$').hasMatch(studentId)) return null;
    if (tag.isEmpty) return null;
    return (code: code, studentId: studentId, deviceTag: tag);
  }

  /// Deterministic 4-char tag hashed from the persistent device UUID.
  static String shortDeviceTag(String deviceId) {
    final h = sha256.convert(utf8.encode('sajjil:$deviceId')).toString();
    return h.substring(0, 4).toUpperCase();
  }
}
