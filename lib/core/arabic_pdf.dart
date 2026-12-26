/// Pure-Dart lightweight Arabic Contextual Reshaper & BiDi visual ordering helper
/// for `package:pdf` (which draws glyphs left-to-right without OpenType GSUB).
class ArabicPdfHelper {
  static bool hasArabic(String s) => RegExp(r'[\u0600-\u06FF]').hasMatch(s);

  /// Strips emoji & unsupported symbols that break embedded PDF fonts cleanly.
  static String sanitizeForPdf(String input) {
    return input
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('✓', '')
        .replaceAll('⚠️', '')
        .replaceAll('•', '|')
        .replaceAll(
          RegExp(r'[\u{1F000}-\u{1FFFF}\u{2600}-\u{27BF}\uFE0E\uFE0F]', unicode: true),
          '',
        )
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  static String format(String input) {
    final safe = sanitizeForPdf(input);
    if (safe.isEmpty || !hasArabic(safe)) return safe;
    return safe.split('\n').map(_formatLine).join('\n');
  }

  static String _formatLine(String line) {
    final shaped = _shapeWords(line);
    // Split into contiguous tokens (Arabic+punctuation vs LTR Latin/digits) and reverse visual order.
    final tokens = <({bool isLtr, String text})>[];
    final buf = StringBuffer();
    bool? curLtr;

    void flush() {
      if (buf.isEmpty || curLtr == null) return;
      tokens.add((isLtr: curLtr, text: buf.toString()));
      buf.clear();
    }

    for (final rune in shaped.runes) {
      final ch = String.fromCharCode(rune);
      final isAsciiAlnum = (rune >= 0x30 && rune <= 0x39) ||
          (rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A);
      final isRtlChar = (rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0xFE70 && rune <= 0xFEFF);

      final nextLtr = isAsciiAlnum
          ? true
          : (isRtlChar ? false : (curLtr ?? false));

      if (curLtr != null && nextLtr != curLtr && (isAsciiAlnum || isRtlChar)) {
        flush();
      }
      curLtr ??= nextLtr;
      if (isAsciiAlnum) curLtr = true;
      if (isRtlChar) curLtr = false;
      buf.write(ch);
    }
    flush();

    final out = StringBuffer();
    for (var i = tokens.length - 1; i >= 0; i--) {
      final t = tokens[i];
      if (t.isLtr) {
        out.write(t.text);
      } else {
        final runes = t.text.runes.toList().reversed;
        for (final r in runes) {
          out.writeCharCode(r);
        }
      }
    }
    return out.toString();
  }

  static String _shapeWords(String s) {
    // Strip Arabic diacritics (tashkeel) so PDF glyph widths never break
    final clean = s.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '');
    final chars = clean.runes.toList();
    final out = <int>[];

    bool connectsPrev(int idx) {
      if (idx <= 0) return false;
      final prev = chars[idx - 1];
      final f = _forms[prev];
      return f != null && f.length == 4 && f[2] != 0; // has medial/initial -> right-joining
    }

    bool connectsNext(int idx) {
      if (idx + 1 >= chars.length) return false;
      final cur = chars[idx];
      final next = chars[idx + 1];
      final fCur = _forms[cur];
      final fNext = _forms[next];
      return fCur != null && fNext != null && fCur[2] != 0; // cur joins to next
    }

    for (var i = 0; i < chars.length; i++) {
      final c = chars[i];
      // Lam-Alef ligatures (ل + ا/أ/إ/آ)
      if (c == 0x0644 && i + 1 < chars.length) {
        final nx = chars[i + 1];
        final lig = _lamAlef[nx];
        if (lig != null) {
          final prevJoin = connectsPrev(i);
          out.add(prevJoin ? lig[1] : lig[0]);
          i++;
          continue;
        }
      }

      final f = _forms[c];
      if (f == null) {
        out.add(c);
        continue;
      }

      final p = connectsPrev(i);
      final n = connectsNext(i);
      if (p && n && f[2] != 0) {
        out.add(f[2]); // medial
      } else if (n && f[1] != 0) {
        out.add(f[1]); // initial
      } else if (p && f[3] != 0) {
        out.add(f[3]); // final
      } else {
        out.add(f[0]); // isolated
      }
    }
    return String.fromCharCodes(out);
  }

