import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxc4finance/backup_archive.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/file_transfer.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/photo_attachment.dart';
import 'package:zxc4finance/photo_store.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/legacy_photo_draft.dart';

LifeNote photoNote(String id, {String body = ''}) => LifeNote(
    id: id,
    body: body,
    occurredAt: DateTime.utc(2026, 10, 11, 10),
    createdAt: DateTime.utc(2026, 10, 13),
    occurredOffsetMinutes: 480,
    createdOffsetMinutes: 480);

Uint8List photoBytes([int red = 20]) => img.encodePng(
    img.Image(width: 24, height: 16)..clear(img.ColorRgb8(red, 80, 140)));

void main() {
  late Directory directory;
  late LedgerStore store;
  late PhotoStore media;
  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('recorder_photos_');
    store = LedgerStore(
        databasePath: '${directory.path}/recorder.sqlite',
        factory: databaseFactoryFfi);
    await store.load();
    media = await store.photoStore();
  });
  tearDown(() async {
    await store.close();
    await directory.delete(recursive: true);
  });
  Future<PhotoAttachment> add(String id, [int red = 20, int order = 0]) => media
      .importStream(Stream.value(photoBytes(red)), noteId: id, order: order);
  Future<File> corruptZip(File source, void Function(Archive) change) async {
    final archive = ZipDecoder().decodeBytes(await source.readAsBytes());
    change(archive);
    for (final entry in archive) {
      entry.compression = CompressionType.none;
    }
    final result = File('${directory.path}/${newId()}.zip');
    await result.writeAsBytes(ZipEncoder().encode(archive, level: 0));
    return result;
  }

  test(
      'photo-only legacy state is recoverable as a complete ZIP and never enters active finance storage',
      () async {
    final photo = await add('one');
    final data = LedgerData(notes: [photoNote('one')], photos: [photo]);
    expect(() => encodeBackup(data), throwsFormatException);
    expect(
        () => readFinanceRestore(encodeSnapshot(data)), throwsFormatException);
    final archive = await BackupArchive(media).export(data);
    final raw = await readVerifiedLegacyArchive(archive);
    expect(jsonDecode(raw)['version'], 3);
    expect(decodeSnapshot(raw).photos.single.toJson(), photo.toJson());
    final restored = readFinanceRestore(raw, verifiedPackage: true);
    expect(restored.data.photos, isEmpty);
    expect(restored.data.notes, isEmpty);
    await expectLater(store.save(data), throwsA(isA<LedgerStorageException>()));
    await store.replaceFromBackup(restored.data, restored.observations);
    expect((await store.load()).photos, isEmpty);
    expect(await media.original(photo).readAsBytes(), photoBytes());
    expect(await archive.exists(), isTrue);
  });

  test(
      'attachment validation rejects dangling references, duplicate orders, paths, offsets and empty notes',
      () async {
    final photo = await add('one');
    final data = LedgerData(notes: [photoNote('one')], photos: [photo]);
    expect(() => decodeSnapshot(encodeSnapshot(data.copyWith(notes: []))),
        throwsFormatException);
    expect(() => decodeSnapshot(encodeSnapshot(data.copyWith(photos: []))),
        throwsFormatException);
    for (final patch in <Map<String, dynamic>>[
      {'relativePath': '../outside.jpg'},
      {'sha256': 'broken'},
      {'width': maxPhotoPixels, 'height': 2},
      {'capturedOffsetMinutes': 480},
      {'capturedLocal': '2026-02-30T12:00:00'},
      {'order': 9},
    ]) {
      expect(() => PhotoAttachment.fromJson({...photo.toJson(), ...patch}),
          throwsFormatException);
    }
    final second =
        PhotoAttachment.fromJson({...photo.toJson(), 'id': 'second'});
    expect(
        () => decodeSnapshot(
            encodeSnapshot(data.copyWith(photos: [photo, second]))),
        throwsFormatException);
    final old = jsonDecode(encodeSnapshot(data)) as Map<String, dynamic>;
    old['version'] = 2;
    expect(() => decodeSnapshot(jsonEncode(old)), throwsFormatException);
  });

  test(
      'import preserves source, handles EXIF orientation, preserves unknown timezone and strips display EXIF',
      () async {
    final image = img.Image(width: 24, height: 16)
      ..clear(img.ColorRgb8(20, 80, 140));
    image.exif.imageIfd.orientation = 6;
    image.exif.exifIfd['DateTimeOriginal'] = '2026:10:11 18:30:45';
    final source = File('${directory.path}/source.jpg');
    final bytes = img.encodeJpg(image);
    await source.writeAsBytes(bytes);
    final photo =
        await media.importStream(source.openRead(), noteId: 'one', order: 0);
    expect(photo.width, 16);
    expect(photo.height, 24);
    expect(photo.capturedLocal, '2026-10-11T18:30:45');
    expect(photo.capturedOffsetMinutes, isNull);
    expect(await source.readAsBytes(), bytes);
    expect(await media.original(photo).readAsBytes(), bytes);
    final thumb = img.decodeJpg(await media.thumbnail(photo).readAsBytes())!;
    expect(thumb.width, 16);
    expect(thumb.height, 24);
    expect(thumb.exif.exifIfd['DateTimeOriginal'], isNull);
    image.exif.exifIfd['OffsetTimeOriginal'] = '+08:00';
    final zoned = await media.importStream(Stream.value(img.encodeJpg(image)),
        noteId: 'one', order: 1);
    expect(zoned.capturedOffsetMinutes, 480);
  });

  test(
      'ordinary finance writes leave all original photos and unfinished drafts untouched',
      () async {
    final a = await add('a'), b = await add('b');
    final draft = await add('draft', 220);
    final external = File('${directory.path}/external.png');
    await external.writeAsBytes(photoBytes());
    media.release([a, b, draft]);
    await store.save(const LedgerData(
        accounts: [Account(id: 'cash', name: '现金', openingBalanceCents: 10)]));
    await store.save(const LedgerData());
    expect(await media.original(a).readAsBytes(), photoBytes());
    expect(await media.original(b).readAsBytes(), photoBytes());
    expect(await media.original(draft).readAsBytes(), photoBytes(220));
    expect(await external.readAsBytes(), photoBytes());
  });

  test(
      'opening an old ZIP previews finance without installing the old media, preserves the selected original',
      () async {
    final photo = await add('one');
    final data = LedgerData(accounts: [
      const Account(id: 'cash', name: '现金', openingBalanceCents: 12345)
    ], notes: [
      photoNote('one')
    ], photos: [
      photo
    ]);
    final file = await BackupArchive(media).export(data);
    final sourceBytes = await file.readAsBytes();
    final targetDir = await Directory('${directory.path}/other').create();
    final other = LedgerStore(
        databasePath: '${targetDir.path}/recorder.sqlite',
        factory: databaseFactoryFfi);
    try {
      await other.load();
      final legacy = readFinanceRestore(await readVerifiedLegacyArchive(file),
          verifiedPackage: true);
      expect((await other.load()).accounts, isEmpty);
      expect(await Directory('${targetDir.path}/recorder-media').exists(),
          isFalse);
      await other.replaceFromBackup(legacy.data, legacy.observations);
      final restored = await other.load();
      expect(totalAssets(restored), 12345);
      expect(restored.photos, isEmpty);
      expect((await other.exportBackup()).contains(photo.sha256), isFalse);
      expect(await file.readAsBytes(), sourceBytes);
      expect(await Directory('${targetDir.path}/recorder-media').exists(),
          isFalse);
    } finally {
      await other.close();
    }
  });

  test(
      'bad archives reject corruption, missing photos, extra files, path traversal, symlinks and wrong versions',
      () async {
    final photo = await add('one');
    final data = LedgerData(notes: [photoNote('one')], photos: [photo]);
    final active = await store.exportBackup();
    media.release([photo]);
    final backup = await BackupArchive(media).export(data);
    for (final mutate in <void Function(Archive)>[
      (a) {
        a.removeAt(a.files.indexOf(a.find(photo.relativePath)!));
      },
      (a) {
        a.add(ArchiveFile('../outside', 1, [1]));
      },
      (a) {
        a.add(ArchiveFile('extra.txt', 1, [1]));
      },
      (a) {
        a.find(photo.relativePath)!
          ..symbolicLink = '/etc/passwd'
          ..mode = 0xa1ff;
      },
      (a) {
        final spec =
            jsonDecode(utf8.decode(a.find('manifest.json')!.content)) as Map;
        spec['version'] = 99;
        final bytes = utf8.encode(jsonEncode(spec));
        a.removeAt(a.files.indexOf(a.find('manifest.json')!));
        a.add(ArchiveFile('manifest.json', bytes.length, bytes));
      },
      (a) {
        a.removeAt(a.files.indexOf(a.find(photo.relativePath)!));
        a.add(ArchiveFile(photo.relativePath, 3, [1, 2, 3]));
      },
    ]) {
      final bad = await corruptZip(backup, mutate);
      await expectLater(
          readVerifiedLegacyArchive(bad), throwsA(isA<Exception>()));
      expect(await store.exportBackup(), active);
      expect(await media.original(photo).readAsBytes(), photoBytes());
    }
    final bytes = await backup.readAsBytes();
    bytes[40] ^= 255;
    final bad = File('${directory.path}/broken.zip');
    await bad.writeAsBytes(bytes);
    await expectLater(
        readVerifiedLegacyArchive(bad), throwsA(isA<Exception>()));
    await bad.writeAsBytes(bytes.sublist(0, bytes.length - 5));
    await expectLater(
        readVerifiedLegacyArchive(bad), throwsA(isA<Exception>()));
  });

  test(
      'failed restore keeps active finances and source originals, retry does not introduce photos',
      () async {
    final old = await add('old'), fresh = await add('fresh', 220);
    const current = LedgerData(
        accounts: [Account(id: 'old', name: '旧现金', openingBalanceCents: 500)]);
    final replacement = LedgerData(accounts: [
      const Account(id: 'new', name: '新现金', openingBalanceCents: 2000)
    ], notes: [
      photoNote('fresh')
    ], photos: [
      fresh
    ]);
    await store.save(current);
    final archive = await BackupArchive(media).export(replacement);
    final bytes = await archive.readAsBytes();
    final imported = readFinanceRestore(
        await readVerifiedLegacyArchive(archive),
        verifiedPackage: true);
    final controller = LedgerController(store);
    await controller.load();
    final db = await databaseFactoryFfi.openDatabase(
        '${directory.path}/recorder.sqlite',
        options: OpenDatabaseOptions(singleInstance: false));
    try {
      await db.execute(
          "CREATE TRIGGER fail_restore BEFORE UPDATE ON finance_state BEGIN SELECT RAISE(ABORT,'disk full'); END");
      await expectLater(
          controller.update((_) => imported.data,
              restoredObservations: imported.observations),
          throwsA(isA<LedgerStorageException>()));
      expect(financeFields(await store.load()), financeFields(current));
      expect(await media.original(old).exists(), isTrue);
      await db.execute('DROP TRIGGER fail_restore');
      await controller.update((_) => imported.data,
          restoredObservations: imported.observations);
      expect(totalAssets(controller.data), 2000);
      expect(controller.data.photos, isEmpty);
      expect(await media.original(old).exists(), isTrue);
      expect(await media.original(fresh).exists(), isTrue);
      expect(await archive.readAsBytes(), bytes);
    } finally {
      controller.dispose();
      await db.close();
    }
  });

  test(
      'corrupt legacy original blocks its backup without touching independently stored finance',
      () async {
    final photo = await add('one');
    final old = LedgerData(notes: [photoNote('one')], photos: [photo]);
    await media.original(photo).writeAsBytes([1, 2, 3], flush: true);
    await expectLater(BackupArchive(media).export(old), throwsFormatException);
    final before = await store.exportBackup();
    await expectLater(store.save(old), throwsA(isA<LedgerStorageException>()));
    expect(await store.exportBackup(), before);
    expect(await media.original(photo).readAsBytes(), [1, 2, 3]);
  });

  test('oversized and invalid photo streams leave no staged work file',
      () async {
    await expectLater(
        media.importStream(Stream.value([1, 2, 3]), noteId: 'one', order: 0),
        throwsFormatException);
    await expectLater(
        media.importStream(
            Stream.fromIterable(
                List.generate(21, (_) => Uint8List(1024 * 1024))),
            noteId: 'one',
            order: 0),
        throwsFormatException);
    final work = Directory('${media.root.path}/work');
    expect(await work.list().toList(), isEmpty);
  });

  test(
      'picker recovery draft preserves body, occurrence, tags and photo references across reopen',
      () async {
    final photo = await add('one');
    final draft = {
      'noteId': 'one',
      'body': '拍照前的输入',
      'instant': '2026-10-11T10:00:00.000Z',
      'offset': 480,
      'tags': ['周末'],
      'photos': [photo.toJson()]
    };
    await PhotoDraftStore(media).save(draft);
    final reopened = PhotoDraftStore(PhotoStore(media.root));
    expect(await reopened.load(), draft);
    media.release([photo]);
    final afterRestart = PhotoStore(media.root);
    await afterRestart.collect(LedgerData());
    expect(await afterRestart.original(photo).exists(), isTrue);
    await reopened.file.writeAsString('{"noteId": false, "photos": []}');
    await expectLater(reopened.load(), throwsFormatException);
    await reopened.clear();
    await afterRestart.collect(LedgerData());
    expect(await afterRestart.original(photo).exists(), isFalse);
    expect(await reopened.load(), isNull);
  });
}
