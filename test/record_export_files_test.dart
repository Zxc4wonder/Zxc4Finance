import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/photo_attachment.dart';
import 'package:zxc4finance/photo_store.dart';
import 'package:zxc4finance/record_export.dart';
import 'package:zxc4finance/record_export_files.dart';

class ExportTestMedia extends PhotoStore {
  ExportTestMedia() : super(null);
  int retained = 0, released = 0, verified = 0;
  bool failVerify = false;
  Uint8List imageBytes =
      Uint8List.fromList(img.encodeJpg(img.Image(width: 2, height: 2)));

  @override
  void retain(Iterable<PhotoAttachment> photos) => retained += photos.length;
  @override
  void release(Iterable<PhotoAttachment> photos) => released += photos.length;
  @override
  Future<void> verify(PhotoAttachment photo, {bool force = false}) async {
    expect(force, isTrue);
    verified++;
    if (failVerify) throw const FormatException('missing original');
  }

  @override
  Future<Uint8List> displayBytes(PhotoAttachment photo,
      {bool full = false}) async {
    expect(full, isTrue);
    return imageBytes;
  }
}

RecordExportDocument document({bool photos = false}) {
  final note = LifeNote(
    id: 'note',
    body: '今天散步。\n原文第二行。',
    occurredAt: DateTime.utc(2026, 11, 6, 13),
    createdAt: DateTime.utc(2026, 11, 6, 13),
    occurredOffsetMinutes: 480,
    createdOffsetMinutes: 480,
  );
  final data = LedgerData(
    accounts: const [Account(id: 'bank', name: '银行卡', openingBalanceCents: 0)],
    entries: [
      LedgerEntry(
        id: 'entry',
        kind: EntryKind.expense,
        amountCents: 3200,
        accountId: 'bank',
        category: '餐饮',
        date: DateTime(2026, 11, 6),
      ),
    ],
    notes: [note],
    photos: photos
        ? [
            PhotoAttachment(
              id: 'photo',
              noteId: note.id,
              order: 0,
              sha256: 'a' * 64,
              byteLength: 4,
              extension: 'jpg',
              width: 1,
              height: 1,
            ),
          ]
        : [],
  );
  return buildRecordExport(
    data,
    RecordExportOptions(
      start: DateTime(2026, 11, 6),
      end: DateTime(2026, 11, 7),
      photos: photos,
    ),
    generatedAt: DateTime.utc(2026, 11, 11),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('plain Markdown is UTF-8 and matches shared document renderer',
      () async {
    final doc = document();
    final file =
        await generateRecordExportFile(doc, RecordExportFormat.markdown);
    expect(file.name, 'Meconomics-combined-20261106-20261107.md');
    expect(file.mimeType, 'text/markdown');
    expect(utf8.decode(file.bytes), recordExportMarkdown(doc));
    expect(utf8.decode(file.bytes), contains('今天散步'));
  });

  test('PDF is real and both formats share one selected snapshot', () async {
    final doc = document();
    final pdf = await generateRecordExportFile(doc, RecordExportFormat.pdf);
    expect(pdf.name, 'Meconomics-combined-20261106-20261107.pdf');
    expect(pdf.mimeType, 'application/pdf');
    expect(ascii.decode(pdf.bytes.take(5).toList()), '%PDF-');
    expect(
        ascii.decode(pdf.bytes.sublist(pdf.bytes.length - 6)).trim(), '%%EOF');
    final withPhoto = document(photos: true), media = ExportTestMedia();
    final both = await generateRecordExportFile(
        withPhoto, RecordExportFormat.both,
        media: media);
    final archive = ZipDecoder().decodeBytes(both.bytes);
    expect(archive.files.map((f) => f.name),
        ['record.md', 'record.pdf', 'images/photo-1.jpg']);
    expect(
        utf8.decode(archive.findFile('record.md')!.content as List<int>),
        recordExportMarkdown(withPhoto,
            photoPaths: {'photo': 'images/photo-1.jpg'}));
    expect(
        ascii.decode((archive.findFile('record.pdf')!.content as List<int>)
            .take(5)
            .toList()),
        '%PDF-');
    expect(media.released, 1);
  });

  test('Markdown photographs travel in a ZIP with resolvable relative paths',
      () async {
    final doc = document(photos: true), media = ExportTestMedia();
    final file = await generateRecordExportFile(
        doc, RecordExportFormat.markdown,
        media: media);
    expect(file.name, 'Meconomics-combined-20261106-20261107.zip');
    expect(file.mimeType, 'application/zip');
    final archive = ZipDecoder().decodeBytes(file.bytes);
    expect(
        archive.files.map((f) => f.name), ['record.md', 'images/photo-1.jpg']);
    final text =
        utf8.decode(archive.findFile('record.md')!.content as List<int>);
    expect(text, contains('images/photo-1.jpg'));
    expect(text, isNot(contains('/photos/')));
    expect(archive.findFile('images/photo-1.jpg')!.content, media.imageBytes);
    expect(media.verified, 1);
    expect(media.retained, 1);
    expect(media.released, 1);
  });

  test(
      'missing originals fail without exporting cached derivatives; leases release',
      () async {
    final media = ExportTestMedia()..failVerify = true;
    await expectLater(
      generateRecordExportFile(
          document(photos: true), RecordExportFormat.markdown,
          media: media),
      throwsFormatException,
    );
    expect(media.retained, 1);
    expect(media.released, 1);
    await expectLater(
      generateRecordExportFile(
          document(photos: true), RecordExportFormat.markdown),
      throwsStateError,
    );
  });

  test('oversized content is refused, never truncated, and leases release',
      () async {
    final media = ExportTestMedia()
      ..imageBytes = Uint8List(maxRecordExportBytes + 1);
    await expectLater(
      generateRecordExportFile(
          document(photos: true), RecordExportFormat.markdown,
          media: media),
      throwsFormatException,
    );
    expect(media.released, 1);
  });

  test('save forwards exact bytes and MIME; cancel and errors are not success',
      () async {
    final file =
        await generateRecordExportFile(document(), RecordExportFormat.markdown);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(recordExportChannel, (call) async {
      expect(call.method, 'saveDocument');
      expect(call.arguments['name'], file.name);
      expect(call.arguments['mimeType'], 'text/markdown');
      expect(call.arguments['bytes'], file.bytes);
      return false;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(recordExportChannel, null));
    expect(await saveRecordExportFile(file), isFalse);
    messenger.setMockMethodCallHandler(recordExportChannel, (_) async => true);
    expect(await saveRecordExportFile(file), isTrue);
    messenger.setMockMethodCallHandler(recordExportChannel, (_) async => null);
    await expectLater(saveRecordExportFile(file), throwsStateError);
    messenger.setMockMethodCallHandler(
        recordExportChannel,
        (_) async =>
            throw PlatformException(code: 'write', message: 'disk full'));
    await expectLater(
        saveRecordExportFile(file), throwsA(isA<PlatformException>()));
  });

  test('sharing uses the document channel with its MIME and surfaces failure',
      () async {
    final file =
        await generateRecordExportFile(document(), RecordExportFormat.markdown);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(recordExportChannel, (call) async {
      expect(call.method, 'shareDocument');
      expect(call.arguments['name'], file.name);
      expect(call.arguments['mimeType'], 'text/markdown');
      expect(call.arguments['bytes'], file.bytes);
      return true;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(recordExportChannel, null));
    await shareRecordExportFile(file);
    messenger.setMockMethodCallHandler(recordExportChannel, (_) async => false);
    await expectLater(shareRecordExportFile(file), throwsStateError);
    messenger.setMockMethodCallHandler(recordExportChannel,
        (_) async => throw PlatformException(code: 'document'));
    await expectLater(
        shareRecordExportFile(file), throwsA(isA<PlatformException>()));
  });

  test('documents exported under the old brand can still be shared', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const name = 'Recorder-combined-20261106-20261107.md';
    messenger.setMockMethodCallHandler(recordExportChannel, (call) async {
      expect(call.arguments['name'], name);
      return true;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(recordExportChannel, null));
    await shareRecordExportFile(RecordExportFile(
        name: name,
        mimeType: 'text/markdown',
        bytes: Uint8List.fromList([65])));
  });

  test('invalid names or MIME mismatches never reach sharing', () async {
    for (final name in [
      '../../record.md',
      'Meconomics-combined-20261106-20261107.md\n'
    ]) {
      await expectLater(
        shareRecordExportFile(RecordExportFile(
            name: name,
            mimeType: 'text/markdown',
            bytes: Uint8List.fromList([65]))),
        throwsFormatException,
      );
    }
    await expectLater(
      shareRecordExportFile(RecordExportFile(
          name: 'Meconomics-combined-20261106-20261107.pdf',
          mimeType: 'text/markdown',
          bytes: Uint8List.fromList([65]))),
      throwsFormatException,
    );
  });
}
