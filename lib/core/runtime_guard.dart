import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Runtime constant shield & release hardening helpers.
/// Prevents plain-text string dumping of endpoints, keys, and radio framing
/// identifiers inside compiled native binaries (`libapp.so`), without altering
/// runtime protocol compatibility.
class RuntimeGuard {
  static final Map<int, String> _cache = {};

  /// Decodes an obfuscated byte sequence encoded with [seal].
  static String unseal(List<int> sealed, int salt) {
    final cacheKey = Object.hash(salt, Object.hashAll(sealed));
    final hit = _cache[cacheKey];
    if (hit != null) return hit;

    final out = List<int>.filled(sealed.length, 0);
    for (var i = 0; i < sealed.length; i++) {
      final r = sealed[i] & 0xFF;
      final x = ((r >> 3) | (r << 5)) & 0xFF;
      final k = (salt + i * 37 + 0x5A) & 0xFF;
      out[i] = x ^ k;
    }
    final decoded = utf8.decode(out);
    _cache[cacheKey] = decoded;
    return decoded;
  }

  /// Seals a string at runtime (used in unit tests to verify lossless round-trips).
  static List<int> seal(String plain, int salt) {
    final bytes = utf8.encode(plain);
    final out = List<int>.filled(bytes.length, 0);
    for (var i = 0; i < bytes.length; i++) {
      final k = (salt + i * 37 + 0x5A) & 0xFF;
      final x = bytes[i] ^ k;
      out[i] = ((x << 3) | (x >> 5)) & 0xFF;
    }
    return out;
  }

  static int unmaskU16(int masked, int key) => (masked ^ key) & 0xFFFF;
  static int unmaskU8(int masked, int key) => (masked ^ key) & 0xFF;

  static bool get isReleaseBuild => kReleaseMode;
}
