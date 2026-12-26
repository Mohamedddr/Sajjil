import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart' as ar;
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../core/arabic_pdf.dart';
import '../core/i18n.dart';
import '../data/local_db.dart';
import '../data/models.dart';

class _NonSpreadsheetArchiveException implements Exception {
  final String message;
  const _NonSpreadsheetArchiveException(this.message);
}

class ImportTable {
  final List<List<String>> rows;
  final String fileName;
  const ImportTable({required this.rows, required this.fileName});
}

class ReportService {
  /// Builds a clean, safe, readable filename stem (supports Arabic/English letters & numbers).
  static String safeFileStem(String raw, {String fallback = 'Report'}) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (cleaned.isEmpty) return fallback;
    return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
  }

  /// Safely extracts a clean string from ANY `excel ^4` CellValue:
  ///   - Fixes `DoubleCellValue(202500101.0)` turning into `"2025001010"`!
  ///   - Fixes scientific notation IDs (`2.0250E+8` -> `"202500101"`)!
  ///   - Handles `IntCellValue`, `TextCellValue`, `FormulaCellValue`, null safely.
  static String extractCellText(Data? cell) {
    final v = cell?.value;
    if (v == null) return '';
    if (v is IntCellValue) return v.value.toString();
    if (v is DoubleCellValue) {
      final d = v.value;
      if (d.isNaN || d.isInfinite) return '';
      if (d == d.truncateToDouble()) return d.toInt().toString();
      return d.toString();
    }
    if (v is TextCellValue) return _cleanNumericString(v.value.toString().trim());
    if (v is FormulaCellValue) return v.formula.trim();
    return _cleanNumericString(v.toString().trim());
  }

  /// Cleans Excel raw numeric XML text such as `202500101.0` or `2.02500101E+8`.
  static String _cleanNumericString(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return s;
    if (RegExp(r'^-?\d+\.0+$').hasMatch(s)) {
      return s.substring(0, s.indexOf('.'));
    }
    if (RegExp(r'^-?\d+(\.\d+)?[eE][+-]?\d+$').hasMatch(s)) {
      final d = double.tryParse(s);
      if (d != null && d.isFinite && d == d.truncateToDouble() && d.abs() < 1e18) {
        return d.toInt().toString();
      }
    }
    return s;
  }

  static String _xmlUnescape(String t) {
    return t
        .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
          final code = int.tryParse(m[1]!, radix: 16);
          return code != null && code > 0 && code <= 0x10FFFF ? String.fromCharCode(code) : '';
        })
        .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
          final code = int.tryParse(m[1]!);
          return code != null && code > 0 && code <= 0x10FFFF ? String.fromCharCode(code) : '';
        })
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
  }

  static String _xmlTexts(String xml) {
    final sb = StringBuffer();
    for (final m in RegExp(r'<(?:[A-Za-z0-9_]+:)?t(?:\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_]+:)?t>', dotAll: true).allMatches(xml)) {
      sb.write(_xmlUnescape(m[1] ?? ''));
    }
    return sb.toString();
  }

  static int _colIndex(String ref) {
    var n = 0;
    for (final u in ref.codeUnits) {
      if (u >= 65 && u <= 90) {
        n = n * 26 + (u - 64);
      } else if (u >= 97 && u <= 122) {
        n = n * 26 + (u - 96);
      } else {
        break;
      }
    }
    return n > 0 ? n - 1 : 0;
  }

  static int _u16le(List<int> b, int o) => (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8);

  static int _u32le(List<int> b, int o) =>
      (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8) | ((b[o + 2] & 0xFF) << 16) | ((b[o + 3] & 0xFF) << 24);

  static int _findNextLocalZipHeader(List<int> b, int from, {int? limit}) {
    final end = (limit != null && limit < b.length) ? limit : b.length;
    for (var i = from < 0 ? 0 : from; i + 30 <= end; i++) {
      if (b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 0x03 && b[i + 3] == 0x04) {
        return i;
      }
    }
    return -1;
  }

  static String _normZipPath(String name) => name.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '').toLowerCase();

  /// Fallback sequential Local File Header ZIP extractor:
  /// Recovers valid `.xlsx` / `.ods` XML entries even when `archive`'s `ZipDecoder` throws
  /// `ArchiveException: Invalid Zip Signature` (false EOCD, shifted offsets, streaming flags, corrupt tail).
  static Map<String, List<int>> scanLocalZipEntries(List<int> bytes) {
    final out = <String, List<int>>{};
    var pos = _findNextLocalZipHeader(bytes, 0);
    while (pos != -1 && pos + 30 <= bytes.length) {
      final flags = _u16le(bytes, pos + 6);
      final method = _u16le(bytes, pos + 8);
      final compSize = _u32le(bytes, pos + 18);
      final uncompSize = _u32le(bytes, pos + 22);
      final nameLen = _u16le(bytes, pos + 26);
      final extraLen = _u16le(bytes, pos + 28);
      final dataStart = pos + 30 + nameLen + extraLen;

      if (nameLen <= 0 || nameLen > 512 || dataStart > bytes.length || (flags & 0x01) != 0) {
        pos = _findNextLocalZipHeader(bytes, pos + 4);
        continue;
      }

      final name = _normZipPath(utf8.decode(bytes.sublist(pos + 30, pos + 30 + nameLen), allowMalformed: true));
      final hasDataDescriptor = (flags & 0x08) != 0;
      var nextSearchFrom = dataStart;

      try {
        if (!name.endsWith('/')) {
          if (method == 0) {
            if (compSize > 0 && dataStart + compSize <= bytes.length) {
              out[name] = bytes.sublist(dataStart, dataStart + compSize);
              nextSearchFrom = dataStart + compSize;
            }
          } else if (method == 8) {
            if (compSize > 0 && !hasDataDescriptor && dataStart + compSize <= bytes.length) {
              final stream = ar.InputStream(bytes, start: dataStart, length: compSize);
              out[name] = ar.Inflate.buffer(stream, uncompSize > 0 ? uncompSize : null).getBytes();
              nextSearchFrom = dataStart + compSize;
            } else {
              final stream = ar.InputStream(bytes, start: dataStart);
              final inflated = ar.Inflate.buffer(stream, uncompSize > 0 ? uncompSize : null).getBytes();
              out[name] = inflated;
              nextSearchFrom = dataStart + (stream.position > 0 ? stream.position : 1);
            }
          }
        }
      } catch (_) {
        nextSearchFrom = pos + 4;
      }

      pos = _findNextLocalZipHeader(bytes, nextSearchFrom);
    }
    return out;
  }

  static Map<String, List<int>> _extractZipEntriesRobust(List<int> bytes) {
    final entries = <String, List<int>>{};

    void collectArchive(ar.Archive zip) {
      for (final f in zip.files) {
        if (!f.isFile) continue;
        try {
          entries[_normZipPath(f.name)] = f.content as List<int>;
        } catch (_) {}
      }
    }

    try {
      collectArchive(ar.ZipDecoder().decodeBytes(bytes));
      if (entries.isNotEmpty) return entries;
    } catch (_) {}

    final firstSig = _findNextLocalZipHeader(bytes, 0, limit: 4096);
    if (firstSig > 0) {
      try {
        collectArchive(ar.ZipDecoder().decodeBytes(bytes.sublist(firstSig)));
        if (entries.isNotEmpty) return entries;
      } catch (_) {}
    }

    final scanned = scanLocalZipEntries(bytes);
    if (scanned.isNotEmpty) return scanned;

    throw const FormatException('ZIP_UNREADABLE');
  }

  /// Parses OpenDocument Spreadsheet (`.ods`) `content.xml`.
  static List<List<String>> parseOdsXml(String xml) {
    final rows = <List<String>>[];
    for (final rm in RegExp(r'<table:table-row\b[^>]*>(.*?)</table:table-row>', dotAll: true).allMatches(xml)) {
      final row = <String>[];
      for (final cm in RegExp(r'<table:table-cell\b([^>]*?)(?:/>|>(.*?)</table:table-cell>)', dotAll: true).allMatches(rm[1] ?? '')) {
        final attrs = cm[1] ?? '';
        final body = cm[2] ?? '';
        final repStr = RegExp(r'table:number-columns-repeated="(\d+)"').firstMatch(attrs)?[1];
        final repeat = (int.tryParse(repStr ?? '1') ?? 1).clamp(1, 50);
        final parts = <String>[];
        for (final pm in RegExp(r'<text:p\b[^>]*>(.*?)</text:p>', dotAll: true).allMatches(body)) {
          parts.add(_xmlUnescape((pm[1] ?? '').replaceAll(RegExp(r'<[^>]*>'), '')).trim());
        }
        final val = _cleanNumericString(parts.where((s) => s.isNotEmpty).join(' ').trim());
        if (repeat > 10 && val.isEmpty) continue;
        for (var k = 0; k < repeat && row.length < 200; k++) {
          row.add(val);
        }
      }
      while (row.isNotEmpty && row.last.isEmpty) {
        row.removeLast();
      }
      if (row.any((c) => c.isNotEmpty)) rows.add(row);
    }
    return rows;
  }

  /// Parses Word `.docx` `<w:tbl>` tables when professors export a roster from Word.
  static List<List<String>> parseDocxXml(String xml) {
    final rows = <List<String>>[];
    for (final rm in RegExp(r'<w:tr\b[^>]*>(.*?)</w:tr>', dotAll: true).allMatches(xml)) {
      final row = <String>[];
      for (final cm in RegExp(r'<w:tc\b[^>]*>(.*?)</w:tc>', dotAll: true).allMatches(rm[1] ?? '')) {
        final parts = <String>[];
        for (final tm in RegExp(r'<w:t\b[^>]*>(.*?)</w:t>', dotAll: true).allMatches(cm[1] ?? '')) {
          parts.add(_xmlUnescape(tm[1] ?? ''));
        }
        row.add(_cleanNumericString(parts.join('').replaceAll(RegExp(r'\s+'), ' ').trim()));
      }
      if (row.any((c) => c.isNotEmpty)) rows.add(row);
    }
    return rows;
  }

  /// Battle-tested manual `.xlsx` / `.ods` / `.docx` ZIP reader:
  ///   - Tries `archive` ZipDecoder, offset-trimmed ZipDecoder, AND sequential Local File Header scanner.
  ///   - Supports `sharedStrings.xml`, rich text runs, `inlineStr`, formula `str`, booleans, numeric IDs, `.ods`, and `.docx` tables.
  ///   - Picks the worksheet with the MOST non-empty rows automatically.
  static List<List<String>> parseXlsxManual(List<int> bytes) {
    final entries = _extractZipEntriesRobust(bytes);

    String? readEntry(String lowerPath) {
      final raw = entries[lowerPath];
      return raw == null ? null : utf8.decode(raw, allowMalformed: true);
    }

    final worksheetKeys = entries.keys
        .where((p) => RegExp(r'^xl/worksheets/[^/]+\.xml$').hasMatch(p))
        .toList();

    if (worksheetKeys.isEmpty) {
      final odsContent = readEntry('content.xml');
      if (odsContent != null && entries['mimetype'] != null) {
        final mime = utf8.decode(entries['mimetype']!, allowMalformed: true).toLowerCase();
        if (mime.contains('spreadsheet') || odsContent.contains('<table:table')) {
          final odsRows = parseOdsXml(odsContent);
          if (odsRows.isNotEmpty) return odsRows;
        }
      }
      final docXml = readEntry('word/document.xml');
      if (docXml != null) {
        final docRows = parseDocxXml(docXml);
        if (docRows.length >= 2) return docRows;
        throw const _NonSpreadsheetArchiveException(
          'ده ملف Word (.docx) مفهوش جدول طلاب — انسخ الجدول في Excel واحفظه كـ (.xlsx) أو (.csv).',
        );
      }
      throw const _NonSpreadsheetArchiveException(
        'الملف المضغوط ده مش جدول Excel (.xlsx) — ممكن يكون ملف مضغوط عادي أو تالف.',
      );
    }

    final shared = <String>[];
    final ss = readEntry('xl/sharedstrings.xml');
    if (ss != null) {
      for (final m in RegExp(r'<(?:[A-Za-z0-9_]+:)?si(?:\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_]+:)?si>', dotAll: true).allMatches(ss)) {
        shared.add(_xmlTexts(m[1] ?? ''));
      }
    }

    List<List<String>> best = [];
    for (final path in worksheetKeys) {
      final rawXml = entries[path];
      if (rawXml == null) continue;
      final xml = utf8.decode(rawXml, allowMalformed: true);
      final rows = <List<String>>[];

      for (final rm in RegExp(r'<(?:[A-Za-z0-9_]+:)?row\b[^>]*(?<!/)>(.*?)</(?:[A-Za-z0-9_]+:)?row>', dotAll: true).allMatches(xml)) {
        final cells = <int, String>{};
        var auto = 0;
        final rowBody = rm[1] ?? '';

        for (final cm in RegExp(r'<(?:[A-Za-z0-9_]+:)?c\b([^>]*?)(?:/>|>(.*?)</(?:[A-Za-z0-9_]+:)?c>)', dotAll: true).allMatches(rowBody)) {
          final attrs = cm[1] ?? '';
          final body = cm[2] ?? '';
          final ref = RegExp(r'\br="([A-Za-z]+)\d+"').firstMatch(attrs)?[1];
          final col = ref != null ? _colIndex(ref) : auto;
          auto = col + 1;

          final type = RegExp(r'\bt="([^"]*)"').firstMatch(attrs)?[1] ?? 'n';
          String val = '';
          if (type == 'inlineStr' || body.contains('<is>') || body.contains(':is>')) {
            val = _xmlTexts(body);
          } else {
            final v = RegExp(r'<(?:[A-Za-z0-9_]+:)?v(?:\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_]+:)?v>', dotAll: true).firstMatch(body)?[1];
            if (v != null) {
              if (type == 's') {
                final i = int.tryParse(v.trim());
                if (i != null && i >= 0 && i < shared.length) val = shared[i];
              } else if (type == 'str') {
                val = _xmlUnescape(v);
              } else if (type == 'b') {
                val = v.trim() == '1' ? 'TRUE' : 'FALSE';
              } else {
                val = _cleanNumericString(_xmlUnescape(v));
              }
            }
          }
          if (col >= 0 && col < 200) {
            cells[col] = val.trim();
          }
        }
        if (cells.isEmpty) continue;
        final maxC = cells.keys.reduce((a, b) => a > b ? a : b);
        final row = List<String>.generate(maxC + 1, (i) => cells[i] ?? '');
        if (row.any((c) => c.isNotEmpty)) rows.add(row);
      }
      if (rows.length > best.length) best = rows;
    }
    return best;
  }

  /// Parses HTML-table `.xls` files exported by Egyptian university portals (e.g., Ibn El-Haitham / LMS).
  static List<List<String>> parseHtmlTable(String text) {
    final cleanedHtml = text
        .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
        .replaceAll(RegExp(r'<script\b[^>]*>.*?</script>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<style\b[^>]*>.*?</style>', caseSensitive: false, dotAll: true), '');
    final rows = <List<String>>[];
    for (final rm in RegExp(r'<tr\b[^>]*>(.*?)</tr>', caseSensitive: false, dotAll: true).allMatches(cleanedHtml)) {
      final cells = <String>[];
      for (final cm in RegExp(r'<t[dh]\b[^>]*>(.*?)</t[dh]>', caseSensitive: false, dotAll: true).allMatches(rm[1] ?? '')) {
        final raw = (cm[1] ?? '')
            .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
            .replaceAll(RegExp(r'<[^>]*>'), '');
        cells.add(_cleanNumericString(_xmlUnescape(raw).replaceAll(RegExp(r'\s+'), ' ').trim()));
      }
      if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
    }
    return rows;
  }

  /// Parses Excel 2003 SpreadsheetML XML (`.xml` / fake `.xls`).
  static List<List<String>> parseSpreadsheetXml(String text) {
    final rows = <List<String>>[];
    for (final rm in RegExp(r'<(?:[A-Za-z0-9_]+:)?Row\b[^>]*(?<!/)>(.*?)</(?:[A-Za-z0-9_]+:)?Row>', caseSensitive: false, dotAll: true).allMatches(text)) {
      final cells = <int, String>{};
      var auto = 0;
      for (final cm in RegExp(r'<(?:[A-Za-z0-9_]+:)?Cell\b([^>]*?)(?:/>|>(.*?)</(?:[A-Za-z0-9_]+:)?Cell>)', caseSensitive: false, dotAll: true).allMatches(rm[1] ?? '')) {
        final attrs = cm[1] ?? '';
        final body = cm[2] ?? '';
        final idxAttr = RegExp(r'Index="(\d+)"', caseSensitive: false).firstMatch(attrs)?[1];
        final col = idxAttr != null ? (int.tryParse(idxAttr) ?? (auto + 1)) - 1 : auto;
        auto = col + 1;
        final data = RegExp(r'<(?:[A-Za-z0-9_]+:)?Data\b[^>]*>(.*?)</(?:[A-Za-z0-9_]+:)?Data>', caseSensitive: false, dotAll: true).firstMatch(body)?[1] ?? '';
        final cleaned = _cleanNumericString(_xmlUnescape(data.replaceAll(RegExp(r'<[^>]*>'), '')).trim());
        if (col >= 0 && col < 200) cells[col] = cleaned;
      }
      if (cells.isEmpty) continue;
      final maxC = cells.keys.reduce((a, b) => a > b ? a : b);
      final row = List<String>.generate(maxC + 1, (i) => cells[i] ?? '');
      if (row.any((c) => c.isNotEmpty)) rows.add(row);
    }
    return rows;
  }

  /// Decodes text bytes safely (handles UTF-8 BOM, UTF-16LE/BE Excel Unicode Text).
  /// Returns `null` if the bytes look like raw binary data so garbage can NEVER enter SQLite!
  static String? _decodeTextSafely(List<int> bytes) {
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      // UTF-16LE (Excel "Unicode Text")
      final out = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        out.add(bytes[i] | (bytes[i + 1] << 8));
      }
      return String.fromCharCodes(out);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      // UTF-16BE
      final out = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        out.add((bytes[i] << 8) | bytes[i + 1]);
      }
      return String.fromCharCodes(out);
    }

    // Strict binary guard: reject NUL bytes or excessive control bytes immediately!
    final sampleLen = bytes.length < 4096 ? bytes.length : 4096;
    int controlCount = 0;
    for (var i = 0; i < sampleLen; i++) {
      final b = bytes[i];
      if (b == 0x00) return null;
      if (b < 0x09 || (b >= 0x0E && b <= 0x1F)) controlCount++;
    }
    if (sampleLen > 0 && controlCount / sampleLen > 0.02) return null;

    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.startsWith('\uFEFF')) text = text.substring(1);

    // Reject if decoded string contains too many replacement chars (non-UTF8 binary noise)!
    final checkLen = text.length < 2000 ? text.length : 2000;
    int badChars = 0;
    for (var i = 0; i < checkLen; i++) {
      if (text.codeUnitAt(i) == 0xFFFD) badChars++;
    }
    if (checkLen > 0 && badChars / checkLen > 0.03) return null;
    return text;
  }

  static bool _startsWithBytes(List<int> bytes, List<int> magic) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  /// Pure, unit-testable spreadsheet parser driven by MAGIC BYTES (never trusts Android extensions!):
  ///   1. `.xlsx` ZIP (`PK\x03\x04`) -> manual `archive` + XML parser FIRST (like Mawgood), `excel` fallback.
  ///   2. Legacy binary `.xls` OLE2 (`D0 CF 11 E0`) -> clear Arabic FormatException (NEVER garbage CSV!).
  ///   3. Fake `.xls` HTML `<table>` (Ibn El-Haitham) & SpreadsheetML XML -> clean table extraction!
  ///   4. UTF-8 / UTF-16LE CSV / TSV -> strict binary guard blocks ANY corrupted/non-text bytes!
  static ImportTable parseSpreadsheetBytes(List<int> bytes, String fileName) {
    if (bytes.isEmpty) {
      throw const FormatException('الملف فاضي (0 بايت).');
    }

    final ext = p.extension(fileName).toLowerCase();
    final isZipAtStart = _startsWithBytes(bytes, const [0x50, 0x4B, 0x03, 0x04]) ||
        _startsWithBytes(bytes, const [0x50, 0x4B, 0x05, 0x06]) ||
        _startsWithBytes(bytes, const [0x50, 0x4B, 0x07, 0x08]);
    final isOle2 = _startsWithBytes(bytes, const [0xD0, 0xCF, 0x11, 0xE0]);
    final isPdf = _startsWithBytes(bytes, const [0x25, 0x50, 0x44, 0x46]);
    final isImageOrArchive = _startsWithBytes(bytes, const [0xFF, 0xD8, 0xFF]) ||
        _startsWithBytes(bytes, const [0x89, 0x50, 0x4E, 0x47]) ||
        _startsWithBytes(bytes, const [0x52, 0x61, 0x72, 0x21]) ||
        _startsWithBytes(bytes, const [0x1F, 0x8B]);

    if (isOle2) {
      throw const FormatException(
        'الملف ده بصيغة Excel قديمة (.xls) — افتحه في Excel أو Google Sheets واحفظه كـ (.xlsx) أو (.csv) وبعدين استورده.',
      );
    }
    if (isPdf) {
      throw const FormatException('ده ملف PDF مش Excel — صدّره أو احفظه كـ (.xlsx) أو (.csv) الأول.');
    }
    if (isImageOrArchive) {
      throw const FormatException('نوع الملف مش مدعوم — اختار ملف Excel (.xlsx) أو (.csv).');
    }

    final embeddedZipOffset = isZipAtStart ? 0 : _findNextLocalZipHeader(bytes, 0, limit: 512);
    final isZip = isZipAtStart || embeddedZipOffset >= 0;

    List<List<String>> rows = [];

    if (isZip) {
      final zipBytes = embeddedZipOffset > 0 ? bytes.sublist(embeddedZipOffset) : bytes;
      String? nonExcelMsg;
      try {
        rows = parseXlsxManual(zipBytes);
      } on _NonSpreadsheetArchiveException catch (ne) {
        nonExcelMsg = ne.message;
      } catch (_) {}

      if (rows.isEmpty && nonExcelMsg != null) {
        throw FormatException(nonExcelMsg);
      }

      if (rows.isEmpty) {
        try {
          final book = Excel.decodeBytes(zipBytes);
          for (final sheet in book.tables.values) {
            final candidate = <List<String>>[];
            for (final row in sheet.rows) {
              final parsed = row.map(extractCellText).toList();
              if (parsed.any((c) => c.isNotEmpty)) candidate.add(parsed);
            }
            if (candidate.length > rows.length) rows = candidate;
          }
        } catch (_) {
          final sig = bytes.take(4).map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');
          throw FormatException(
            'ملف الـ Excel ($fileName، ${bytes.length} بايت، التوقيع: $sig) فيه ضغط أو هيكل تالف/محمي — افتحه في Google Sheets أو Excel واعمل Save As بصيغة .xlsx أو .csv وجرّب تاني.',
          );
        }
      }
    } else {
      final text = _decodeTextSafely(bytes);
      if (text == null) {
        throw FormatException(
          ext == '.xls'
              ? 'الملف ده بصيغة Excel قديمة (.xls) — افتحه في Excel أو Google Sheets واحفظه كـ (.xlsx) أو (.csv UTF-8).'
              : 'محتوى الملف مش Excel قياسي أو مش UTF-8 (ممكن يكون CSV بترميز Windows قديم أو ملف تالف) — احفظه كـ .xlsx أو CSV UTF-8 وجرّب تاني.',
        );
      }

      final head = text.trimLeft();
      final lowerHead = head.length > 2000 ? head.substring(0, 2000).toLowerCase() : head.toLowerCase();
      if (lowerHead.contains('<workbook') || (lowerHead.contains('<worksheet') && lowerHead.contains('<row'))) {
        rows = parseSpreadsheetXml(text);
      } else if (lowerHead.contains('<html') || lowerHead.contains('<!doctype') || RegExp(r'<table\b').hasMatch(lowerHead)) {
        rows = parseHtmlTable(text);
      } else {
        final lines = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).toList();
        if (lines.isEmpty) {
          throw const FormatException('الملف النصي فاضي.');
        }
        final sample = lines.first;
        final delim = _countUnquoted(sample, '\t') > 0
            ? '\t'
            : (_countUnquoted(sample, ';') > _countUnquoted(sample, ',') ? ';' : ',');
        for (final line in lines) {
          final cells = _splitCsvLine(line, delim);
          if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
        }
      }
    }

    if (rows.isEmpty) {
      throw const FormatException('ملقيناش أي صفوف بيانات جوه الملف.');
    }
    return ImportTable(rows: rows, fileName: fileName);
  }

  static int _countUnquoted(String line, String delim) {
    var inQuotes = false;
    var count = 0;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (ch == delim && !inQuotes) {
        count++;
      }
    }
    return count;
  }

  static List<String> _splitCsvLine(String line, String delim) {
    final out = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == delim && !inQuotes) {
        out.add(_cleanNumericString(buf.toString().trim()));
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(_cleanNumericString(buf.toString().trim()));
    return out;
  }

  /// Picks an `.xlsx`, `.ods`, `.xls` (HTML/XML exports supported!), `.docx` table, or `.csv` reliably across ALL Android file managers.
  static Future<ImportTable?> pickSpreadsheet() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.first;

    List<int>? pathBytes;
    if (file.path != null && file.path!.isNotEmpty) {
      try {
        final f = File(file.path!);
        if (await f.exists()) {
          pathBytes = await f.readAsBytes();
        }
      } catch (_) {}
    }

    final memBytes = file.bytes;
    final bytes = (pathBytes != null && pathBytes.length >= (memBytes?.length ?? 0))
        ? pathBytes
        : (memBytes ?? pathBytes);

    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('تعذّر قراءة محتوى الملف — جرّب تنزيله على الجهاز الأول.');
    }
    return parseSpreadsheetBytes(bytes, file.name);
  }

  /// Auto-detects `(idCol, nameCol)` using BOTH header keywords (AR/EN) AND data-pattern scoring!
  static ({int idCol, int nameCol}) detectStudentColumns(List<List<String>> rows) {
    if (rows.isEmpty) return (idCol: 0, nameCol: 0);
    int maxCols = 0;
    for (final r in rows) {
      if (r.length > maxCols) maxCols = r.length;
    }
    if (maxCols <= 1) return (idCol: 0, nameCol: 0);

    final idKeywords = ['الرقم الجامعي', 'رقم الطالب', 'رقم الجلوس', 'الرقم', 'كود الطالب', 'student id', 'student_id', 'uni id', 'id', 'code', 'كود'];
    final nameKeywords = ['اسم الطالب', 'الاسم الكامل', 'الاسم', 'الطالب', 'student name', 'full name', 'name', 'اسم'];

    int bestIdCol = 0;
    int bestIdScore = -1;
    int bestNameCol = 1;
    int bestNameScore = -1;
    final header = rows.first;
    final checkRows = rows.length > 15 ? rows.sublist(0, 15) : rows;

    for (var c = 0; c < maxCols; c++) {
      int idScore = 0;
      int nameScore = 0;
      if (c < header.length) {
        final h = header[c].trim().toLowerCase();
        if (idKeywords.any((k) => h.contains(k))) idScore += 10;
        if (nameKeywords.any((k) => h.contains(k))) nameScore += 10;
      }
      for (final r in checkRows) {
        if (c >= r.length) continue;
        final v = normalizeDigits(r[c]).trim();
        if (v.isEmpty) continue;
        final digitsOnly = v.replaceAll(RegExp(r'\D'), '');
        if (digitsOnly.length >= 4 && digitsOnly.length <= 20 && digitsOnly.length >= v.length - 1) {
          idScore += 2;
        } else if (RegExp(r'[\u0600-\u06FFa-zA-Z]{2,}').hasMatch(v) && digitsOnly.length < 4) {
          nameScore += 2;
        }
      }
      if (idScore > bestIdScore) {
        bestIdScore = idScore;
        bestIdCol = c;
      }
      if (nameScore > bestNameScore) {
        bestNameScore = nameScore;
        bestNameCol = c;
      }
    }
    if (bestNameCol == bestIdCol && maxCols > 1) {
      bestNameCol = bestIdCol == 0 ? 1 : 0;
    }
    return (idCol: bestIdCol, nameCol: bestNameCol);
  }

  /// Auto-detects `(idCol, scoreCol)` for private grade drops using AR/EN headers & numeric scoring.
  static ({int idCol, int scoreCol}) detectGradeColumns(List<List<String>> rows) {
    if (rows.isEmpty) return (idCol: 0, scoreCol: 1);
    int maxCols = 0;
    for (final r in rows) {
      if (r.length > maxCols) maxCols = r.length;
    }
    if (maxCols <= 1) return (idCol: 0, scoreCol: 0);

    final idKeywords = ['الرقم الجامعي', 'رقم الطالب', 'رقم الجلوس', 'الرقم', 'كود الطالب', 'student id', 'student_id', 'uni id', 'id', 'code'];
    final scoreKeywords = ['الدرجة', 'درجة', 'ميدتيرم', 'فاينل', 'أعمال', 'المجموع', 'score', 'grade', 'mark', 'total', 'midterm'];

    final header = rows.first;
    final sample = rows.length > 20 ? rows.sublist(1, 20) : (rows.length > 1 ? rows.sublist(1) : rows);
    int bestIdCol = 0, bestIdScore = -1;
    int bestScCol = maxCols > 1 ? 1 : 0, bestScScore = -1;

    for (var c = 0; c < maxCols; c++) {
      int idScore = 0, scScore = 0;
      if (c < header.length) {
        final h = header[c].trim().toLowerCase();
        if (idKeywords.any((k) => h.contains(k))) idScore += 10;
        if (scoreKeywords.any((k) => h.contains(k))) scScore += 10;
      }
      for (final r in sample) {
        if (c >= r.length) continue;
        final v = normalizeDigits(r[c]).trim().replaceAll(',', '.');
        if (v.isEmpty) continue;
        final digitsOnly = v.replaceAll(RegExp(r'\D'), '');
        if (digitsOnly.length >= 4 && digitsOnly.length <= 20 && digitsOnly.length >= v.length - 1) {
          idScore += 2;
        } else {
          final n = double.tryParse(v);
          if (n != null && n >= 0 && n <= 200) scScore += 2;
        }
      }
      if (idScore > bestIdScore) {
        bestIdScore = idScore;
        bestIdCol = c;
      }
      if (scScore > bestScScore) {
        bestScScore = scScore;
        bestScCol = c;
      }
    }
    if (bestScCol == bestIdCol && maxCols > 1) {
      bestScCol = bestIdCol == 0 ? 1 : 0;
    }
    return (idCol: bestIdCol, scoreCol: bestScCol);
  }

  /// Builds a valid `.xlsx` workbook directly on the primary native sheet
  /// (avoids `excel ^4` sheet-rename bug that can yield blank sheets in mobile viewers).
  static Uint8List buildCustomExcelBytes({
    required List<String> headers,
    required List<List<String>> rows,
  }) {
    final excel = Excel.createExcel();
    final sheetName = excel.getDefaultSheet() ?? 'Sheet1';
    final sheet = excel[sheetName];
    if (headers.isNotEmpty) {
      sheet.appendRow(headers.map((h) => TextCellValue(h)).toList());
    }
    for (final r in rows) {
      sheet.appendRow(r.map((c) => TextCellValue(c)).toList());
    }
    final encoded = excel.encode();
    if (encoded == null || encoded.isEmpty) {
      throw StateError('Failed to encode Excel workbook');
    }
    return Uint8List.fromList(encoded);
  }

  /// Builds valid RTL-safe multi-column `.pdf` bytes without overflowing A4 page bounds.
  static Future<Uint8List> buildCustomPdfBytes({
    required String title,
    required String subtitle,
    required List<String> headers,
    required List<List<String>> rows,
    pw.ThemeData? overrideTheme,
  }) async {
    final pdfTheme = overrideTheme ?? await _loadArabicPdfTheme();
    String tx(String s) {
      final clean = ArabicPdfHelper.sanitizeForPdf(s);
      final clipped = clean.length > 72 ? '${clean.substring(0, 69)}...' : clean;
      return pdfTheme != null ? ArabicPdfHelper.format(clipped) : clipped;
    }

    final hasAr = ArabicPdfHelper.hasArabic(title) ||
        ArabicPdfHelper.hasArabic(subtitle) ||
        headers.any(ArabicPdfHelper.hasArabic);
    final safeHeaders = headers.isEmpty ? ['Data'] : headers;
    final safeRows = rows.isEmpty
        ? [List<String>.filled(safeHeaders.length, '-')]
        : rows.map((r) {
            if (r.length == safeHeaders.length) return r;
            if (r.length > safeHeaders.length) return r.sublist(0, safeHeaders.length);
            return [...r, ...List<String>.filled(safeHeaders.length - r.length, '-')];
          }).toList();

    final shapedHeaders = (hasAr ? safeHeaders.reversed : safeHeaders).map(tx).toList();
    final shapedRows = safeRows
        .map((r) => (hasAr ? r.reversed : r).map(tx).toList())
        .toList();

    final pageFmt = safeHeaders.length >= 6 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
    final doc = pw.Document(theme: pdfTheme);
    doc.addPage(
      pw.MultiPage(
        pageFormat: pageFmt,
        margin: const pw.EdgeInsets.all(22),
        maxPages: 250,
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 8),
            decoration: const pw.BoxDecoration(
              border: pw.Border(bottom: pw.BorderSide(color: PdfColor.fromInt(0xFF1E3A8A), width: 1.5)),
            ),
            child: pw.Column(
              crossAxisAlignment: hasAr ? pw.CrossAxisAlignment.end : pw.CrossAxisAlignment.start,
              children: [
                pw.Text(tx(title), style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                if (subtitle.trim().isNotEmpty) ...[
                  pw.SizedBox(height: 3),
                  pw.Text(tx(subtitle), style: const pw.TextStyle(fontSize: 10)),
                ],
                pw.SizedBox(height: 2),
                pw.Text(
                  tx('العدد: ${rows.length} | ${fmtDateTime(DateTime.now().millisecondsSinceEpoch)}'),
                  style: const pw.TextStyle(fontSize: 9, color: PdfColor.fromInt(0xFF475569)),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: shapedHeaders,
            data: shapedRows,
            headerStyle: pw.TextStyle(
              fontSize: 9.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF1E3A8A)),
            cellStyle: const pw.TextStyle(fontSize: 9),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF1F5F9)),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            cellAlignment: hasAr ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
            headerAlignment: hasAr ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
            border: pw.TableBorder.all(color: const PdfColor.fromInt(0xFFCBD5E1), width: 0.6),
          ),
        ],
      ),
    );
    return Uint8List.fromList(await doc.save());
  }

  static Future<Directory> _reportsDir() async {
    final docDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docDir.path, 'SajjilReports'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Safely opens the native share/open sheet with explicit MIME type & safe bounds.
  static Future<bool> shareReportFile({
    required String filePath,
    required String title,
    required bool isPdf,
  }) async {
    try {
      final f = File(filePath);
      if (!await f.exists() || await f.length() == 0) return false;
      await Share.shareXFiles(
        [
          XFile(
            filePath,
            mimeType: isPdf
                ? 'application/pdf'
                : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        ],
        text: title,
        sharePositionOrigin: const Rect.fromLTWH(0, 0, 120, 120),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String> _saveAndRecord({
    required String fileName,
    required Uint8List bytes,
    required String title,
    required String kind,
    required int rowCount,
    List<String> headers = const [],
    List<List<String>> rows = const [],
    bool shareNow = true,
  }) async {
    final dir = await _reportsDir();
    final filePath = p.join(dir.path, fileName);
    await File(filePath).writeAsBytes(bytes, flush: true);

    String previewJson = '';
    if (headers.isNotEmpty) {
      try {
        previewJson = jsonEncode({
          'headers': headers,
          'rows': rows.take(120).toList(),
        });
      } catch (_) {}
    }
    try {
      await LocalDbSignalV2.saveLocalReport(
        title: title,
        kind: kind,
        filePath: filePath,
        rowCount: rowCount,
        previewJson: previewJson,
      );
    } catch (_) {}

    if (shareNow) {
      await shareReportFile(filePath: filePath, title: title, isPdf: kind == 'pdf');
    }
    return filePath;
  }

  /// Exports full subject attendance summary (with section & guest notes) to `.xlsx`.
  static Future<String> exportSubjectExcel(Subject subject, {bool shareNow = true}) async {
    final students = await LocalDb.getStudents(subject.id);
    final sessions = await LocalDb.getSessions(subject.id);
    final sections = await LocalDb.getSections(subject.id);
    final secMap = {for (final sec in sections) sec.id: sec};
    final counts = await LocalDb.getPresentCounts(subject.id);
    final bonus = await LocalDb.getAdjustmentTotals(subject.id);

    final headers = <String>[
      'الرقم الجامعي',
      'الاسم',
      'السكشن',
      'الحضور',
      'إجمالي المحاضرات',
      'النسبة',
      'البونص',
      ...sessions.reversed.map(
        (s) => s.title.isNotEmpty
            ? '${s.title} (${s.code})'
            : '${secMap[s.sectionId]?.name ?? ''} ${s.code} (${fmtDateTime(s.startedAt).substring(0, 10)})'.trim(),
      ),
    ];

    final attendanceBySession = <String, Map<String, AttendanceEntry>>{};
    for (final s in sessions) {
      final att = await LocalDb.getAttendance(s.id);
      attendanceBySession[s.id] = {for (final e in att) e.studentId: e};
    }

    final sorted = [...students]..sort((a, b) {
        final pctA = sessions.isEmpty ? 0.0 : (counts[a.studentId] ?? 0) / sessions.length;
        final pctB = sessions.isEmpty ? 0.0 : (counts[b.studentId] ?? 0) / sessions.length;
        final cmp = pctB.compareTo(pctA);
        return cmp != 0 ? cmp : a.name.compareTo(b.name);
      });

    final textRows = <List<String>>[];
    for (final st in sorted) {
      final c = counts[st.studentId] ?? 0;
      final pct = sessions.isEmpty ? '0%' : '${((c / sessions.length) * 100).round()}%';
      final secName = secMap[st.homeSectionId]?.name ?? 'عام';
      final row = <String>[
        st.studentId,
        st.name,
        secName,
        '$c',
        '${sessions.length}',
        pct,
        '${bonus[st.studentId] ?? 0}',
      ];
      for (final s in sessions.reversed) {
        final entry = attendanceBySession[s.id]?[st.studentId];
        if (entry != null) {
          final isGuest = entry.guestFromSectionId.isNotEmpty ||
              (s.sectionId.isNotEmpty && st.homeSectionId.isNotEmpty && s.sectionId != st.homeSectionId);
          row.add(isGuest ? 'حضر (ضيف)' : 'حاضر');
        } else if (s.sectionId.isNotEmpty && st.homeSectionId == s.sectionId) {
          final alt = await LocalDb.getAlternativeSectionAttendanceInWeek(
            subjectId: subject.id,
            weekNumber: s.weekNumber,
            excludeSessionId: s.id,
          );
          final altSec = alt[st.studentId];
          row.add(altSec != null ? 'حضر بديل ($altSec)' : 'غائب');
        } else if (s.sectionId.isNotEmpty && st.homeSectionId.isNotEmpty && s.sectionId != st.homeSectionId) {
          row.add('-');
        } else {
          row.add('غائب');
        }
      }
      textRows.add(row);
    }

    final bytes = buildCustomExcelBytes(headers: headers, rows: textRows);
    final safe = safeFileStem(subject.code.isNotEmpty ? subject.code : subject.name, fallback: 'Subject');
    return _saveAndRecord(
      fileName: 'Sajjil_${safe}_All_Attendance.xlsx',
      bytes: bytes,
      title: '${subject.name} (${subject.code}) — كشف شامل',
      kind: 'excel',
      rowCount: textRows.length,
      headers: headers,
      rows: textRows,
      shareNow: shareNow,
    );
  }

  /// Exports Excel specifically for ONE Section (showing enrolled students + out-of-slot guests + alternative slots).
  static Future<String> exportSectionExcel({
    required Subject subject,
    required SubjectSection section,
    bool shareNow = true,
  }) async {
    final allStudents = await LocalDb.getStudents(subject.id);
    final sections = await LocalDb.getSections(subject.id);
    final secMap = {for (final sec in sections) sec.id: sec};
    final allSessions = await LocalDb.getSessions(subject.id);
    final secSessions = allSessions.where((s) => s.sectionId == section.id).toList();
    final bonus = await LocalDb.getAdjustmentTotals(subject.id);

    final attBySession = <String, Map<String, AttendanceEntry>>{};
    final guestIds = <String>{};
    for (final s in secSessions) {
      final att = await LocalDb.getAttendance(s.id);
      final m = <String, AttendanceEntry>{for (final e in att) e.studentId: e};
      attBySession[s.id] = m;
      for (final e in att) {
        final st = allStudents.where((x) => x.studentId == e.studentId).firstOrNull;
        if (st == null || (st.homeSectionId.isNotEmpty && st.homeSectionId != section.id)) {
          guestIds.add(e.studentId);
        }
      }
    }

    final roster = <StudentRecord>[
      ...allStudents.where((st) => st.homeSectionId == section.id || (st.homeSectionId.isEmpty && secSessions.isNotEmpty)),
      ...allStudents.where((st) => guestIds.contains(st.studentId) && st.homeSectionId != section.id && st.homeSectionId.isNotEmpty),
    ];

    final headers = <String>[
      'الرقم الجامعي',
      'الاسم',
      'الصفة بالسكشن',
      'البونص',
      ...secSessions.reversed.map(
        (s) => s.title.isNotEmpty
            ? s.title
            : 'أسبوع ${s.weekNumber} (${fmtDateTime(s.startedAt).substring(0, 10)})',
      ),
    ];

    final rows = <List<String>>[];
    for (final st in roster) {
      final isGuestHere = st.homeSectionId.isNotEmpty && st.homeSectionId != section.id;
      final roleTxt = isGuestHere
          ? 'ضيف (من ${secMap[st.homeSectionId]?.name ?? "سكشن آخر"})'
          : (st.homeSectionId == section.id ? 'مسجّل بالسكشن' : 'عام');
      final r = <String>[
        st.studentId,
        st.name,
        roleTxt,
        '${bonus[st.studentId] ?? 0}',
      ];
      for (final s in secSessions.reversed) {
        final entry = attBySession[s.id]?[st.studentId];
        if (entry != null) {
          r.add(isGuestHere ? 'حاضر (ضيف)' : 'حاضر');
        } else if (!isGuestHere) {
          final alt = await LocalDb.getAlternativeSectionAttendanceInWeek(
            subjectId: subject.id,
            weekNumber: s.weekNumber,
            excludeSessionId: s.id,
          );
          final altSec = alt[st.studentId];
          r.add(altSec != null ? 'حضر بديل ($altSec)' : 'غائب');
        } else {
          r.add('-');
        }
      }
      rows.add(r);
    }

    final bytes = buildCustomExcelBytes(headers: headers, rows: rows);
    final safeSub = safeFileStem(subject.code.isNotEmpty ? subject.code : subject.name, fallback: 'Subject');
    final safeSec = safeFileStem(section.name, fallback: 'Section');
    return _saveAndRecord(
      fileName: 'Sajjil_${safeSub}_$safeSec.xlsx',
      bytes: bytes,
      title: '${subject.name} — ${section.name}',
      kind: 'excel',
      rowCount: rows.length,
      headers: headers,
      rows: rows,
      shareNow: shareNow,
    );
  }

  static pw.ThemeData? _cachedPdfTheme;

  static Future<pw.ThemeData?> _loadArabicPdfTheme() async {
    if (_cachedPdfTheme != null) return _cachedPdfTheme;
    try {
      final regData = await rootBundle.load('assets/fonts/Amiri-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/Amiri-Bold.ttf');
      _cachedPdfTheme = pw.ThemeData.withFont(
        base: pw.Font.ttf(regData),
        bold: pw.Font.ttf(boldData),
      );
      return _cachedPdfTheme;
    } catch (_) {
      return null;
    }
  }

  /// Generates a clean printable PDF report (with full Arabic font + RTL support) and shares it.
  static Future<String> shareSessionPdf({
    required Subject subject,
    required LectureSession session,
  }) async {
    final students = await LocalDb.getStudentsForSession(subject.id, session.id);
    final sections = await LocalDb.getSections(subject.id);
    final secMap = {for (final sec in sections) sec.id: sec};
    final entries = await LocalDb.getAttendance(session.id);
    final presentMap = {for (final e in entries) e.studentId: e};
    final altWeek = session.sectionId.isNotEmpty
        ? await LocalDb.getAlternativeSectionAttendanceInWeek(
            subjectId: subject.id,
            weekNumber: session.weekNumber,
            excludeSessionId: session.id,
          )
        : <String, String>{};
    final ar = appLang.value == 'ar';

    final filtered = session.sectionId.isEmpty
        ? students
        : students.where((st) {
            final inSec = st.homeSectionId == session.sectionId || st.homeSectionId.isEmpty;
            return inSec || presentMap.containsKey(st.studentId);
          }).toList();

    final headers = ar ? ['#', 'الرقم الجامعي', 'الاسم', 'الحالة', 'الطريقة'] : ['#', 'Student ID', 'Name', 'Status', 'Method'];
    final rows = List<List<String>>.generate(filtered.length, (i) {
      final st = filtered[i];
      final entry = presentMap[st.studentId];
      final altSec = altWeek[st.studentId];
      final isGuest = entry != null &&
          (entry.guestFromSectionId.isNotEmpty ||
              (session.sectionId.isNotEmpty && st.homeSectionId.isNotEmpty && st.homeSectionId != session.sectionId));
      final statusTxt = entry != null
          ? (isGuest
              ? (ar ? 'حاضر (ضيف من ${secMap[entry.guestFromSectionId]?.name ?? secMap[st.homeSectionId]?.name ?? "سكشن آخر"})' : 'Present (Guest)')
              : (ar ? 'حاضر' : 'Present'))
          : (altSec != null ? (ar ? 'حضر بديل ($altSec)' : 'Attended ($altSec)') : (ar ? 'غائب' : 'Absent'));
      return [
        '${i + 1}',
        st.studentId,
        st.name,
        statusTxt,
        entry?.method.toUpperCase() ?? '-',
      ];
    });

    final lecLabel = session.title.isNotEmpty
        ? '${session.title} (${session.code})'
        : (ar ? 'كود ${session.code}' : 'Code ${session.code}');
    final secLabel = session.sectionId.isNotEmpty ? ' • ${secMap[session.sectionId]?.name ?? ''}' : '';
    final bytes = await buildCustomPdfBytes(
      title: ar ? 'تقرير حضور سجّل - ${subject.name}' : 'Sajjil Attendance - ${subject.name}',
      subtitle: '$lecLabel$secLabel | ${ar ? "الحضور" : "Present"}: ${presentMap.length}/${filtered.length}',
      headers: headers,
      rows: rows,
    );
    final safe = safeFileStem(subject.code.isNotEmpty ? subject.code : subject.name, fallback: 'Subject');
    final lecPart = session.title.isNotEmpty ? safeFileStem(session.title, fallback: 'Lec_${session.code}') : 'Lec_${session.code}';
    return _saveAndRecord(
      fileName: 'Sajjil_${safe}_$lecPart.pdf',
      bytes: bytes,
      title: '${subject.name} - $lecLabel',
      kind: 'pdf',
      rowCount: rows.length,
      headers: headers,
      rows: rows,
      shareNow: true,
    );
  }

  /// Exports a single lecture or section-date attendance sheet to Excel!
  static Future<String> exportSessionExcel({
    required Subject subject,
    required LectureSession session,
  }) async {
    final students = await LocalDb.getStudentsForSession(subject.id, session.id);
    final sections = await LocalDb.getSections(subject.id);
    final secMap = {for (final sec in sections) sec.id: sec};
    final entries = await LocalDb.getAttendance(session.id);
    final bonus = await LocalDb.getAdjustmentTotals(subject.id);
    final presentMap = {for (final e in entries) e.studentId: e};
    final altWeek = session.sectionId.isNotEmpty
        ? await LocalDb.getAlternativeSectionAttendanceInWeek(
            subjectId: subject.id,
            weekNumber: session.weekNumber,
            excludeSessionId: session.id,
          )
        : <String, String>{};

    final filtered = session.sectionId.isEmpty
        ? students
        : students.where((st) {
            final inSec = st.homeSectionId == session.sectionId || st.homeSectionId.isEmpty;
            return inSec || presentMap.containsKey(st.studentId);
          }).toList();

    final headers = ['#', 'الرقم الجامعي', 'الاسم', 'السكشن الأساسي', 'الحالة', 'البونص', 'الطريقة'];
    final rows = <List<String>>[];
    for (var i = 0; i < filtered.length; i++) {
      final st = filtered[i];
      final entry = presentMap[st.studentId];
      final altSec = altWeek[st.studentId];
      final isGuest = entry != null &&
          (entry.guestFromSectionId.isNotEmpty ||
              (session.sectionId.isNotEmpty && st.homeSectionId.isNotEmpty && st.homeSectionId != session.sectionId));
      final guestName = secMap[entry?.guestFromSectionId ?? '']?.name ?? secMap[st.homeSectionId]?.name ?? 'سكشن آخر';
      final statusTxt = entry != null
          ? (isGuest ? 'حاضر (ضيف من $guestName)' : 'حاضر')
          : (altSec != null ? 'حضر في ميعاد بديل ($altSec)' : 'غائب');
      rows.add([
        '${i + 1}',
        st.studentId,
        st.name,
        secMap[st.homeSectionId]?.name ?? 'عام',
        statusTxt,
        '${bonus[st.studentId] ?? 0}',
        entry?.method.toUpperCase() ?? '-',
      ]);
    }

    final bytes = buildCustomExcelBytes(headers: headers, rows: rows);
    final safe = safeFileStem(subject.code.isNotEmpty ? subject.code : subject.name, fallback: 'Subject');
    final lecPart = session.title.isNotEmpty ? safeFileStem(session.title, fallback: 'Lec_${session.code}') : 'Lec_${session.code}';
    return _saveAndRecord(
      fileName: 'Sajjil_${safe}_$lecPart.xlsx',
      bytes: bytes,
      title: '${subject.name}${session.title.isNotEmpty ? " - ${session.title}" : " - ${session.code}"}',
      kind: 'excel',
      rowCount: rows.length,
      headers: headers,
      rows: rows,
      shareNow: true,
    );
  }

  /// Exports a CUSTOM filtered Excel sheet safely onto disk, saves to local archive, and shares!
  static Future<({String path, int rowCount})> exportCustomFilteredExcel({
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
    bool shareNow = true,
  }) async {
    final bytes = buildCustomExcelBytes(headers: headers, rows: rows);
    final stem = safeFileStem(title, fallback: 'Custom_Report');
    final stamp = DateTime.now().millisecondsSinceEpoch % 100000;
    final path = await _saveAndRecord(
      fileName: 'Sajjil_${stem}_$stamp.xlsx',
      bytes: bytes,
      title: title,
      kind: 'excel',
      rowCount: rows.length,
      headers: headers,
      rows: rows,
      shareNow: shareNow,
    );
    return (path: path, rowCount: rows.length);
  }

  /// Exports a CUSTOM filtered PDF report safely onto disk, saves to local archive, and shares!
  static Future<({String path, int rowCount})> exportCustomPdf({
    required String title,
    required String subtitle,
    required List<String> headers,
    required List<List<String>> rows,
    bool shareNow = true,
  }) async {
    final bytes = await buildCustomPdfBytes(
      title: title,
      subtitle: subtitle,
      headers: headers,
      rows: rows,
    );
    final stem = safeFileStem(title, fallback: 'Custom_Report');
    final stamp = DateTime.now().millisecondsSinceEpoch % 100000;
    final path = await _saveAndRecord(
      fileName: 'Sajjil_${stem}_$stamp.pdf',
      bytes: bytes,
      title: title,
      kind: 'pdf',
      rowCount: rows.length,
      headers: headers,
      rows: rows,
      shareNow: shareNow,
    );
    return (path: path, rowCount: rows.length);
  }
}
