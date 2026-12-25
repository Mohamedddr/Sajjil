import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

enum LectureMode { unknown, at, br }

class DetectedCode {
  final LectureMode mode;
  final String normalizedCode;
  final int maxHops; // 0, 1, 2, 3, 5, 9 (unlimited cap)
  final bool isValid;

  const DetectedCode({
    required this.mode,
    required this.normalizedCode,
    required this.maxHops,
    required this.isValid,
  });
}

class SigV2Packet {
  final bool isStudent; // true = AT (student -> prof), false = BR (prof/relay -> students)
  final String studentId;
  final String code;
  final int hop;
  final int accIndex; // index into SignalV2.windowOptionsHours (0..5)
  final String tokenHex8;

  const SigV2Packet({
    required this.isStudent,
    this.studentId = '',
    required this.code,
    this.hop = 0,
    this.accIndex = 0,
    this.tokenHex8 = '',
  });
}

/// Sajjil Isolated Signal v2 Protocol (100% separate from Mawgood / Radar Prof!):
///   - Manufacturer ID: `0x534A` ('SJ') — NEVER collides with `0xFFFF` in the same hall!
///   - Android prefixes: `SA` (Student Attend) / `SB` (Sajjil Broadcast)
///   - iOS v2 128-bit UUID magic bytes: `[0x53, 0x4A]` ('SJ') — NEVER collides with `RP` (`0x52, 0x50`)!
///
/// 1. AT Mode — 4-digit codes (1000–4999)
///    - Android mfgData (0x534A): "SA<studentId><code4>"
///    - iOS SigV2 128-bit UUID: [0x53,0x4A,0x11, len, bcd(id,8), bcd(code4,2), 0, crc8]
///
/// 2. BR Mode — 5-digit codes (30000–89999) — FIRST digit encodes max relay hops!
///      3xxxx -> 0 hops (no relay, small room)
///      4xxxx -> 1 hop
///      5xxxx -> 2 hops (normal hall)
///      6xxxx -> 3 hops
///      7xxxx -> 5 hops (large hall)
///      8xxxx -> unlimited (practical cap 9, huge amphitheater)
///    - Android mfgData (0x534A, 17 bytes): "SB<code5><hop0-9><acc0-5><token8hex>"
///    - iOS SigV2 128-bit UUID: [0x53,0x4A,0x12, code24, (hop<<4)|acc, tok4, 0,0,0, 0, crc8]
///    - Proof window hours (`acc` 0..5) is carried INSIDE the BLE packet so students
///      always know the exact deadline even with zero internet!
///    - Token rotates every 12 seconds: HMAC-SHA256(secret, windowIndex).substring(0, 8)
class SignalV2 {
  static const int rotationSeconds = 12;
  static const int relayDurationSeconds = 60;
  static const int studentBroadcastMinutes = 5;
  static const int manufacturerId = 0x534A; // 'SJ' — isolated to Sajjil only!
  static const int sajjilManufacturerId = 0x534A;
  static const int magicByte0 = 0x53; // 'S'
  static const int magicByte1 = 0x4A; // 'J'

  /// Acceptance window hours indexed by `acc` (0..5).
  static const List<int> windowOptionsHours = [12, 24, 48, 72, 168, 336];
  static const List<int> hopOptions = [0, 1, 2, 3, 5, 9]; // 9 = unlimited practical cap

  static final RegExp brPattern = RegExp(r'^SB(\d{5})([0-9])([0-5])([0-9a-f]{8})$');
  static final RegExp atPattern = RegExp(r'^SA(\d{5,16})(\d{4})$');

  static int accIndexForHours(int hours) {
    final idx = windowOptionsHours.indexOf(hours);
    return idx < 0 ? 0 : idx;
  }

  static int hoursForAccIndex(int idx) => windowOptionsHours[idx.clamp(0, windowOptionsHours.length - 1)];

  /// Generates a 4-digit AT code (1000..4999).
  static String generateAtCode() => (1000 + Random.secure().nextInt(4000)).toString();

  /// Generates a 5-digit BR code (30000..89999) matching Mawgood's exact prefix rule.
  static String generateBrCode({int maxHops = 2}) {
    final rng = Random.secure();
    final lead = switch (maxHops) {
      0 => 3,
      1 => 4,
      2 => 5,
      3 => 6,
      5 => 7,
      _ => 8, // unlimited (practical cap 9)
    };
    return (lead * 10000 + rng.nextInt(10000)).toString();
  }

