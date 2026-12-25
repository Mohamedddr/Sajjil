import 'dart:convert';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sajjil/core/i18n.dart';
import 'package:sajjil/core/security.dart';
import 'package:sajjil/core/signal_v2.dart';
import 'package:sajjil/services/backup_service.dart';
import 'package:sajjil/services/report_service.dart';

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
      final txt = SignalV2.buildAtText(studentId: '202610012', code4: '3456');
      final parsed = SignalV2.parseAtText(txt);
      expect(parsed, isNotNull);
      expect(parsed!.isStudent, isTrue);
      expect(parsed.studentId, '202610012');
      expect(parsed.code, '3456');
    });

    test('iOS SigV2 UUID CRC8 encodes & decodes doctor and student packets', () {
      final stuUuid = SignalV2.bytesToUuid(SignalV2.encodeSigV2Student('202610012', '2468'));
      final stu = SignalV2.decodeSigV2FromUuids([stuUuid]);
      expect(stu, isNotNull);
      expect(stu!.isStudent, isTrue);
      expect(stu.studentId, '202610012');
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
      sh.appendRow([TextCellValue('أحمد خالد'), DoubleCellValue(202610012.0)]);
      sh.appendRow([TextCellValue('مريم عادل'), IntCellValue(202610014)]);
      final bytes = xl.encode()!;

      final parsed = ReportService.parseSpreadsheetBytes(bytes, 'students.xlsx');
      expect(parsed.rows.length, 3);
      expect(parsed.rows[1][1], '202610012'); // NOT 2026100120!
      expect(parsed.rows[2][1], '202610014');

      final det = ReportService.detectStudentColumns(parsed.rows);
      expect(det.idCol, 1);
      expect(det.nameCol, 0);
    });

    test('parses UTF-8 BOM semicolon CSV accurately', () {
      final csv = '\uFEFF202610012;محمد إيهاب\n202610013;عمر طارق\n';
      final parsed = ReportService.parseSpreadsheetBytes(utf8.encode(csv), 'list.csv');
      expect(parsed.rows.length, 2);
      expect(parsed.rows[0][0], '202610012');
      expect(parsed.rows[0][1], 'محمد إيهاب');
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

    test('auto-detects Arabic ID & Name columns inside 5-column sheet', () {
      final rows = [
        ['#', 'القسم', 'المستوى', 'الرقم الجامعي', 'اسم الطالب'],
        ['1', 'CS', '3', '202610012', 'أحمد خالد السيد'],
        ['2', 'CS', '3', '202610013', 'مريم عادل إبراهيم'],
      ];
      final det = ReportService.detectStudentColumns(rows);
      expect(det.idCol, 3);
      expect(det.nameCol, 4);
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
}
