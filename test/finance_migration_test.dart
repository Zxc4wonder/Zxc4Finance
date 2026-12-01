import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/asset_snapshots.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/migration_archive.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'storage_upgrade_test.dart' show legacyBackup, sampleNote;

void main() {
  late Directory root;
  late String path;
  late LedgerStore store;
  setUpAll(sqfliteFfiInit);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('recorder-finance-migration-');
    path = p.join(root.path, 'recorder.sqlite');
    store = LedgerStore(databasePath: path, factory: databaseFactoryFfi);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });
  Future<void> seed(String text, {int version = 2}) async {
    final db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: version,
            singleInstance: false,
            onCreate: (db, _) async {
              await db.execute(
                  'CREATE TABLE ledger_state(id INTEGER PRIMARY KEY,part_count INTEGER)');
              await db.execute(
                  'CREATE TABLE ledger_chunks(part INTEGER PRIMARY KEY,payload TEXT)');
              if (version == 2) {
                await db.execute(
                    "CREATE TABLE app_preferences(id INTEGER PRIMARY KEY,last_tab TEXT CHECK(last_tab IN ('ledger','life','review')))");
                await db
                    .insert('app_preferences', {'id': 1, 'last_tab': 'life'});
              }
              await db.insert('ledger_state', {'id': 1, 'part_count': 2});
              final slice = text.length ~/ 2;
              await db.insert('ledger_chunks',
                  {'part': 0, 'payload': text.substring(0, slice)});
              await db.insert('ledger_chunks',
                  {'part': 1, 'payload': text.substring(slice)});
            }));
    await db.close();
  }

  Future<Database> raw() => databaseFactoryFfi.openDatabase(path,
      options: OpenDatabaseOptions(singleInstance: false));
  final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9WlWN00AAAAASUVORK5CYII=');
  final hash = sha256.convert(bytes).toString();
  final attachment = {
    'id': 'original',
    'noteId': 'life-1',
    'order': 0,
    'sha256': hash,
    'byteLength': bytes.length,
    'extension': 'png',
    'width': 1,
    'height': 1,
    'relativePath': 'photos/$hash.png'
  };
  String mixed() {
    final backup = jsonDecode(legacyBackup()) as Map;
    backup['version'] = 7;
    (backup['data'] as Map<String, dynamic>).addAll({
      'notes': [sampleNote().toJson()],
      'photos': [attachment],
      'events': [],
      'noteEntryLinks': [
        {'noteId': 'life-1', 'entryId': 'expense'}
      ],
      'dailyStates': [],
      'routine': null,
    });
    return jsonEncode(backup);
  }

  test(
      'mixed upgrade preserves exact snapshot, originals and draft, reopens financial rows only',
      () async {
    final source = mixed();
    await seed(source);
    final oldMedia = Directory(p.join(root.path, 'recorder-media'));
    final original = File(p.join(oldMedia.path, 'photos', '$hash.png'));
    await original.parent.create(recursive: true);
    await original.writeAsBytes(bytes);
    final draft = jsonEncode({
      'photos': [attachment],
      'body': '未保存的草稿'
    });
    await File(p.join(oldMedia.path, 'picker-draft.json')).writeAsString(draft);
    final result = await store.load();
    expect(result.notes, isEmpty);
    expect(result.photos, isEmpty);
    expect(result.entries.length, 4);
    expect(accountBalance(result, 'cash'), 86500);
    expect(accountBalance(result, 'fund'), 30000);
    expect(result.suppressedRecurringKeys, ['plan:2024-01-31']);
    final archive = store.migrationBackup!;
    expect(
        await File(p.join(archive.path, 'ledger.json')).readAsString(), source);
    expect(
        await File(p.join(archive.path, 'media', 'photos', '$hash.png'))
            .readAsBytes(),
        bytes);
    expect(
        await File(p.join(archive.path, 'media', 'picker-draft.json'))
            .readAsString(),
        draft);
    expect(await oldMedia.exists(), isTrue);
    expect(encodeFinanceBackup(await MigrationArchive.verify(archive)),
        encodeFinanceBackup(result));
    final envelope = jsonDecode(encodeFinanceBackup(result)) as Map;
    expect((envelope['data'] as Map).containsKey('notes'), isFalse);
    await store.close();
    store = LedgerStore(databasePath: path, factory: databaseFactoryFfi);
    expect(
        encodeFinanceBackup(await store.load()), encodeFinanceBackup(result));
    expect(store.migrationBackup!.path, archive.path);
    final db = await raw();
    expect(await db.getVersion(), 5);
    expect(
        (await db.query('ledger_chunks', orderBy: 'part'))
            .map((r) => r['payload'])
            .join(),
        source);
    expect(await oldMedia.exists(), isTrue);
    expect(store.migrationExportVerified, isFalse);
    final archivedPhoto =
        File(p.join(archive.path, 'media', 'photos', '$hash.png'));
    await archivedPhoto.writeAsBytes([1, 2, 3]);
    await expectLater(
        store.completeVerifiedArchiveExport(), throwsFormatException);
    expect(await original.readAsBytes(), bytes);
    expect((await db.query('ledger_chunks')).length, 2);
    await archivedPhoto.writeAsBytes(bytes);
    // The Dart callback is reached only after a positive, hash-verified SAF return.
    await store.completeVerifiedArchiveExport();
    expect(store.migrationExportVerified, isTrue);
    expect(await oldMedia.exists(), isFalse);
    await store.completeVerifiedArchiveExport();
    expect(
        await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE name IN ('ledger_state','ledger_chunks','app_preferences')"),
        isEmpty);
    await db.close();
  });

  test(
      'missing photo leaves old SQLite version and bytes intact, repair and retry migrates once',
      () async {
    final source = mixed();
    await seed(source, version: 1);
    await expectLater(store.load(), throwsA(isA<LedgerStorageException>()));
    final db = await raw();
    expect(await db.getVersion(), 1);
    expect(
        (await db.query('ledger_chunks', orderBy: 'part'))
            .map((r) => r['payload'])
            .join(),
        source);
    await db.close();
    final original =
        File(p.join(root.path, 'recorder-media', 'photos', '$hash.png'));
    await original.parent.create(recursive: true);
    await original.writeAsBytes(bytes);
    final result = await store.load();
    expect(result.entries.length, 4);
    expect((await store.load()).entries.length, 4);
  });

  test(
      'fresh store skips migration; stale writers and failed transactions leave the active ledger intact',
      () async {
    await store.load();
    expect(store.migrationBackup, isNull);
    final stale = LedgerStore(databasePath: path, factory: databaseFactoryFfi);
    await stale.load();
    const data = LedgerData(accounts: [
      Account(id: 'wallet', name: '钱包', openingBalanceCents: 1500)
    ]);
    await store.save(data);
    await expectLater(
        stale.save(const LedgerData()), throwsA(isA<LedgerStorageException>()));
    await stale.close();
    final db = await raw();
    await db.execute(
        "CREATE TRIGGER fail_save BEFORE UPDATE ON finance_state BEGIN SELECT RAISE(ABORT,'disk full'); END");
    await expectLater(
        store.save(const LedgerData()), throwsA(isA<LedgerStorageException>()));
    await db.close();
    expect(accountBalance(await store.load(), 'wallet'), 1500);
  });
  test(
      'past observation survives a backdated correction and transfer to a new installation',
      () async {
    var today = DateTime(2026, 1, 31);
    await store.close();
    store = LedgerStore(
        databasePath: path, factory: databaseFactoryFfi, now: () => today);
    await store.load();
    final data = LedgerData(accounts: [
      Account(
          id: 'a',
          name: '现金',
          openingBalanceCents: 10000,
          openingDate: DateTime(2026, 1),
          classHistory: [AccountPolicy(DateTime(2026, 1), AssetClass.cash)])
    ]);
    await store.save(data);
    today = DateTime(2026, 2, 2);
    final edit = data.copyWith(entries: [
      LedgerEntry(
          id: 'backdated',
          accountId: 'a',
          amountCents: 500,
          date: DateTime(2026, 1, 30),
          kind: EntryKind.expense,
          category: '餐饮')
    ]);
    await store.save(edit);
    final db = await raw();
    final january = await db
        .query('asset_snapshots', where: 'as_of=?', whereArgs: ['2026-01-31']);
    expect({for (final row in january) row['series']: row['spendable']},
        {'statement': 9500, 'observation': 10000});
    expect(
        await db.rawQuery(
            "SELECT * FROM asset_snapshots WHERE as_of < '2026-01-01'"),
        isEmpty);
    await db.close();
    final source = await store.exportBackup();
    final envelope = jsonDecode(source) as Map;
    final observations =
        AssetSnapshots.parseObservations(envelope['observations']);
    expect(observations.length, 2);
    final target = LedgerStore(
        databasePath: p.join(root.path, 'restored.sqlite'),
        factory: databaseFactoryFfi,
        now: () => today);
    await target.load();
    final contents = decodeFinanceContents(source);
    await target.replaceFromInventoryBackup(
        contents.data, observations, contents.inventory);
    expect(await target.exportBackup(), source);
    final tampered = jsonDecode(source) as Map<String, dynamic>;
    ((tampered['observations'] as List).first as Map)['assets'] = 1;
    expect(
        () => decodeFinanceFile(jsonEncode(tampered)), throwsFormatException);
    await target.close();
  });
  test(
      'all seven supported snapshot versions retain the legacy financial control totals',
      () async {
    for (var version = 1; version <= 7; version++) {
      final root = jsonDecode(legacyBackup()) as Map<String, dynamic>;
      root['version'] = version;
      final data = root['data'] as Map<String, dynamic>;
      if (version >= 2) data['notes'] = [sampleNote().toJson()];
      if (version >= 3) data['photos'] = [];
      if (version >= 5) data['events'] = [];
      if (version >= 6)
        data['noteEntryLinks'] = [
          {'noteId': 'life-1', 'entryId': 'expense'}
        ];
      if (version >= 7) {
        data['dailyStates'] = [];
        data['routine'] = null;
      }
      final source = jsonEncode(root);
      final financial =
          decodeFinanceFile(source, originalPhotosVerified: version == 3);
      reconcileLegacy(source, financial);
      expect(accountBalance(financial, 'cash'), 86500);
      expect(financial.notes, isEmpty);
      expect(financial.entries.map((e) => e.id),
          ['transfer', 'expense', 'income', 'adjustment']);
    }
  });
  test(
      'sealed archive is reused after interrupted migration even across midnight',
      () async {
    final source = legacyBackup();
    final earlier =
        decodeFinanceFile(source, migratedOn: DateTime(2025, 12, 31));
    final a = await MigrationArchive.create(root, source, earlier);
    final later = decodeFinanceFile(source, migratedOn: DateTime(2026, 1, 1));
    final b = await MigrationArchive.create(root, source, later);
    expect(b.directory.path, a.directory.path);
    expect(b.finance.baselineDate, DateTime(2025, 12, 31));
    expect(await a.directory.parent.list().length, 1);
  });
}