  /// Auto-detects AT vs BR mode & maxHops straight from the code typed by the student.
  static DetectedCode detectFromCode(String raw) {
    final clean = raw.replaceAll(RegExp(r'\D'), '');
    if (clean.length == 4) {
      final n = int.tryParse(clean) ?? 0;
      if (n >= 1000 && n <= 4999) {
        return DetectedCode(mode: LectureMode.at, normalizedCode: clean, maxHops: 0, isValid: true);
      }
      if (n >= 5000 && n <= 9999) {
        return DetectedCode(mode: LectureMode.br, normalizedCode: clean, maxHops: 2, isValid: true);
      }
    }
    if (clean.length == 5) {
      final n = int.tryParse(clean) ?? 0;
      if (n >= 30000 && n <= 89999) {
        final hops = switch (clean[0]) {
          '3' => 0,
          '4' => 1,
          '5' => 2,
          '6' => 3,
          '7' => 5,
          '8' => 9,
          _ => 2,
        };
        return DetectedCode(mode: LectureMode.br, normalizedCode: clean, maxHops: hops, isValid: true);
      }
    }
    return DetectedCode(mode: LectureMode.unknown, normalizedCode: clean, maxHops: 0, isValid: false);
  }

  static int currentSlot([DateTime? now, double clockOffsetSec = 0]) {
    final sec = (now ?? DateTime.now()).millisecondsSinceEpoch / 1000.0 + clockOffsetSec;
    return (sec / rotationSeconds).floor();
  }

  static int secondsLeftInSlot([DateTime? now, double clockOffsetSec = 0]) {
    final sec = ((now ?? DateTime.now()).millisecondsSinceEpoch / 1000.0 + clockOffsetSec);
    final mod = sec.floor() % rotationSeconds;
    return rotationSeconds - mod;
  }

  /// Exact 8-hex-char HMAC-SHA256 matching mawgood-merged-main & Supabase RPC!
  static String signToken({
    required String secret,
    required int slot,
  }) {
    final digest = Hmac(sha256, utf8.encode(secret))
        .convert(utf8.encode(slot.toString()))
        .toString();
    return digest.substring(0, 8);
  }

  /// 17-byte ASCII SB payload for Android ManufacturerData (0x534A).
  static String buildBrText({
    required String code5,
    required int hop,
    required int accIndex,
    required String tokenHex8,
  }) {
    final h = hop.clamp(0, 9);
    final a = accIndex.clamp(0, 5);
    final tok = tokenHex8.toLowerCase().padRight(8, '0').substring(0, 8);
    return 'SB$code5$h$a$tok';
  }

  static SigV2Packet? parseBrText(String raw) {
    final m = brPattern.firstMatch(raw);
    if (m == null) return null;
    return SigV2Packet(
      isStudent: false,
      code: m.group(1)!,
      hop: int.parse(m.group(2)!),
      accIndex: int.parse(m.group(3)!),
      tokenHex8: m.group(4)!,
    );
  }

  /// SA payload for Android ManufacturerData (0x534A): "SA<studentId><code4>".
  static String buildAtText({
    required String studentId,
    required String code4,
  }) {
    return 'SA$studentId$code4';
  }

  static SigV2Packet? parseAtText(String raw) {
    final m = atPattern.firstMatch(raw);
    if (m == null) return null;
    return SigV2Packet(
      isStudent: true,
      studentId: m.group(1)!,
      code: m.group(2)!,
    );
  }

