import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/photo_attachment.dart';
import 'package:zxc4finance/record_export.dart';
import 'package:zxc4finance/record_export_pdf.dart';

String decodedStreams(Uint8List bytes) {
  final raw = latin1.decode(bytes);
  final decoded = StringBuffer();
  for (final match in RegExp(r'(?<!end)stream\r?\n').allMatches(raw)) {
    final start = raw.lastIndexOf('<<', match.start);
    final dictionary = raw.substring(start, match.start);
    if (!dictionary.contains('/FlateDecode')) continue;
    final length = RegExp(r'/Length\s*(\d+)').firstMatch(dictionary);
    if (length == null) continue;
    final end = match.end + int.parse(length.group(1)!);
    decoded.writeln(latin1.decode(zlib.decode(bytes.sublist(match.end, end))));
  }
  return decoded.toString();
}

RecordExportDocument document(
  List<RecordExportBlock> blocks, {
  List<PhotoAttachment> photos = const [],
}) =>
    RecordExportDocument(
      options: RecordExportOptions(
        start: DateTime(2026, 11, 6),
        end: DateTime(2026, 11, 7),
      ),
      blocks: blocks,
      photos: photos,
      dayCount: 2,
      entryCount: 2,
      noteCount: 2,
      stateCount: 2,
      eventCount: 0,
      incomeCents: 0,
      expenseCents: 8000,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled fonts produce a real PDF with Chinese, emoji and rare glyphs',
      () async {
    final source = LedgerData(
      accounts: const [Account(id: 'a', name: '银行卡', openingBalanceCents: 0)],
      entries: [
        LedgerEntry(
          id: 'e1',
          kind: EntryKind.expense,
          amountCents: 3200,
          accountId: 'a',
          category: '餐饮',
          note: '午餐',
          date: DateTime(2026, 11, 6),
        ),
        LedgerEntry(
          id: 'e2',
          kind: EntryKind.expense,
          amountCents: 4800,
          accountId: 'a',
          category: '娱乐',
          note: '电影',
          date: DateTime(2026, 11, 7),
        ),
      ],
      dailyStates: [
        DailyState(date: DateTime(2026, 11, 6), mood: 3, energy: 2),
        DailyState(date: DateTime(2026, 11, 7), mood: 4, energy: 3),
      ],
      notes: [
        LifeNote(
            id: 'n1',
            body: '工作比较累，晚上散步后轻松一些。🙂 ❤️\r\nWindows 换行正常\r旧式换行也正常',
            occurredAt: DateTime.utc(2026, 11, 6, 20),
            createdAt: DateTime.utc(2026, 11, 6, 21)),
        LifeNote(
            id: 'n2',
            body: '和朋友见面，聊了最近的变化。罕见字符：\u{10FFFF}',
            occurredAt: DateTime.utc(2026, 11, 7, 18),
            createdAt: DateTime.utc(2026, 11, 7, 20)),
      ],
    );
    final snapshot = encodeSnapshot(source);
    final doc = buildRecordExport(
        source,
        RecordExportOptions(
          start: DateTime(2026, 11, 6),
          end: DateTime(2026, 11, 7),
          entryNotes: true,
          accountNames: true,
        ),
        generatedAt: DateTime.utc(2026, 11, 11));
    final bytes = await renderRecordExportPdf(doc);
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(latin1.decode(bytes), contains('/ToUnicode'));
    // Non-BMP emoji must be copyable UTF-16BE, not invalid odd-length hex.
    expect(decodedStreams(bytes), contains('D83DDE42'));
    expect(decodedStreams(bytes), isNot(contains('> <1F642>')));
    expect(latin1.decode(bytes).trimRight(), endsWith('%%EOF'));
    expect(encodeSnapshot(source), snapshot);
  });

  test(
      'long CJK, emoji and unbroken ASCII wrap across many pages without cutoff',
      () async {
    final blocks = <RecordExportBlock>[
      const RecordExportBlock('长文分页测试', level: 1),
      const RecordExportBlock('2026-11-06', level: 2),
      RecordExportBlock(List.filled(500, '中文内容需要完整保留，跨页继续。').join()),
      RecordExportBlock(List.filled(300, '🙂🚶❤️').join()),
      RecordExportBlock(List.filled(600, 'LongUnbrokenText123').join()),
      for (var i = 0; i < 1100; i++) RecordExportBlock('第 $i 条：每条账目与感受都应保留。'),
      const RecordExportBlock('最后一条完整结束 FINAL_RECORD_1100'),
    ];
    final bytes = await renderRecordExportPdf(document(blocks));
    final pages =
        RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(bytes)).length;
    expect(pages, greaterThan(20));
  });

  test('oversized text fails before generation instead of truncating',
      () async {
    await expectLater(
      renderRecordExportPdf(document([
        RecordExportBlock('a' * (maxRecordPdfTextUnits + 1)),
      ])),
      throwsA(isA<FormatException>()),
    );
  });

  test('selected photo is required, then embedded in the generated document',
      () async {
    final photo = PhotoAttachment(
      id: 'p1',
      noteId: 'n1',
      order: 0,
      sha256: 'a' * 64,
      byteLength: 20,
      extension: 'jpg',
      width: 64,
      height: 48,
    );
    final doc = document([
      const RecordExportBlock('2026-11-06', level: 2),
      const RecordExportBlock('照片 1', photoId: 'p1'),
    ], photos: [
      photo
    ]);
    await expectLater(
        renderRecordExportPdf(doc), throwsA(isA<FormatException>()));
    final jpeg =
        Uint8List.fromList(image.encodeJpg(image.Image(width: 64, height: 48)));
    final bytes = await renderRecordExportPdf(doc, photoBytes: {'p1': jpeg});
    expect(latin1.decode(bytes), matches(RegExp(r'/Subtype\s*/Image')));
  });
}
