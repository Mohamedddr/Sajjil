import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as ar;
import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:sajjil/core/arabic_pdf.dart';
import 'package:sajjil/core/i18n.dart';
import 'package:sajjil/core/runtime_guard.dart';
import 'package:sajjil/core/security.dart';
import 'package:sajjil/core/signal_v2.dart';
import 'package:sajjil/core/supabase_config.dart';
import 'package:sajjil/data/models.dart';
import 'package:sajjil/services/backup_service.dart';
import 'package:sajjil/services/report_service.dart';
import 'package:sajjil/services/supabase_service.dart';
import 'package:sajjil/widgets/floating_ai_orb.dart';

void main() {
  group('SignalV2 protocol', () {
    test('auto-detects AT 4-digit and BR 5-digit codes with exact hop count', () {
      final at = SignalV2.detectFromCode('2345');
      expect(at.isValid, isTrue);
      expect(at.mode, LectureMode.at);
      expect(at.maxHops, 0);

      final br0 = SignalV2.detectFromCode('31234');
      expect(br0.isValid, isTrue);
      expect(br0.mode, LectureMode.br);
      expect(br0.maxHops, 0);

      final br2 = SignalV2.detectFromCode('59999');
      expect(br2.isValid, isTrue);
      expect(br2.mode, LectureMode.br);
      expect(br2.maxHops, 2);

      final br5 = SignalV2.detectFromCode('70001');
      expect(br5.isValid, isTrue);
      expect(br5.maxHops, 5);

      final bad = SignalV2.detectFromCode('12');
      expect(bad.isValid, isFalse);
    });

    test('BR 17-byte ASCII packet round-trips accurately', () {
      final tok = SignalV2.signToken(secret: 'test-secret-123', slot: 123456);
      expect(tok.length, 8);
      final txt = SignalV2.buildBrText(code5: '54321', hop: 1, accIndex: 2, tokenHex8: tok);
      expect(txt.length, 17);
      final parsed = SignalV2.parseBrText(txt);
      expect(parsed, isNotNull);
      expect(parsed!.code, '54321');
      expect(parsed.hop, 1);
      expect(parsed.accIndex, 2);
      expect(parsed.tokenHex8, tok);
    });

    test('AT ASCII packet round-trips accurately', () {
      final txt = SignalV2.buildAtText(studentId: '202500101', code4: '3456');
      final parsed = SignalV2.parseAtText(txt);
      expect(parsed, isNotNull);
      expect(parsed!.isStudent, isTrue);
      expect(parsed.studentId, '202500101');
      expect(parsed.code, '3456');
    });

    test('iOS SigV2 UUID CRC8 encodes & decodes doctor and student packets', () {
      final stuUuid = SignalV2.bytesToUuid(SignalV2.encodeSigV2Student('202500101', '2468'));
      final stu = SignalV2.decodeSigV2FromUuids([stuUuid]);
      expect(stu, isNotNull);
      expect(stu!.isStudent, isTrue);
      expect(stu.studentId, '202500101');
      expect(stu.code, '2468');

      final tok = SignalV2.signToken(secret: 'ios-secret', slot: 999999);
      final docUuid = SignalV2.bytesToUuid(SignalV2.encodeSigV2Doctor('61234', 2, 3, tok));
      final doc = SignalV2.decodeSigV2FromUuids([docUuid]);
      expect(doc, isNotNull);
      expect(doc!.isStudent, isFalse);
      expect(doc.code, '61234');
      expect(doc.hop, 2);
      expect(doc.accIndex, 3);
      expect(doc.tokenHex8, tok);
    });
  });

  group('SajjilSecurity rotating QR', () {
    test('embeds bslot and btok for live Supabase proof upload', () {
      final raw = SajjilSecurity.buildQrPayload(
        sessionId: 'sess-1',
        subjectName: 'OS',
        code: '54321',
        secret: 'qr-secret',
      );
      final parsed = SajjilSecurity.parseQrPayload(raw);
      expect(parsed, isNotNull);
      expect(parsed!['app'], 'sajjil');
      expect(parsed['code'], '54321');
      expect(parsed['bslot'], isA<int>());
      expect('${parsed['btok']}'.length, 8);

      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['bslot'], parsed['bslot']);
    });
  });

  group('ReportService spreadsheet importer & filenames', () {
    test('parses real xlsx with DoubleCellValue IDs without trailing zero bug', () {
      final xl = Excel.createExcel();
      final sh = xl[xl.getDefaultSheet()!];
      sh.appendRow([TextCellValue('الاسم'), TextCellValue('الرقم الجامعي')]);
      sh.appendRow([TextCellValue('يوسف عماد'), DoubleCellValue(202500101.0)]);
      sh.appendRow([TextCellValue('مريم عادل'), IntCellValue(202500104)]);
      final bytes = xl.encode()!;

      final parsed = ReportService.parseSpreadsheetBytes(bytes, 'students.xlsx');
      expect(parsed.rows.length, 3);
      expect(parsed.rows[1][1], '202500101'); // NOT 2025001010!
      expect(parsed.rows[2][1], '202500104');

      final det = ReportService.detectStudentColumns(parsed.rows);
      expect(det.idCol, 1);
      expect(det.nameCol, 0);
    });

    test('parses UTF-8 BOM semicolon CSV accurately', () {
      final csv = '\uFEFF202500101;طارق نبيل\n202500103;عمر طارق\n';
      final parsed = ReportService.parseSpreadsheetBytes(utf8.encode(csv), 'list.csv');
      expect(parsed.rows.length, 2);
      expect(parsed.rows[0][0], '202500101');
      expect(parsed.rows[0][1], 'طارق نبيل');
    });

    test('produces clean readable file stems', () {
      expect(ReportService.safeFileStem('CS301: غياب/أقل من 75%'), 'CS301_غياب_أقل_من_75%');
      expect(ReportService.safeFileStem('///'), 'Report');
    });

    test('rejects legacy binary .xls with helpful message', () {
      expect(
        () => ReportService.parseSpreadsheetBytes([0xD0, 0xCF, 0x11, 0xE0], 'old.xls'),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects binary garbage even when disguised with .csv or no extension', () {
      final garbage = List<int>.generate(128, (i) => i % 256);
      expect(
        () => ReportService.parseSpreadsheetBytes(garbage, 'students.csv'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ReportService.parseSpreadsheetBytes([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1], 'students'),
        throwsA(isA<FormatException>()),
      );
      final highBytes = List<int>.filled(200, 0xFF);
      expect(
        () => ReportService.parseSpreadsheetBytes(highBytes, 'unknown_file'),
        throwsA(isA<FormatException>()),
      );
    });

    test('parses non-standard xlsx via manual archive+XML reader (sharedStrings, inlineStr, namespace, largest sheet)', () {
      final archive = ar.Archive();
      void addXml(String name, String xml) {
        final data = utf8.encode(xml);
        archive.addFile(ar.ArchiveFile(name, data.length, data));
      }

      addXml(
        'xl/sharedStrings.xml',
        '''<?xml version="1.0" encoding="UTF-8"?>
<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <si><t>الرقم الجامعي</t></si>
  <si><r><t>يوسف </t></r><r><t>عماد &amp; علي</t></r></si>
</sst>''',
      );
      addXml(
        'xl/worksheets/sheet1.xml',
        '''<x:worksheet xmlns:x="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <x:sheetData><x:row r="1"><x:c r="A1" t="inlineStr"><x:is><x:t>Cover</x:t></x:is></x:c></x:row></x:sheetData>
</x:worksheet>''',
      );
      addXml(
        'xl/worksheets/sheet2.xml',
        '''<x:worksheet xmlns:x="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <x:sheetData>
    <x:row r="1">
      <x:c r="A1" t="s"><x:v>0</x:v></x:c>
      <x:c r="B1" t="inlineStr"><x:is><x:t>اسم الطالب</x:t></x:is></x:c>
    </x:row>
    <x:row r="2">
      <x:c r="A2"><x:v>2.02500101E+8</x:v></x:c>
      <x:c r="B2" t="s"><x:v>1</x:v></x:c>
    </x:row>
    <x:row r="3">
      <x:c r="A3"><x:v>202500102.0</x:v></x:c>
      <x:c r="B3" t="inlineStr"><x:is><x:t>مريم عادل</x:t></x:is></x:c>
    </x:row>
  </x:sheetData>
</x:worksheet>''',
      );

      final zipBytes = ar.ZipEncoder().encode(archive)!;
      final parsed = ReportService.parseSpreadsheetBytes(zipBytes, 'portal_export.xlsx');
      expect(parsed.rows.length, 3);
      expect(parsed.rows[0], ['الرقم الجامعي', 'اسم الطالب']);
      expect(parsed.rows[1][0], '202500101');
      expect(parsed.rows[1][1], 'يوسف عماد & علي');
      expect(parsed.rows[2][0], '202500102');
      expect(parsed.rows[2][1], 'مريم عادل');
    });

    test('recovers .xlsx when Central Directory triggers Invalid Zip Signature or missing EOCD', () {
      final xl = Excel.createExcel();
      final sh = xl[xl.getDefaultSheet()!];
      sh.appendRow([TextCellValue('الاسم'), TextCellValue('الرقم الجامعي')]);
      sh.appendRow([TextCellValue('يوسف طارق'), IntCellValue(202610044)]);
      final validBytes = Uint8List.fromList(xl.encode()!);

      // Case A: Exact trigger for ArchiveException('Invalid Zip Signature') — valid EOCD + shifted localHeaderOffset in Central Directory!
      final badLocalOffset = Uint8List.fromList(validBytes);
      for (var i = 0; i <= badLocalOffset.length - 46; i++) {
        if (badLocalOffset[i] == 0x50 &&
            badLocalOffset[i + 1] == 0x4B &&
            badLocalOffset[i + 2] == 0x01 &&
            badLocalOffset[i + 3] == 0x02) {
          badLocalOffset[i + 42] = 0x07; // corrupt low byte of localHeaderOffset
        }
      }
      expect(
        () => ar.ZipDecoder().decodeBytes(badLocalOffset),
        throwsA(predicate((e) => '$e'.contains('Invalid Zip Signature'))),
      );
      final recA = ReportService.parseSpreadsheetBytes(badLocalOffset, 'bad_offset.xlsx');
      expect(recA.rows.length, 2);
      expect(recA.rows[1][0], 'يوسف طارق');
      expect(recA.rows[1][1], '202610044');

      // Case B: Missing EOCD altogether
      final noEocd = Uint8List.fromList(validBytes);
      for (var i = 0; i <= noEocd.length - 4; i++) {
        if (noEocd[i] == 0x50 && noEocd[i + 1] == 0x4B && noEocd[i + 2] == 0x05 && noEocd[i + 3] == 0x06) {
          noEocd[i + 2] = 0xFF;
        }
      }
      expect(() => ar.ZipDecoder().decodeBytes(noEocd), throwsA(isA<FormatException>()));
      final recB = ReportService.parseSpreadsheetBytes(noEocd, 'corrupt_eocd.xlsx');
      expect(recB.rows.length, 2);
      expect(recB.rows[1][1], '202610044');
    });

    test('recovers streaming .xlsx using Data Descriptor (flags=0x08, compSize=0) & prepended prefix bytes', () {
      final xml = '''<worksheet><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>202610091</t></is></c><c r="B1" t="inlineStr"><is><t>منى سامي</t></is></c></row></sheetData></worksheet>''';
      final rawXml = utf8.encode(xml);
      final deflated = ar.Deflate(rawXml).getBytes();
      const name = 'xl/worksheets/sheet1.xml';
      final nameBytes = utf8.encode(name);

      final out = BytesBuilder();
      out.add([0xEF, 0xBB, 0xBF, 0x00, 0x00]); // prepended wrapper garbage
      // Local file header with bit 3 Data Descriptor flag (0x08) and compSize=0, method=8
      out.add([0x50, 0x4B, 0x03, 0x04]); // PK\x03\x04
      out.add([0x14, 0x00]); // version 20
      out.add([0x08, 0x00]); // flags = 0x08 (Data Descriptor!)
      out.add([0x08, 0x00]); // method = 8 (DEFLATE)
      out.add([0, 0, 0, 0]); // time/date
      out.add([0, 0, 0, 0]); // crc32=0
      out.add([0, 0, 0, 0]); // compSize=0
      out.add([0, 0, 0, 0]); // uncompSize=0
      out.add([nameBytes.length & 0xFF, (nameBytes.length >> 8) & 0xFF]);
      out.add([0, 0]); // extraLen=0
      out.add(nameBytes);
      out.add(deflated);
      out.add([0x50, 0x4B, 0x07, 0x08, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]); // Data Descriptor without Central Directory!

      final parsed = ReportService.parseSpreadsheetBytes(out.toBytes(), 'streamed.xlsx');
      expect(parsed.rows.length, 1);
      expect(parsed.rows[0], ['202610091', 'منى سامي']);
    });

    test('parses OpenDocument .ods spreadsheet (Google Sheets / LibreOffice export)', () {
      final archive = ar.Archive();
      final mime = utf8.encode('application/vnd.oasis.opendocument.spreadsheet');
      archive.addFile(ar.ArchiveFile('mimetype', mime.length, mime));
      final xml = utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<office:document-content><office:body><office:spreadsheet><table:table>
  <table:table-row><table:table-cell><text:p>الرقم الجامعي</text:p></table:table-cell><table:table-cell><text:p>الاسم</text:p></table:table-cell></table:table-row>
  <table:table-row><table:table-cell><text:p>202610066</text:p></table:table-cell><table:table-cell><text:p>هبة صلاح</text:p></table:table-cell></table:table-row>
</table:table></office:spreadsheet></office:body></office:document-content>''');
      archive.addFile(ar.ArchiveFile('content.xml', xml.length, xml));
      final odsBytes = ar.ZipEncoder().encode(archive)!;

      final parsed = ReportService.parseSpreadsheetBytes(odsBytes, 'sheet.ods');
      expect(parsed.rows.length, 2);
      expect(parsed.rows[1], ['202610066', 'هبة صلاح']);
    });

    test('rejects ZIP archives that are not Excel spreadsheets', () {
      final archive = ar.Archive();
      final data = utf8.encode('<w:document/>');
      archive.addFile(ar.ArchiveFile('word/document.xml', data.length, data));
      final zipBytes = ar.ZipEncoder().encode(archive)!;
      expect(
        () => ReportService.parseSpreadsheetBytes(zipBytes, 'notes.docx'),
        throwsA(isA<FormatException>()),
      );
    });

    test('parses HTML-table fake .xls exported by university portals', () {
      const html = '''<!doctype html><html><body><table>
        <tr><th>الرقم الجامعي</th><th>الاسم</th></tr>
        <tr><td>202610055</td><td>يوسف&nbsp;طارق</td></tr>
      </table></body></html>''';
      final parsed = ReportService.parseSpreadsheetBytes(utf8.encode(html), 'ibn_elhaitham.xls');
      expect(parsed.rows.length, 2);
      expect(parsed.rows[1], ['202610055', 'يوسف طارق']);
    });

    test('parses Excel 2003 SpreadsheetML XML with sparse ss:Index', () {
      const xml = '''<?xml version="1.0"?>
<Workbook xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">
  <Worksheet ss:Name="Students"><Table>
    <Row><Cell><Data>ID</Data></Cell><Cell ss:Index="3"><Data>Name</Data></Cell></Row>
    <Row><Cell><Data>202610077</Data></Cell><Cell ss:Index="3"><Data>سارة محمد</Data></Cell></Row>
  </Table></Worksheet>
</Workbook>''';
      final parsed = ReportService.parseSpreadsheetBytes(utf8.encode(xml), 'roster.xls');
      expect(parsed.rows.length, 2);
      expect(parsed.rows[1][0], '202610077');
      expect(parsed.rows[1][2], 'سارة محمد');
    });

    test('parses UTF-16LE Excel Unicode Text TSV', () {
      const tsv = 'الرقم\tالاسم\n202610088\tكريم حسن\n';
      final buf = BytesBuilder()..add([0xFF, 0xFE]);
      for (final cu in tsv.codeUnits) {
        buf.add([cu & 0xFF, (cu >> 8) & 0xFF]);
      }
      final parsed = ReportService.parseSpreadsheetBytes(buf.toBytes(), 'unicode.txt');
      expect(parsed.rows.length, 2);
      expect(parsed.rows[1], ['202610088', 'كريم حسن']);
    });

    test('auto-detects Arabic ID & Name columns inside 5-column sheet', () {
      final rows = [
        ['#', 'القسم', 'المستوى', 'الرقم الجامعي', 'اسم الطالب'],
        ['1', 'CS', '3', '202500101', 'يوسف عماد السيد'],
        ['2', 'CS', '3', '202500102', 'مريم طارق إبراهيم'],
      ];
      final det = ReportService.detectStudentColumns(rows);
      expect(det.idCol, 3);
      expect(det.nameCol, 4);
    });

    test('auto-detects Arabic ID & Score columns for private grade drops', () {
      final rows = [
        ['الاسم', 'الرقم الجامعي', 'درجة الميدتيرم'],
        ['يوسف عماد', '202500101', '18.5'],
        ['مريم طارق', '202500102', '19'],
      ];
      final det = ReportService.detectGradeColumns(rows);
      expect(det.idCol, 1);
      expect(det.scoreCol, 2);
    });

    test('strips script, style, and comments when parsing HTML-table fake .xls', () {
      const html = '''<html><head><style>td{color:red}</style><script>var x = "<table><tr><td>bad</td></tr></table>";</script></head>
        <body><!-- <tr><td>comment</td></tr> --><table><tr><td>202610099</td><td>نور الدين</td></tr></table></body></html>''';
      final parsed = ReportService.parseSpreadsheetBytes(utf8.encode(html), 'portal.xls');
      expect(parsed.rows.length, 1);
      expect(parsed.rows[0], ['202610099', 'نور الدين']);
    });

    test('SigV2 guards invalid lengths instead of silently corrupting BCD', () {
      expect(() => SignalV2.encodeSigV2Student('12345678901234567', '2345'), throwsA(isA<FormatException>()));
      expect(() => SignalV2.encodeSigV2Doctor('12345', 1, 0, 'abcdef01'), throwsA(isA<FormatException>()));
    });
  });

  group('Helpers & Backup formatting', () {
    test('normalizes Arabic-Indic digits', () {
      expect(normalizeDigits('٠١٢٣٤٥٦٧٨٩'), '0123456789');
    });

    test('formats byte sizes cleanly', () {
      expect(BackupService.formatBytes(512), '512 B');
      expect(BackupService.formatBytes(2048), '2.0 KB');
      expect(BackupService.formatBytes(2 * 1024 * 1024), '2.00 MB');
    });
  });

  group('Arabic PDF Engine & Anti-Proxy Messages', () {
    test('shapes Arabic connected presentation forms and Lam-Alef ligatures with RTL order', () {
      final shaped = ArabicPdfHelper.format('الطلاب');
      expect(shaped, isNot('الطلاب'));
      // Contains Lam-Alef ligature (0xFEFB or 0xFEFC)
      expect(shaped.runes.any((r) => r == 0xFEFB || r == 0xFEFC), isTrue);

      final mixed = ArabicPdfHelper.format('مادة CS301 حاضر');
      expect(mixed.contains('CS301'), isTrue); // Latin/numbers stay readable LTR
    });

    test('generates real PDF bytes with bundled Amiri Arabic TTF font', () async {
      final regFile = File('assets/fonts/Amiri-Regular.ttf');
      final boldFile = File('assets/fonts/Amiri-Bold.ttf');
      expect(regFile.existsSync(), isTrue);
      expect(boldFile.existsSync(), isTrue);

      final theme = pw.ThemeData.withFont(
        base: pw.Font.ttf(ByteData.sublistView(await regFile.readAsBytes())),
        bold: pw.Font.ttf(ByteData.sublistView(await boldFile.readAsBytes())),
      );
      final doc = pw.Document(theme: theme);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Center(
            child: pw.Text(ArabicPdfHelper.format('يوسف عماد - حاضر CS101')),
          ),
        ),
      );
      final bytes = await doc.save();
      expect(bytes.length, greaterThan(1000));
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    });

    test('buildCustomExcelBytes produces non-empty readable xlsx on default Sheet1', () {
      final xlBytes = ReportService.buildCustomExcelBytes(
        headers: const ['المادة', 'الرقم الجامعي', 'الاسم', 'نسبة الحضور'],
        rows: const [
          ['CS301', '202500101', 'يوسف عماد', '90%'],
          ['CS301', '202500102', 'مريم طارق', '60%'],
        ],
      );
      expect(xlBytes.length, greaterThan(500));

      final parsed = ReportService.parseSpreadsheetBytes(xlBytes, 'custom.xlsx');
      expect(parsed.rows.length, 3);
      expect(parsed.rows[0], ['المادة', 'الرقم الجامعي', 'الاسم', 'نسبة الحضور']);
      expect(parsed.rows[1], ['CS301', '202500101', 'يوسف عماد', '90%']);
      expect(parsed.rows[2], ['CS301', '202500102', 'مريم طارق', '60%']);
    });

    test('buildCustomPdfBytes renders multi-column Arabic report + emojis safely including empty rows', () async {
      final regFile = File('assets/fonts/Amiri-Regular.ttf');
      final boldFile = File('assets/fonts/Amiri-Bold.ttf');
      final theme = pw.ThemeData.withFont(
        base: pw.Font.ttf(ByteData.sublistView(await regFile.readAsBytes())),
        bold: pw.Font.ttf(ByteData.sublistView(await boldFile.readAsBytes())),
      );

      final pdfBytes = await ReportService.buildCustomPdfBytes(
        title: 'تقرير الحضور والميعاد البديل — 📊',
        subtitle: 'أقل من 75% • الدرجات الخاصة',
        headers: const ['المادة', 'الرقم الجامعي', 'الاسم', 'الحضور', 'النسبة', 'التقدير', 'البونص'],
        rows: const [
          ['CS301', '202500101', 'يوسف عماد', '5/8', '63%', '12/20 (60%)', '+1'],
          ['CS301', '202500102', 'مريم طارق', '4/8', '50%', 'حضر بديل (سكشن 2)', '0'],
        ],
        overrideTheme: theme,
      );
      expect(pdfBytes.length, greaterThan(1500));
      expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');

      final emptyPdf = await ReportService.buildCustomPdfBytes(
        title: 'تقرير فارغ',
        subtitle: 'لا يوجد طلاب مطابقون',
        headers: const ['الرقم الجامعي', 'الاسم'],
        rows: const [],
        overrideTheme: theme,
      );
      expect(ascii.decode(emptyPdf.sublist(0, 5)), '%PDF-');
    });

    test('translates all server anti-proxy & window rejection codes clearly', () {
      expect(SupabaseService.friendlyProofRejectReason('device_used_by_another_student'), contains('زميلك'));
      expect(SupabaseService.friendlyProofRejectReason('student_bound_to_other_device'), contains('7'));
      expect(SupabaseService.friendlyProofRejectReason('outside_broadcast_window'), isNotEmpty);
      expect(SupabaseService.friendlyProofRejectReason('removed_by_doctor'), isNotEmpty);
    });

    testWidgets('ProfMascotAvatar paints cleanly in normal, swaying, and blinking states', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ProfMascotAvatar(size: 58, blinkT: 0.0),
                ProfMascotAvatar(size: 46, blinkT: 0.5),
                ProfMascotAvatar(size: 34, blinkT: 0.96),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(ProfMascotAvatar), findsNWidgets(3));
    });

    test('RuntimeGuard seals/unseals strings and shields endpoints & protocol IDs accurately', () {
      const sample = 'سجّل - https://example.com?token=123';
      final sealed = RuntimeGuard.seal(sample, 0x57);
      expect(sealed, isNotEmpty);
      expect(RuntimeGuard.unseal(sealed, 0x57), sample);

      expect(SajjilSupabaseConfig.url, startsWith('https://'));
      expect(SajjilSupabaseConfig.url, contains('supabase.co'));
      expect(SajjilSupabaseConfig.publishableKey, startsWith('sb_publishable_'));
      expect(SajjilSupabaseConfig.googleWebClientId, endsWith('.apps.googleusercontent.com'));

      expect(SignalV2.manufacturerId, 0x534A);
      expect(SignalV2.magicByte0, 0x53);
      expect(SignalV2.magicByte1, 0x4A);
    });

    test('LectureSession preserves custom title and excuses exclude sudden birth', () {
      final session = LectureSession.fromMap({
        'id': 's1',
        'subject_id': 'sub1',
        'code': '54321',
        'title': 'مراجعة الميدتيرم',
        'secret': 'sec',
        'started_at': 1700000000000,
      });
      expect(session.title, 'مراجعة الميدتيرم');
      expect(LectureSession.fromMap({'id': 's2', 'subject_id': 'sub1', 'code': '54322', 'secret': 'sec', 'started_at': 1}).title, '');

      expect(tr('ex_sudden_birth'), 'ex_sudden_birth');
      expect(tr('ex_family_emergency'), isNot('ex_family_emergency'));
      expect(tr('exd_medical'), isNot('exd_medical'));
    });
  });
}
