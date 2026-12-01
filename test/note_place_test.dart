import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/backup_archive.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/note_place.dart';
import 'package:zxc4finance/photo_store.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/legacy_photo_draft.dart';
import 'photo_backup_test.dart' show photoBytes;
import 'storage_upgrade_test.dart' show legacyBackup, sampleNote;

const place = NotePlace(name: '滨江公园', address: '江边步道');
void main() {
  test('versions retain old format without places and reject mislabeled places',
      () {
    final old = decodeBackup(legacyBackup());
    expect(old.notes, isEmpty);
    final text = old.copyWith(notes: [sampleNote()]);
    expect(jsonDecode(encodeBackup(text))['version'], 2);
    final located = text.copyWith(notes: [sampleNote().copyWith(place: place)]);
    expect(jsonDecode(encodeBackup(located))['version'], 4);
    expect(decodeBackup(encodeBackup(located)).toJson(), located.toJson());
    for (final version in [1, 2, 3]) {
      final forged =
          jsonDecode(encodeSnapshot(located)) as Map<String, dynamic>;
      forged['version'] = version;
      if (version < 3) (forged['data'] as Map).remove('photos');
      expect(() => decodeSnapshot(jsonEncode(forged)), throwsFormatException);
    }
    expect(located.notes.single.copyWith(clearPlace: true).place, isNull);
    expect(located.notes.single.copyWith(body: 'changed').place, place);
  });
  test('invalid places never become absent or bypass snapshot validation', () {
    final valid = LedgerData(notes: [sampleNote().copyWith(place: place)]);
    for (final value in [
      null,
      'park',
      {},
      {...place.toJson(), 'name': ' '},
      {...place.toJson(), 'name': ' padded '},
      {...place.toJson(), 'name': 'a' * 101},
      {...place.toJson(), 'address': 'a' * 301},
      {...place.toJson(), 'source': 'gps'}
    ]) {
      final root = jsonDecode(encodeSnapshot(valid)) as Map;
      root['data']['notes'][0]['place'] = value;
      expect(() => decodeSnapshot(jsonEncode(root)), throwsFormatException);
    }
    final malformed = jsonDecode(encodeSnapshot(valid)) as Map;
    malformed['data'].remove('photos');
    expect(() => decodeBackup(jsonEncode(malformed)), throwsFormatException);
    expect(
        () => decodeSnapshot(encodeSnapshot(LedgerData(
            notes: [sampleNote().copyWith(body: '', place: place)]))),
        throwsFormatException);
  });
  test(
      'history deduplicates location independent of source and follows live notes',
      () {
    final notes = [
      sampleNote('first').copyWith(place: place),
      sampleNote('second').copyWith(place: place.fromHistory()),
      sampleNote('third').copyWith(place: const NotePlace(name: '咖啡馆'))
    ];
    expect(historicalPlaces(notes).length, 2);
    expect(historicalPlaces(notes.skip(1).toList()).length, 2);
    expect(historicalPlaces([notes.last]).single.name, '咖啡馆');
    expect(historicalPlaces([]), isEmpty);
  });

  late Directory directory;
  late LedgerStore store;
  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('recorder_places_');
    store = LedgerStore(
        databasePath: '${directory.path}/ledger.sqlite',
        factory: databaseFactoryFfi);
  });
  tearDown(() async {
    await store.close();
    await directory.delete(recursive: true);
  });
  test(
      'v4 place stays in the original while finance restore preserves balances',
      () async {
    final original = decodeBackup(legacyBackup());
    final mixed =
        original.copyWith(notes: [sampleNote().copyWith(place: place)]);
    final source = encodeBackup(mixed);
    await store.save(original);
    final controller = LedgerController(store);
    await controller.load();
    await expectLater(controller.update((_) => mixed),
        throwsA(isA<LedgerStorageException>()));
    expect((await store.load()).toJson(), original.toJson());
    final restored = decodeFinanceFile(source);
    await controller.update((_) => restored);
    expect((await store.load()).notes, isEmpty);
    expect(totalAssets(await store.load()), totalAssets(original));
    expect(decodeBackup(source).notes.single.place, place);
    controller.dispose();
  });
  test('ZIP roundtrip carries places with originals; v3 photos still decode',
      () async {
    await store.load();
    final media = await store.photoStore();
    final photo = await media.importStream(Stream.value(photoBytes()),
        noteId: 'n', order: 0);
    final old = LedgerData(notes: [sampleNote('n')], photos: [photo]);
    expect(jsonDecode(encodeSnapshot(old))['version'], 3);
    expect(decodeSnapshot(encodeSnapshot(old)).toJson(), old.toJson());
    final data = old.copyWith(
        notes: [old.notes.single.copyWith(place: place.fromHistory())]);
    expect(() => encodeBackup(data), throwsFormatException);
    expect(() => decodeBackup(encodeSnapshot(data)), throwsFormatException);
    final archive = await BackupArchive(media).export(data);
    final target = PhotoStore(Directory('${directory.path}/target'));
    final prepared = await BackupArchive(target).prepare(archive);
    expect(prepared.data.toJson(), data.toJson());
    expect(await target.original(photo).readAsBytes(), photoBytes());
    await prepared.dispose(const LedgerData());
    media.release([photo]);
  });
  test(
      'picker draft recovers place, accepts old drafts, rejects malformed place',
      () async {
    final media = PhotoStore(Directory('${directory.path}/media'));
    final draft = PhotoDraftStore(media);
    final value = {
      'noteId': 'n',
      'note': null,
      'body': '散步',
      'instant': DateTime.utc(2026, 10, 14).toIso8601String(),
      'offset': 480,
      'tags': <String>[],
      'photos': <dynamic>[],
      'place': place.toJson()
    };
    await draft.save(value);
    expect((await draft.load())!['place'], place.toJson());
    await draft.save({...value}..remove('place'));
    expect((await draft.load())!.containsKey('place'), isFalse);
    await draft.save({...value, 'place': null});
    await expectLater(draft.load(), throwsFormatException);
  });
}
