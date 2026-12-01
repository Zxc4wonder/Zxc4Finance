import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/backup_archive.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/file_transfer.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/note_place.dart';
import 'package:zxc4finance/photo_store.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'photo_backup_test.dart' show photoBytes;
import 'storage_upgrade_test.dart' show legacyBackup, sampleNote;

LifeEvent event([String id = 'event']) => LifeEvent(
    id: id,
    name: '周末去江边',
    description: '和朋友散步',
    startDate: DateTime(2026, 10, 10),
    endDate: DateTime(2026, 10, 12),
    createdAt: DateTime.utc(2026, 10, 14, 16, 30),
    createdOffsetMinutes: 480,
    noteIds: ['n'],
    entryIds: ['expense', 'income', 'transfer', 'adjustment']);
LedgerData data() =>
    decodeBackup(legacyBackup()).copyWith(notes: [sampleNote('n')]);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'v1-v4 remain readable and v5 JSON roundtrip keeps many-to-many links and all finances',
      () {
    final old = data();
    final linked = old.copyWith(events: [event(), event('other')]);
    final snapshot = encodeBackup(linked);
    expect(jsonDecode(snapshot)['version'], 5);
    final loaded = decodeBackup(snapshot);
    expect(loaded.toJson(), linked.toJson());
    expect(totalAssets(loaded), totalAssets(old));
    expect(reportForMonth(loaded, DateTime(2024, 2)).expenseCents, 5000);
    expect(eventExpense(loaded, loaded.events.first), 5000);
    expect(eventExpense(loaded, loaded.events.last), 5000);
    for (final account in old.accounts) {
      expect(
          accountBalance(loaded, account.id), accountBalance(old, account.id));
    }
    expect(decodeBackup(legacyBackup()).events, isEmpty);
    expect(jsonDecode(encodeSnapshot(old))['version'], 2);
    final located = old.copyWith(
        notes: [sampleNote('n').copyWith(place: const NotePlace(name: '公园'))]);
    expect(jsonDecode(encodeSnapshot(located))['version'], 4);
    expect(decodeSnapshot(encodeSnapshot(located)).events, isEmpty);
  });
  test(
      'typed ID lists do not collide and amounts follow edits without copying entries',
      () {
    final old = data().copyWith(notes: [
      sampleNote('expense'),
      sampleNote('a|b'),
      sampleNote('a'),
      sampleNote('b')
    ]);
    final e = event().copyWith(noteIds: ['expense', 'a|b', 'a', 'b']);
    final linked = old.copyWith(events: [e]);
    expect(decodeBackup(encodeBackup(linked)).events.single.noteIds, e.noteIds);
    final edited = linked.copyWith(
        entries: linked.entries
            .map((v) => v.id == 'expense' ? v.copyWith(amountCents: 6789) : v)
            .toList());
    expect(eventExpense(edited, e), 6789);
    expect(linked.entries.length, old.entries.length);
    expect(linked.copyWith(events: []).toJson(), old.toJson());
  });
  test(
      'malformed events, duplicate and dangling references reject complete snapshot',
      () {
    final good = data().copyWith(events: [event()]);
    final mutations = <void Function(Map)>[
      (v) => v['name'] = ' ',
      (v) => v['name'] = ' padded ',
      (v) => v['name'] = 'a' * 101,
      (v) => v['description'] = 'x' * 2001,
      (v) => v['startDate'] = '2026-02-30',
      (v) => v['endDate'] = '2026-01-01',
      (v) => v.remove('startDate'),
      (v) => v['startDate'] = null,
      (v) => v['createdOffsetMinutes'] = 841,
      (v) => v['createdAt'] = 'yesterday',
      (v) => v['noteIds'] = ['missing'],
      (v) => v['entryIds'] = ['missing'],
      (v) => v['noteIds'] = ['n', 'n'],
      (v) => v['entryIds'] = ['expense', 'expense'],
      (v) => v['noteIds'] = [1],
      (v) => v['noteIds'] = [''],
      (v) => v.remove('entryIds'),
      (v) => v['noteIds'] = 'n',
    ];
    for (final mutate in mutations) {
      final root = jsonDecode(encodeSnapshot(good)) as Map;
      mutate(root['data']['events'][0]);
      expect(() => decodeSnapshot(jsonEncode(root)), throwsFormatException);
    }
    expect(
        () => decodeSnapshot(
            encodeSnapshot(good.copyWith(events: [event(), event()]))),
        throwsFormatException);
    expect(
        () => decodeSnapshot(encodeSnapshot(good.copyWith(
            events: List.generate(maxEvents + 1, (i) => event('$i'))))),
        throwsFormatException);
  });
  test(
      'mislabeled old versions and incomplete v5 never silently discard events',
      () {
    for (final version in [1, 2, 3, 4]) {
      final root =
          jsonDecode(encodeSnapshot(data().copyWith(events: [event()]))) as Map;
      root['version'] = version;
      if (version < 3) root['data'].remove('photos');
      expect(() => decodeSnapshot(jsonEncode(root)), throwsFormatException);
    }
    for (final field in ['events', 'photos']) {
      final root =
          jsonDecode(encodeSnapshot(data().copyWith(events: [event()]))) as Map;
      root['data'].remove(field);
      expect(() => decodeSnapshot(jsonEncode(root)), throwsFormatException);
    }
  });
  test(
      'date range uses original wall date; changes never auto-select or unlink records',
      () {
    final e = event().copyWith(
        startDate: DateTime(2026, 10, 11), endDate: DateTime(2026, 10, 11));
    // UTC Oct 10 +08:00 is Oct 11 for this existing note.
    expect(e.includesDate(sampleNote('n').occurredLocal), isTrue);
    expect(e.includesDate(DateTime(2026, 10, 12)), isFalse);
    expect(e.copyWith(clearDates: true).includesDate(DateTime(1999)), isTrue);
    expect(e.copyWith(clearDates: true).noteIds, ['n']);
    expect(e.copyWith(name: 'renamed').createdAt, e.createdAt);
    expect(e.copyWith(name: 'renamed').createdOffsetMinutes, 480);
  });
  test(
      'record deletion cleans every event reference and preserves recurrence suppression',
      () {
    final old = data().copyWith(events: [event(), event('other')]);
    final withoutNote = deleteLifeNote(old, 'n');
    expect(withoutNote.events.every((e) => e.noteIds.isEmpty), isTrue);
    expect(withoutNote.events.length, 2);
    expect(withoutNote.entries, old.entries);
    final withoutEntry = deleteLedgerEntry(withoutNote, 'transfer');
    expect(withoutEntry.events.every((e) => !e.entryIds.contains('transfer')),
        isTrue);
    expect(withoutEntry.suppressedRecurringKeys, contains('plan:2024-02-29'));
    expect(decodeSnapshot(encodeSnapshot(withoutEntry)).events.length, 2);
    final noEvent = old.copyWith(events: []);
    expect(noEvent.notes, old.notes);
    expect(noEvent.entries, old.entries);
  });
  late Directory root;
  late LedgerStore store;
  setUpAll(sqfliteFfiInit);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('recorder_events_');
    store = LedgerStore(
        databasePath: '${root.path}/ledger.sqlite',
        factory: databaseFactoryFfi);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });
  test(
      'v5 multi-event source restores each accounting entry once and excludes every event',
      () async {
    await store.load();
    final mixed = data().copyWith(events: [event(), event('also')]);
    final source = encodeSnapshot(mixed);
    final prepared = readFinanceRestore(source);
    await store.replaceFromBackup(prepared.data, prepared.observations);
    final current = await store.load();
    expect(current.events, isEmpty);
    expect(current.notes, isEmpty);
    reconcileLegacy(source, current);
    expect(
        current.entries.map((e) => e.id).toSet().length, mixed.entries.length);
    final frozen = decodeSnapshot(source);
    expect(frozen.events.length, 2);
    expect(frozen.events.last.entryIds, frozen.events.first.entryIds);
  });
  test(
      'v3 originals and v5 events survive ZIP cross-directory restore and failure protection',
      () async {
    await store.load();
    final media = await store.photoStore();
    final photo = await media.importStream(Stream.value(photoBytes()),
        noteId: 'n', order: 0);
    final old = data().copyWith(photos: [photo]);
    expect(jsonDecode(encodeSnapshot(old))['version'], 3);
    expect(decodeSnapshot(encodeSnapshot(old)).events, isEmpty);
    final linked = old.copyWith(events: [event(), event('other')]);
    await expectLater(
        store.save(linked), throwsA(isA<LedgerStorageException>()));
    expect(() => encodeBackup(linked), throwsFormatException);
    expect(() => decodeBackup(encodeSnapshot(linked)), throwsFormatException);
    final archive = await BackupArchive(media).export(linked);
    final target = PhotoStore(Directory('${root.path}/target'));
    final prepared = await BackupArchive(target).prepare(archive);
    expect(prepared.data.toJson(), linked.toJson());
    expect(await target.original(photo).readAsBytes(), photoBytes());
    await prepared.dispose(prepared.data);
    expect(await target.original(photo).exists(), isTrue);
    media.release([photo]);
  });
}
