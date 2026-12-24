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
  /// Reads an .xlsx or .csv file into a simple matrix of trimmed strings.
  static Future<ImportTable?> pickSpreadsheet() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.first;
    final bytes = file.bytes ?? (file.path != null ? await File(file.path!).readAsBytes() : null);
    if (bytes == null || bytes.isEmpty) return null;

    final ext = p.extension(file.name).toLowerCase();
    final rows = <List<String>>[];

    if (ext == '.csv') {
      final text = utf8.decode(bytes, allowMalformed: true);
      for (final line in const LineSplitter().convert(text)) {
        if (line.trim().isEmpty) continue;
        rows.add(line.split(',').map((c) => c.trim().replaceAll('"', '')).toList());
      }
    } else {
      final book = Excel.decodeBytes(bytes);
      if (book.tables.isNotEmpty) {
        final sheet = book.tables.values.first;
        for (final row in sheet.rows) {
          final parsed = row.map((cell) => (cell?.value?.toString() ?? '').trim()).toList();
          if (parsed.any((c) => c.isNotEmpty)) {
            rows.add(parsed);
          }
        }
      }
    }

    if (rows.isEmpty) return null;
    return ImportTable(rows: rows, fileName: file.name);
  }

  /// Exports full subject attendance summary to an .xlsx file and opens share sheet.
  static Future<String> exportSubjectExcel(Subject subject) async {
    final students = await LocalDb.getStudents(subject.id);
    final sessions = await LocalDb.getSessions(subject.id);
    final counts = await LocalDb.getPresentCounts(subject.id);
    final bonus = await LocalDb.getAdjustmentTotals(subject.id);

    final excel = Excel.createExcel();
    final sheetName = 'Attendance';
    excel.rename(excel.getDefaultSheet() ?? 'Sheet1', sheetName);
    final sheet = excel[sheetName];

    final headers = <CellValue>[
      TextCellValue('Student ID'),
      TextCellValue('Name'),
      TextCellValue('Present Count'),
      TextCellValue('Total Lectures'),
      TextCellValue('Percent'),
      TextCellValue('Bonus/Penalty'),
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

    for (var i = 0; i < sorted.length; i++) {
      final st = sorted[i];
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
        row.add(TextCellValue(ok ? 'P' : 'A'));
      }
      sheet.appendRow(row);
    }

    final dir = await getApplicationDocumentsDirectory();
    final safe = subject.code.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final filePath = p.join(dir.path, 'sajjil_${safe}_attendance.xlsx');
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Failed to encode Excel file');
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(filePath)],
      text: '${subject.name} (${subject.code}) - Sajjil Attendance',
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
    final filePath = p.join(dir.path, 'sajjil_${subject.code}_${session.code}.pdf');
    final bytes = await doc.save();
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(filePath)],
      text: '${subject.name} — Lecture ${session.code}',
    );
    return filePath;
  }

  /// Exports a single lecture attendance sheet to Excel (100% Arabic Unicode safe!).
  static Future<String> exportSessionExcel({
    required Subject subject,
    required LectureSession session,
  }) async {
    final students = await LocalDb.getStudents(subject.id);
    final entries = await LocalDb.getAttendance(session.id);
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
        TextCellValue(entry?.method.toUpperCase() ?? '-'),
        TextCellValue(entry?.deviceTag ?? '-'),
      ]);
    }

    final dir = await getApplicationDocumentsDirectory();
    final safe = subject.code.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final filePath = p.join(dir.path, 'sajjil_${safe}_${session.code}.xlsx');
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Failed to encode Excel file');
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(filePath)],
      text: '${subject.name} (${subject.code}) — محاضرة ${session.code}',
    );
    return filePath;
  }

  /// Exports a CUSTOM filtered Excel sheet (used by `AI Pro`: e.g. absent only, <75%, ≥90%, bonus holders!).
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
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final filePath = p.join(dir.path, 'sajjil_custom_$stamp.xlsx');
    final bytes = excel.encode();
    if (bytes == null) throw StateError('Failed to encode custom Excel file');
    await File(filePath).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles([XFile(filePath)], text: title);
    return (path: filePath, rowCount: rows.length);
  }

  /// Exports a CUSTOM filtered PDF report (used by `AI Pro`).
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
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final filePath = p.join(dir.path, 'sajjil_custom_$stamp.pdf');
    await File(filePath).writeAsBytes(await doc.save(), flush: true);
    await Share.shareXFiles([XFile(filePath)], text: title);
    return (path: filePath, rowCount: rows.length);
  }
}