  // ------------------------------------------------------------------
  // SigV2 16-byte CRC-8 UUID format (for iOS & Android<->iOS cross-mode)
  // ------------------------------------------------------------------
  static int _crc8(List<int> data) {
    var crc = 0;
    for (final b in data) {
      crc ^= b;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 0x80) != 0 ? ((crc << 1) ^ 0x07) & 0xFF : (crc << 1) & 0xFF;
      }
    }
    return crc;
  }

  static List<int>? _uuidToBytes(String s) {
    final h = s.replaceAll('-', '').toLowerCase();
    if (h.length != 32) return null;
    final out = <int>[];
    for (var i = 0; i < 32; i += 2) {
      final v = int.tryParse(h.substring(i, i + 2), radix: 16);
      if (v == null) return null;
      out.add(v);
    }
    return out;
  }

  static String _bcdEncode(String digits, int nbytes) {
    final clean = digits.replaceAll(RegExp(r'\D'), '');
    final p = clean.length > nbytes * 2 ? clean.substring(0, nbytes * 2) : clean.padRight(nbytes * 2, '0');
    final sb = StringBuffer();
    for (var i = 0; i < nbytes * 2; i += 2) {
      final hi = int.tryParse(p[i]) ?? 0;
      final lo = int.tryParse(p[i + 1]) ?? 0;
      final byte = (hi << 4) | lo;
      sb.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static String? _bcdDecode(List<int> bytes) {
    final sb = StringBuffer();
    for (final x in bytes) {
      final hi = x >> 4;
      final lo = x & 15;
      if (hi > 9 || lo > 9) return null;
      sb.write('$hi$lo');
    }
    return sb.toString();
  }

  static List<int> encodeSigV2Student(String studentId, String code4) {
    final cleanId = studentId.replaceAll(RegExp(r'\D'), '');
    final cleanCode = code4.replaceAll(RegExp(r'\D'), '');
    if (cleanId.length < 5 || cleanId.length > 16 || cleanCode.length != 4) {
      throw const FormatException('SigV2 student ID must be 5-16 digits and code must be 4 digits.');
    }
    final b = List<int>.filled(15, 0);
    b[0] = magicByte0; // 'S'
    b[1] = magicByte1; // 'J'
    b[2] = 0x11; // v1, type 1 = student SA
    b[3] = cleanId.length;
    final ib = _bcdEncode(cleanId, 8);
    final cb = _bcdEncode(cleanCode, 2);
    for (var i = 0; i < 8; i++) {
      b[4 + i] = int.tryParse(ib.substring(i * 2, i * 2 + 2), radix: 16) ?? 0;
    }
    for (var i = 0; i < 2; i++) {
      b[12 + i] = int.tryParse(cb.substring(i * 2, i * 2 + 2), radix: 16) ?? 0;
    }
    return [...b, _crc8(b)];
  }

  static List<int> encodeSigV2Doctor(String code5, int hop, int accIndex, String tokenHex8) {
    final c = int.tryParse(code5.replaceAll(RegExp(r'\D'), ''));
    if (c == null || c < 30000 || c > 89999) {
      throw const FormatException('SigV2 doctor code must be between 30000 and 89999.');
    }
    final b = List<int>.filled(15, 0);
    b[0] = magicByte0; // 'S'
    b[1] = magicByte1; // 'J'
    b[2] = 0x12; // v1, type 2 = doctor SB
    b[3] = (c >> 16) & 0xFF;
    b[4] = (c >> 8) & 0xFF;
    b[5] = c & 0xFF;
    b[6] = ((hop.clamp(0, 9) & 15) << 4) | (accIndex.clamp(0, 5) & 15);
    final tok = tokenHex8.toLowerCase().replaceAll(RegExp(r'[^0-9a-f]'), '').padRight(8, '0').substring(0, 8);
    for (var i = 0; i < 4; i++) {
      b[7 + i] = int.tryParse(tok.substring(i * 2, i * 2 + 2), radix: 16) ?? 0;
    }
    return [...b, _crc8(b)];
  }

  static String bytesToUuid(List<int> p) {
    final h = p.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  static SigV2Packet? decodeSigV2Bytes(List<int> p) {
    if (p.length != 16 || p[0] != magicByte0 || p[1] != magicByte1 || p[14] != 0) return null;
    if (_crc8(p.sublist(0, 15)) != p[15]) return null;
    if ((p[2] >> 4) != 1) return null;
    final t = p[2] & 15;
    if (t == 1) {
      final n = p[3];
      if (n < 5 || n > 16) return null;
      final ids = _bcdDecode(p.sublist(4, 12));
      final code = _bcdDecode(p.sublist(12, 14));
      if (ids == null || code == null) return null;
      if (ids.substring(n).replaceAll('0', '').isNotEmpty) return null;
      return SigV2Packet(isStudent: true, studentId: ids.substring(0, n), code: code);
    }
    if (t == 2) {
      final code = (p[3] << 16) | (p[4] << 8) | p[5];
      final hop = p[6] >> 4;
      final acc = p[6] & 15;
      if (code < 30000 || code > 89999 || hop > 9 || acc > 5) return null;
      if (p[11] != 0 || p[12] != 0 || p[13] != 0) return null;
      final tok = p.sublist(7, 11).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
      return SigV2Packet(isStudent: false, code: code.toString(), hop: hop, accIndex: acc, tokenHex8: tok);
    }
    return null;
  }

  static SigV2Packet? decodeSigV2FromUuids(List<String> uuids) {
    for (final u in uuids) {
      final b = _uuidToBytes(u);
      if (b == null) continue;
      final decoded = decodeSigV2Bytes(b);
      if (decoded != null) return decoded;
    }
    return null;
  }
}
