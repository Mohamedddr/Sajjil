import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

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
    if (v is TextCellValue) return v.value.toString().trim();
    if (v is FormulaCellValue) return v.formula.trim();
    return v.toString().trim();
  }

  /// Pure, unit-testable parser supporting:
  ///   - `.xlsx` (auto-detected by extension OR ZIP magic bytes `PK\x03\x04`!)
  ///   - `.csv` / `.tsv` (UTF-8 BOM safe, auto-detects `,`, `;`, or `\t` delimiter!)
  static ImportTable parseSpreadsheetBytes(List<int> bytes, String fileName) {
    if (bytes.isEmpty) {
      throw const FormatException('الملف فاضي (0 بايت).');
    }
    final ext = p.extension(fileName).toLowerCase();
    final isZipXlsx = bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
    final rows = <List<String>>[];

    if (ext == '.xls' && !isZipXlsx) {
      throw const FormatException('صيغة .xls القديمة مش مدعومة — افتح الملف في Excel واحفظه كـ .xlsx أو .csv.');
    }

    if (isZipXlsx || ext == '.xlsx') {
      final book = Excel.decodeBytes(bytes);
      if (book.tables.isEmpty) {
        throw const FormatException('ملف Excel لا يحتوي على أي صفحات (Sheets).');
      }
      // Pick the first non-empty sheet!
      for (final sheet in book.tables.values) {
        if (sheet.rows.isEmpty) continue;
        for (final row in sheet.rows) {
          final parsed = row.map(extractCellText).toList();
          if (parsed.any((c) => c.isNotEmpty)) {
            rows.add(parsed);
          }
        }
        if (rows.isNotEmpty) break;
      }
    } else {
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.startsWith('\uFEFF')) text = text.substring(1); // Strip UTF-8 BOM
      final lines = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).toList();
      if (lines.isEmpty) {
        throw const FormatException('الملف النصي فاضي.');
      }
      final sample = lines.first;
      final delim = sample.contains('\t')
          ? '\t'
          : (sample.split(';').length > sample.split(',').length ? ';' : ',');
      for (final line in lines) {
        final cells = _splitCsvLine(line, delim);
        if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
      }
    }

    if (rows.isEmpty) {
      throw const FormatException('ملقيناش أي صفوف بيانات جوه الملف.');
    }
    return ImportTable(rows: rows, fileName: fileName);
  }

  static List<String> _splitCsvLine(String line, String delim) {
    final out = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (ch == delim && !inQuotes) {
        out.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString().trim());
    return out;
  }

  /// Picks an `.xlsx` or `.csv` file reliably across ALL Android file managers (`FileType.any`).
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

  /// Generates a clean printable PDF report for a single lecture session and shares it.
  static Future<String> shareSessionPdf({
    required Subject subject,
    required LectureSession session,
  }) async {
    final students = await LocalDb.getStudents(subject.id);
    final entries = await LocalDb.getAttendance(session.id);
    final presentMap = {for (final e in entries) e.studentId: e};

    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (ctx) => [
          pw.Header(
            level: 0,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Sajjil - Attendance Report', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                pw.Text('Subject: ${subject.name} (${subject.code})'),
                pw.Text('Lecture Code: ${session.code} | Date: ${fmtDateTime(session.startedAt)}'),
                pw.Text('Present: ${presentMap.length} / ${students.length}'),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: const ['#', 'Student ID', 'Name', 'Status', 'Method'],
            data: List<List<String>>.generate(students.length, (i) {
              final st = students[i];
              final entry = presentMap[st.studentId];
              return [
                '${i + 1}',
                st.studentId,
                st.name,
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

  /// Exports a CUSTOM filtered PDF report with clean readable title-based filename!
  static Future<({String path, int rowCount})> exportCustomPdf({
    required String title,
    required String subtitle,
    required List<String> headers,
    required List<List<String>> rows,
  }) async {
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (ctx) => [
          pw.Header(
            level: 0,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Sajjil - Custom Report', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                pw.Text(subtitle),
                pw.Text('Rows: ${rows.length} | Generated: ${fmtDateTime(DateTime.now().millisecondsSinceEpoch)}'),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(headers: headers, data: rows),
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
