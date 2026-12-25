import 'dart:convert';
import 'dart:io';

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
  ///   - Fixes `DoubleCellValue(202610012.0)` turning into `"2026100120"`!
  ///   - Fixes scientific notation IDs (`2.0261E+8` -> `"202610000"`)!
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

  /// Cleans Excel raw numeric XML text such as `202610012.0` or `2.02610012E+8`.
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

  /// Battle-tested manual `.xlsx` reader (inspired by Mawgood, hardened further):
  ///   - Decodes the ZIP directly with `package:archive`, bypassing `excel: ^4`'s brittle decoder!
  ///   - Supports `sharedStrings.xml`, rich text runs, `inlineStr`, formula `str`, booleans, numeric IDs.
  ///   - Handles case/backslash-normalized paths & optional XML namespace prefixes (`<x:row>`, `<x:c>`).
  ///   - Picks the worksheet with the MOST non-empty rows automatically.
  static List<List<String>> parseXlsxManual(List<int> bytes) {
    final zip = ar.ZipDecoder().decodeBytes(bytes);

    String normZipPath(String name) => name.replaceAll('\\', '/').toLowerCase();

    String? readEntry(String lowerPath) {
      for (final f in zip.files) {
        if (normZipPath(f.name) == lowerPath) {
          return utf8.decode(f.content as List<int>, allowMalformed: true);
        }
      }
      return null;
    }

    final hasWorksheet = zip.files.any((f) => RegExp(r'^xl/worksheets/[^/]+\.xml$').hasMatch(normZipPath(f.name)));
    if (!hasWorksheet) {
      throw const FormatException('الملف المضغوط ده مش جدول Excel (.xlsx) — ممكن يكون ملف Word أو أرشيف عادي.');
    }

    final shared = <String>[];
    final ss = readEntry('xl/sharedstrings.xml');
    if (ss != null) {
      for (final m in RegExp(r'<(?:[A-Za-z0-9_]+:)?si(?:\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_]+:)?si>', dotAll: true).allMatches(ss)) {
        shared.add(_xmlTexts(m[1] ?? ''));
      }
    }

    List<List<String>> best = [];
    for (final f in zip.files) {
      final path = normZipPath(f.name);
      if (!RegExp(r'^xl/worksheets/[^/]+\.xml$').hasMatch(path)) continue;
      final xml = utf8.decode(f.content as List<int>, allowMalformed: true);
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
          if (type == 'inlineStr') {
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
    final isZip = _startsWithBytes(bytes, const [0x50, 0x4B, 0x03, 0x04]) ||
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

    List<List<String>> rows = [];

    if (isZip) {
      FormatException? nonExcelZip;
      try {
        rows = parseXlsxManual(bytes);
      } on FormatException catch (fe) {
        nonExcelZip = fe;
      } catch (_) {}

      if (rows.isEmpty && nonExcelZip != null) {
        throw nonExcelZip;
      }

      if (rows.isEmpty) {
        try {
          final book = Excel.decodeBytes(bytes);
          for (final sheet in book.tables.values) {
            final candidate = <List<String>>[];
            for (final row in sheet.rows) {
              final parsed = row.map(extractCellText).toList();
              if (parsed.any((c) => c.isNotEmpty)) candidate.add(parsed);
            }
            if (candidate.length > rows.length) rows = candidate;
          }
        } catch (_) {
          throw const FormatException(
            'ملف الـ Excel (.xlsx) فيه تنسيق غير قياسي — افتحه في Google Sheets أو Excel واعمل Save As بصيغة .xlsx أو .csv وجرّب تاني.',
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

  /// Picks an `.xlsx`, `.xls` (HTML/XML exports supported!), or `.csv` file reliably across ALL Android file managers.
  static Future<ImportTable?> pickSpreadsheet() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.first;
    final bytes = file.bytes ?? (file.path != null ? await File(file.path!).readAsBytes() : null);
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

  /// Exports full subject attendance summary to an `.xlsx` file with clean predictable name.
  static Future<String> exportSubjectExcel(Subject subject) async {
    final students = await LocalDb.getStudents(subject.id);
    final sessions = await LocalDb.getSessions(subject.id);
    final counts = await LocalDb.getPresentCounts(subject.id);
    final bonus = await LocalDb.getAdjustmentTotals(subject.id);

    final excel = Excel.createExcel();
    const sheetName = 'Attendance';
    excel.rename(excel.getDefaultSheet() ?? 'Sheet1', sheetName);
    final sheet = excel[sheetName];

    final headers = <CellValue>[
      TextCellValue('الرقم الجامعي'),
      TextCellValue('الاسم'),
      TextCellValue('الحضور'),
      TextCellValue('إجمالي المحاضرات'),
      TextCellValue('النسبة'),
      TextCellValue('البونص'),
    ];
    for (final s in sessions.reversed) {
      headers.add(TextCellValue('${s.code} (${fmtDateTime(s.startedAt).substring(0, 10)})'));
    }
    sheet.appendRow(headers);

    final attendanceBySession = <String, Set<String>>{};
    for (final s in sessions) {
      final att = await LocalDb.getAttendance(s.id);
      attendanceBySession[s.id] = att.map((e) => e.studentId).toSet();
    }

    final sorted = [...students]..sort((a, b) {
        final pctA = sessions.isEmpty ? 0.0 : (counts[a.studentId] ?? 0) / sessions.length;
        final pctB = sessions.isEmpty ? 0.0 : (counts[b.studentId] ?? 0) / sessions.length;
        final cmp = pctB.compareTo(pctA);
        return cmp != 0 ? cmp : a.name.compareTo(b.name);
      });

    for (final st in sorted) {
      final c = counts[st.studentId] ?? 0;
      final pct = sessions.isEmpty ? '0%' : '${((c / sessions.length) * 100).round()}%';
      final row = <CellValue>[
        TextCellValue(st.studentId),
        TextCellValue(st.name),
        IntCellValue(c),
        IntCellValue(sessions.length),
        TextCellValue(pct),
        IntCellValue(bonus[st.studentId] ?? 0),
      ];
      for (final s in sessions.reversed) {
        final ok = attendanceBySession[s.id]?.contains(st.studentId) ?? false;
        row.add(TextCellValue(ok ? 'حاضر' : 'غائب'));
      }
      sheet.appendRow(row);
    }

    final dir = await getApplicationDocumentsDirectory();
    final safe = safeFileStem(subject.code.isNotEmpty ? subject.code : subject.name, fallback: 'Subject');
    final filePath = p.join(dir.path, 'Sajjil_${safe}_All_Attendance.xlsx');
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Failed to encode Excel file');
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(filePath)],
      text: '${subject.name} (${subject.code}) — كشف الحضور الشامل',
    );
    return filePath;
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
    final students = await LocalDb.getStudents(subject.id);
    final entries = await LocalDb.getAttendance(session.id);
    final presentMap = {for (final e in entries) e.studentId: e};
    final pdfTheme = await _loadArabicPdfTheme();
    final ar = appLang.value == 'ar';
    String tx(String s) => pdfTheme != null ? ArabicPdfHelper.format(s) : s;

    final doc = pw.Document(theme: pdfTheme);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (ctx) => [
          pw.Header(
            level: 0,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  tx(ar ? 'تقرير حضور سجّل' : 'Sajjil - Attendance Report'),
                  style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
                ),
                pw.SizedBox(height: 4),
                pw.Text(tx(ar ? 'المادة: ${subject.name} (${subject.code})' : 'Subject: ${subject.name} (${subject.code})')),
                pw.Text(tx(ar ? 'كود المحاضرة: ${session.code} | ${fmtDateTime(session.startedAt)}' : 'Lecture Code: ${session.code} | Date: ${fmtDateTime(session.startedAt)}')),
                pw.Text(tx(ar ? 'الحضور: ${presentMap.length} / ${students.length}' : 'Present: ${presentMap.length} / ${students.length}')),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: ar
                ? [tx('الطريقة'), tx('الحالة'), tx('الاسم'), tx('الرقم الجامعي'), '#']
                : const ['#', 'Student ID', 'Name', 'Status', 'Method'],
            data: List<List<String>>.generate(students.length, (i) {
              final st = students[i];
              final entry = presentMap[st.studentId];
              if (ar) {
                return [
                  entry?.method.toUpperCase() ?? '-',
                  tx(entry != null ? 'حاضر' : 'غائب'),
                  tx(st.name),
                  st.studentId,
                  '${i + 1}',
                ];
              }
              return [
                '${i + 1}',
                st.studentId,
                tx(st.name),
                entry != null ? 'Present' : 'Absent',
                entry?.method.toUpperCase() ?? '-',
              ];
            }),
          ),
        ],
      ),
    );

    final dir = await getApplicationDocumentsDirectory();
    final safe = safeFileStem(subject.code.isNotEmpty ? subject.code : subject.name, fallback: 'Subject');
    final filePath = p.join(dir.path, 'Sajjil_${safe}_Lec_${session.code}.pdf');
    final bytes = await doc.save();
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(filePath)],
      text: '${subject.name} — محاضرة ${session.code}',
    );
    return filePath;
  }

  /// Exports a single lecture attendance sheet to Excel with clean lecture-named file!
  static Future<String> exportSessionExcel({
    required Subject subject,
    required LectureSession session,
  }) async {
    final students = await LocalDb.getStudents(subject.id);
    final entries = await LocalDb.getAttendance(session.id);
    final bonus = await LocalDb.getAdjustmentTotals(subject.id);
    final presentMap = {for (final e in entries) e.studentId: e};

    final excel = Excel.createExcel();
    const sheetName = 'Lecture';
    excel.rename(excel.getDefaultSheet() ?? 'Sheet1', sheetName);
    final sheet = excel[sheetName];

    sheet.appendRow([
      TextCellValue('#'),
      TextCellValue('الرقم الجامعي'),
      TextCellValue('الاسم'),
      TextCellValue('الحالة'),
      TextCellValue('البونص'),
      TextCellValue('الطريقة'),
      TextCellValue('الجهاز'),
    ]);

    for (var i = 0; i < students.length; i++) {
      final st = students[i];
      final entry = presentMap[st.studentId];
      sheet.appendRow([
        IntCellValue(i + 1),
        TextCellValue(st.studentId),
        TextCellValue(st.name),
        TextCellValue(entry != null ? 'حاضر' : 'غائب'),
        IntCellValue(bonus[st.studentId] ?? 0),
        TextCellValue(entry?.method.toUpperCase() ?? '-'),
        TextCellValue(entry?.deviceTag ?? '-'),
      ]);
    }

    final dir = await getApplicationDocumentsDirectory();
    final safe = safeFileStem(subject.code.isNotEmpty ? subject.code : subject.name, fallback: 'Subject');
    final filePath = p.join(dir.path, 'Sajjil_${safe}_Lec_${session.code}.xlsx');
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Failed to encode Excel file');
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(filePath)],
      text: '${subject.name} (${subject.code}) — محاضرة ${session.code}',
    );
    return filePath;
  }

  /// Exports a CUSTOM filtered Excel sheet with clean readable title-based filename!
  static Future<({String path, int rowCount})> exportCustomFilteredExcel({
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
  }) async {
    final excel = Excel.createExcel();
    const sheetName = 'Report';
    excel.rename(excel.getDefaultSheet() ?? 'Sheet1', sheetName);
    final sheet = excel[sheetName];
    sheet.appendRow(headers.map((h) => TextCellValue(h)).toList());
    for (final r in rows) {
      sheet.appendRow(r.map((c) => TextCellValue(c)).toList());
    }
    final dir = await getApplicationDocumentsDirectory();
    final stem = safeFileStem(title, fallback: 'Custom_Report');
    final filePath = p.join(dir.path, 'Sajjil_$stem.xlsx');
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Failed to encode custom Excel file');
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles([XFile(filePath)], text: title);
    return (path: filePath, rowCount: rows.length);
  }

  /// Exports a CUSTOM filtered PDF report (with Arabic font + RTL shaping) & readable filename!
  static Future<({String path, int rowCount})> exportCustomPdf({
    required String title,
    required String subtitle,
    required List<String> headers,
    required List<List<String>> rows,
  }) async {
    final pdfTheme = await _loadArabicPdfTheme();
    String tx(String s) => pdfTheme != null ? ArabicPdfHelper.format(s) : s;
    final hasAr = ArabicPdfHelper.hasArabic(title) || headers.any(ArabicPdfHelper.hasArabic);
    final shapedHeaders = hasAr ? headers.reversed.map(tx).toList() : headers.map(tx).toList();
    final shapedRows = rows
        .map((r) => (hasAr ? r.reversed : r).map(tx).toList())
        .toList();

    final doc = pw.Document(theme: pdfTheme);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (ctx) => [
          pw.Header(
            level: 0,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(tx(title), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                pw.Text(tx(subtitle)),
                pw.Text(tx('العدد: ${rows.length} | ${fmtDateTime(DateTime.now().millisecondsSinceEpoch)}')),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(headers: shapedHeaders, data: shapedRows),
        ],
      ),
    );
    final dir = await getApplicationDocumentsDirectory();
    final stem = safeFileStem(title, fallback: 'Custom_Report');
    final filePath = p.join(dir.path, 'Sajjil_$stem.pdf');
    await File(filePath).writeAsBytes(await doc.save(), flush: true);
    await Share.shareXFiles([XFile(filePath)], text: title);
    return (path: filePath, rowCount: rows.length);
  }
}