  // [isolated, initial, medial, final] (0 = does not connect forward)
  static const Map<int, List<int>> _forms = {
    0x0621: [0xFE80, 0, 0, 0], // ء
    0x0622: [0xFE81, 0, 0, 0xFE82], // آ
    0x0623: [0xFE83, 0, 0, 0xFE84], // أ
    0x0624: [0xFE85, 0, 0, 0xFE86], // ؤ
    0x0625: [0xFE87, 0, 0, 0xFE88], // إ
    0x0626: [0xFE89, 0xFE8B, 0xFE8C, 0xFE8A], // ئ
    0x0627: [0xFE8D, 0, 0, 0xFE8E], // ا
    0x0628: [0xFE8F, 0xFE91, 0xFE92, 0xFE90], // ب
    0x0629: [0xFE93, 0, 0, 0xFE94], // ة
    0x062A: [0xFE95, 0xFE97, 0xFE98, 0xFE96], // ت
    0x062B: [0xFE99, 0xFE9B, 0xFE9C, 0xFE9A], // ث
    0x062C: [0xFE9D, 0xFE9F, 0xFEA0, 0xFE9E], // ج
    0x062D: [0xFEA1, 0xFEA3, 0xFEA4, 0xFEA2], // ح
    0x062E: [0xFEA5, 0xFEA7, 0xFEA8, 0xFEA6], // خ
    0x062F: [0xFEA9, 0, 0, 0xFEAA], // د
    0x0630: [0xFEAB, 0, 0, 0xFEAC], // ذ
    0x0631: [0xFEAD, 0, 0, 0xFEAE], // ر
    0x0632: [0xFEAF, 0, 0, 0xFEB0], // ز
    0x0633: [0xFEB1, 0xFEB3, 0xFEB4, 0xFEB2], // س
    0x0634: [0xFEB5, 0xFEB7, 0xFEB8, 0xFEB6], // ش
    0x0635: [0xFEB9, 0xFEBB, 0xFEBC, 0xFEBA], // ص
    0x0636: [0xFEBD, 0xFEBF, 0xFEC0, 0xFEBE], // ض
    0x0637: [0xFEC1, 0xFEC3, 0xFEC4, 0xFEC2], // ط
    0x0638: [0xFEC5, 0xFEC7, 0xFEC8, 0xFEC6], // ظ
    0x0639: [0xFEC9, 0xFECB, 0xFECC, 0xFECA], // ع
    0x063A: [0xFECD, 0xFECF, 0xFED0, 0xFECE], // غ
    0x0641: [0xFED1, 0xFED3, 0xFED4, 0xFED2], // ف
    0x0642: [0xFED5, 0xFED7, 0xFED8, 0xFED6], // ق
    0x0643: [0xFED9, 0xFEDB, 0xFEDC, 0xFEDA], // ك
    0x0644: [0xFEDD, 0xFEDF, 0xFEE0, 0xFEDE], // ل
    0x0645: [0xFEE1, 0xFEE3, 0xFEE4, 0xFEE2], // م
    0x0646: [0xFEE5, 0xFEE7, 0xFEE8, 0xFEE6], // ن
    0x0647: [0xFEE9, 0xFEEB, 0xFEEC, 0xFEEA], // ه
    0x0648: [0xFEED, 0, 0, 0xFEEE], // و
    0x0649: [0xFEEF, 0, 0, 0xFEF0], // ى
    0x064A: [0xFEF1, 0xFEF3, 0xFEF4, 0xFEF2], // ي
  };

  // [isolated, final]
  static const Map<int, List<int>> _lamAlef = {
    0x0622: [0xFEF5, 0xFEF6], // لآ
    0x0623: [0xFEF7, 0xFEF8], // لأ
    0x0625: [0xFEF9, 0xFEFA], // لإ
    0x0627: [0xFEFB, 0xFEFC], // لا
  };
}
