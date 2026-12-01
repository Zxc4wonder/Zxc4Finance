import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/backup_archive.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/file_transfer.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/photo_store.dart';
import 'package:zxc4finance/note_place.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'photo_backup_test.dart' show photoBytes;
import 'storage_upgrade_test.dart' show legacyBackup, sampleNote;

final _state = DailyState(date: DateTime(2024, 2, 29), mood: 4, energy: 2);
const _routine = RoutineSettings(workdays: [2, 3, 4, 5, 6]);

// Build old version shapes explicitly, independently of the current encoder.
String _oldSnapshot(int version) {
  final source = jsonDecode(legacyBackup()) as Map<String, dynamic>;
  source['version'] = version;
  final data = source['data'] as Map<String, dynamic>;
  if (version >= 2) {
    data['notes'] = [
      sampleNote()
          .copyWith(place: version >= 4 ? const NotePlace(name: '江边') : null)
          .toJson(),
    ];
  }
  if (version >= 3) data['photos'] = [];
  if (version >= 5) {
    data['events'] = [
      LifeEvent(
        id: 'event',
        name: '值得记住的一天',
        createdAt: DateTime.utc(2024, 3, 1),
        startDate: DateTime(2024, 2, 29),
        endDate: DateTime(2024, 2, 29),
        noteIds: ['life-1'],
        entryIds: ['expense'],
      ).toJson(),
    ];
  }
  if (version >= 6) {
    data['noteEntryLinks'] = [
      const NoteEntryLink(noteId: 'life-1', entryId: 'expense').toJson(),
    ];
  }
  if (version >= 7) {
    data['dailyStates'] = [_state.toJson()];
    data['routine'] = _routine.toJson();
  }
  return jsonEncode(source);
}

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'v7 round-trip retains state, optional routine and every existing field',
    () {
      final old = decodeSnapshot(_oldSnapshot(6));
      final data = old.copyWith(dailyStates: [_state], routine: _routine);
      final encoded = encodeBackup(data);
      expect(jsonDecode(encoded)['version'], 7);
      expect(decodeBackup(encoded).toJson(), data.toJson());
      expect(data.copyWith().toJson(), data.toJson());
      expect(data.copyWith(clearRoutine: true).routine, isNull);
      expect(
        data.copyWith(clearRoutine: true).dailyStates.single.toJson(),
        _state.toJson(),
      );
      expect(accountBalance(data, 'cash'), 86500);
      expect(accountBalance(data, 'fund'), 30000);
      expect(totalAssets(data), totalAssets(old));
      expect(exportCsv(data), exportCsv(old));
      expect(reportForMonth(data, DateTime(2024, 2)).expenseCents, 5000);
      expect(pendingRecurring(data, DateTime(2024, 3, 31)).length, 1);
    },
  );

  test(
    'state-only and routine-only snapshots explicitly include v7 collections',
    () {
      for (final data in [
        LedgerData(dailyStates: [_state]),
        const LedgerData(routine: _routine),
      ]) {
        final snapshot = jsonDecode(encodeSnapshot(data)) as Map;
        expect(snapshot['version'], 7);
        final fields = snapshot['data'] as Map;
        expect(
          fields.keys,
          containsAll([
            'dailyStates',
            'routine',
            'photos',
            'events',
            'noteEntryLinks',
          ]),
        );
        expect(decodeBackup(jsonEncode(snapshot)).toJson(), data.toJson());
      }
    },
  );

  test(
    'missing days remain absent and arbitrary weekdays affect estimates only',
    () {
      final data = decodeBackup(
        encodeBackup(LedgerData(dailyStates: [_state])),
      );
      expect(data.dailyStates.length, 1);
      expect(data.dailyStates.single.energy, 2);
      expect(
        _routine.freeMinutesFor(DateTime(2024, 3, 2)),
        420,
      ); // Saturday works.
      expect(
        _routine.freeMinutesFor(DateTime(2024, 3, 4)),
        960,
      ); // Monday rests.
      expect(
        const RoutineSettings(workdays: [])
            .freeMinutesFor(DateTime(2024, 3, 2)),
        960,
      );
    },
  );

  test(
      'state dates use calendar components and reject unsupported years before save',
      () {
    final lateDay = DailyState(
      date: DateTime.utc(2026, 11, 10, 23, 59),
      mood: 3,
      energy: 4,
    );
    final restored = decodeBackup(
      encodeBackup(LedgerData(dailyStates: [lateDay])),
    );
    expect(dateKey(restored.dailyStates.single.date), '2026-11-10');
    expect(restored.dailyStates.single.date.hour, 0);
    for (final year in [0, 10000]) {
      expect(
        () => decodeSnapshot(
          encodeSnapshot(
            LedgerData(
              dailyStates: [lateDay.copyWith(date: DateTime.utc(year))],
            ),
          ),
        ),
        throwsFormatException,
      );
    }
    expect(
      () => decodeSnapshot(
        encodeSnapshot(
          LedgerData(
            dailyStates: [
              lateDay,
              lateDay.copyWith(date: DateTime(2026, 11, 10)),
            ],
          ),
        ),
      ),
      throwsFormatException,
    );
  });

  test(
    'rejects corrupt v7 state, duplicate dates, routine and version mismatches',
    () {
      for (final change in <void Function(Map<String, dynamic>)>[
        (d) => d.remove('dailyStates'),
        (d) => d.remove('routine'),
        (d) => d.remove('noteEntryLinks'),
        (d) => d.remove('photos'),
        (d) => d.remove('events'),
        (d) => d['dailyStates'] = null,
        (d) => d['dailyStates'] = [_state.toJson(), _state.toJson()],
        (d) => (d['dailyStates'][0] as Map)['mood'] = 0,
        (d) => (d['dailyStates'][0] as Map)['energy'] = 6,
        (d) => (d['dailyStates'][0] as Map)['mood'] = 2.5,
        (d) => (d['dailyStates'][0] as Map)['energy'] = null,
        (d) => (d['dailyStates'][0] as Map)['date'] = '2023-02-29',
        (d) => (d['dailyStates'][0] as Map)['date'] = '0000-01-01',
        (d) => (d['dailyStates'][0] as Map)['date'] = '10000-01-01',
        (d) => (d['dailyStates'][0] as Map)['date'] = '2026-13-01',
        (d) => (d['dailyStates'][0] as Map)['date'] = '2026-04-31',
        (d) => (d['dailyStates'][0] as Map)['date'] = '2026-01-01T00:00:00Z',
        (d) => d['routine'] = [],
        (d) => (d['routine'] as Map)['sleepMinutesPerDay'] = -1,
        (d) => (d['routine'] as Map)['workMinutesPerWorkday'] = 1440,
        (d) => (d['routine'] as Map)['commuteMinutesPerWorkday'] = 0.5,
        (d) => (d['routine'] as Map)['workdays'] = [1, 1],
        (d) => (d['routine'] as Map)['workdays'] = [0, 8],
        (d) => (d['routine'] as Map)['workdays'] = ['1'],
        (d) => (d['routine'] as Map).remove('workdays'),
        (d) => (d['routine'] as Map).remove('sleepMinutesPerDay'),
      ]) {
        final json = jsonDecode(
          encodeSnapshot(LedgerData(dailyStates: [_state], routine: _routine)),
        ) as Map<String, dynamic>;
        change(json['data'] as Map<String, dynamic>);
        expect(() => decodeSnapshot(jsonEncode(json)), throwsFormatException);
      }
      for (var version = 1; version <= 6; version++) {
        for (final field in ['dailyStates', 'routine']) {
          final json =
              jsonDecode(_oldSnapshot(version)) as Map<String, dynamic>;
          (json['data'] as Map)[field] = field == 'routine' ? null : [];
          expect(() => decodeSnapshot(jsonEncode(json)), throwsFormatException);
        }
      }
    },
  );

  group('real SQLite migration and transaction safety', () {
    late Directory directory;
    late String path;
    late List<LedgerStore> stores;
    LedgerStore open() {
      final result = LedgerStore(
        databasePath: path,
        factory: databaseFactoryFfi,
      );
      stores.add(result);
      return result;
    }

    Future<Database> raw() => databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(singleInstance: false),
        );

    Future<void> seed(int version) async {
      final db = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: version == 1 ? 1 : 2,
          singleInstance: false,
          onCreate: (db, schema) async {
            await db.execute(
              'CREATE TABLE ledger_state (id INTEGER PRIMARY KEY, part_count INTEGER NOT NULL)',
            );
            await db.execute(
              'CREATE TABLE ledger_chunks (part INTEGER PRIMARY KEY, payload TEXT NOT NULL)',
            );
            if (schema == 2)
              await db.execute(
                'CREATE TABLE app_preferences (id INTEGER PRIMARY KEY, last_tab TEXT NOT NULL)',
              );
            await db.insert('ledger_state', {'id': 1, 'part_count': 1});
            await db.insert('ledger_chunks', {
              'part': 0,
              'payload': _oldSnapshot(version),
            });
          },
        ),
      );
      await db.close();
    }

    setUp(() async {
      directory = await Directory.systemTemp.createTemp(
        'recorder_state_upgrade_',
      );
      path = '${directory.path}/recorder.sqlite';
      stores = [];
    });
    tearDown(() async {
      for (final store in stores) {
        await store.close();
      }
      await directory.delete(recursive: true);
    });

    for (var version = 1; version <= 7; version++) {
      test(
          'SQLite historical v$version migrates to finance and preserves exact life fields in its verified original',
          () async {
        await seed(version);
        final store = open();
        final expected = _oldSnapshot(version);
        final migrated = await store.load();
        expect(migrated.routine, isNull);
        expect(migrated.notes, isEmpty);
        expect(migrated.events, isEmpty);
        expect(migrated.dailyStates, isEmpty);
        expect(migrated.noteEntryLinks, isEmpty);
        reconcileLegacy(expected, migrated);
        final db = await raw();
        try {
          expect(await db.getVersion(), 5);
          expect((await db.query('ledger_chunks')).single['payload'], expected);
        } finally {
          await db.close();
        }
        final physicalOriginal =
            File('${store.migrationBackup!.path}/ledger.json');
        expect(await physicalOriginal.readAsString(), expected);
        final actual = decodeSnapshot(await physicalOriginal.readAsString());
        if (version >= 7) {
          expect(actual.routine!.toJson(), _routine.toJson());
          expect(actual.dailyStates.single.toJson(), _state.toJson());
        }
        final exported = await store.exportBackup();
        expect(jsonDecode(exported)['version'], 9);
        expect((jsonDecode(exported)['data'] as Map).containsKey('routine'),
            isFalse);
        await store.close();
        expect(financeFields(await open().load()), financeFields(migrated));
      });
    }

    test(
        'v6 photos, event and direct links survive financially atomic catch-up/reopen in the original only',
        () async {
      await seed(6);
      final media = PhotoStore(Directory('${directory.path}/recorder-media'));
      final bytes = photoBytes();
      final photo = await media.importStream(Stream.value(bytes),
          noteId: 'life-1', order: 0);
      final rawDoc = jsonDecode(_oldSnapshot(6)) as Map<String, dynamic>;
      (rawDoc['data'] as Map<String, dynamic>)['photos'] = [photo.toJson()];
      final source = jsonEncode(rawDoc);
      final db = await raw();
      await db.update('ledger_chunks', {'payload': source}, where: 'part=0');
      final store = open(), controller = LedgerController(store);
      try {
        await controller.load();
        expect(controller.error, isNull);
        final before = controller.data;
        final archive = store.migrationBackup!;
        final frozen = decodeSnapshot(
            await File('${archive.path}/ledger.json').readAsString());
        expect(frozen.events.single.entryIds, ['expense']);
        expect(frozen.noteEntryLinks.single.toJson(),
            {'noteId': 'life-1', 'entryId': 'expense'});
        await db.execute(
            "CREATE TRIGGER fail_catchup BEFORE UPDATE ON finance_state BEGIN SELECT RAISE(ABORT,'disk full'); END");
        LedgerData due(LedgerData d) =>
            applyRecurring(d, DateTime(2024, 3, 31));
        await expectLater(
            controller.update(due), throwsA(isA<LedgerStorageException>()));
        expect(identical(before, controller.data), isTrue);
        expect((await db.query('ledger_chunks')).single['payload'], source);
        await db.execute('DROP TRIGGER fail_catchup');
        await controller.update(due);
        await store.close();
        final done = await open().load();
        expect(done.entries.last.recurringKey, 'plan:2024-03-31');
        expect(due(done).entries.length, before.entries.length + 1);
        expect(done.suppressedRecurringKeys, ['plan:2024-01-31']);
        expect(done.events, isEmpty);
        expect(totalAssets(done), totalAssets(before));
        expect(await media.original(photo).readAsBytes(), bytes);
        expect(
            await File('${archive.path}/media/${photo.relativePath}')
                .readAsBytes(),
            bytes);
      } finally {
        controller.dispose();
        await db.close();
      }
    });

    test(
        'v7 zip validates daily-state source but projects only finance, leaving the chosen ZIP byte-exact',
        () async {
      final store = open();
      await store.load();
      final media = await store.photoStore();
      final photo = await media.importStream(Stream.value(photoBytes()),
          noteId: 'life-1', order: 0);
      final mixed = decodeSnapshot(_oldSnapshot(7)).copyWith(photos: [photo]);
      final archive = await BackupArchive(media).export(mixed);
      final before = await archive.readAsBytes();
      final raw = await readVerifiedLegacyArchive(archive);
      expect(decodeSnapshot(raw).routine!.toJson(), _routine.toJson());
      final prepared = readFinanceRestore(raw, verifiedPackage: true);
      expect(prepared.data.notes, isEmpty);
      await store.replaceFromBackup(prepared.data, prepared.observations);
      final saved = await open().load();
      expect(accountBalance(saved, 'cash'), 86500);
      expect(saved.dailyStates, isEmpty);
      expect(saved.routine, isNull);
      expect(await archive.readAsBytes(), before);
    });
  });
}
