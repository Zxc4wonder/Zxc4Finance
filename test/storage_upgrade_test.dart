import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/file_transfer.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// This fixture uses the actual pre-V1 JSON shape, not the new encoder.
String legacyBackup() => jsonEncode({
      'version': 1,
      'currency': 'CNY',
      'data': {
        'accounts': [
          {'id': 'cash', 'name': '现金', 'openingBalanceCents': 100000},
          {'id': 'fund', 'name': '基金', 'openingBalanceCents': 20000},
        ],
        'entries': [
          {
            'id': 'transfer',
            'kind': 'transfer',
            'amountCents': 10000,
            'accountId': 'cash',
            'toAccountId': 'fund',
            'category': '',
            'note': '定投',
            'date': '2024-02-29',
            'recurringKey': 'plan:2024-02-29'
          },
          {
            'id': 'expense',
            'kind': 'expense',
            'amountCents': 5000,
            'accountId': 'cash',
            'toAccountId': null,
            'category': '餐饮',
            'note': '聚餐🙂',
            'date': '2024-02-29',
            'recurringKey': null
          },
          {
            'id': 'income',
            'kind': 'income',
            'amountCents': 2000,
            'accountId': 'cash',
            'toAccountId': null,
            'category': '其他',
            'note': '',
            'date': '2024-02-29',
            'recurringKey': null
          },
          {
            'id': 'adjustment',
            'kind': 'adjustment',
            'amountCents': -500,
            'accountId': 'cash',
            'toAccountId': null,
            'category': '余额校准',
            'note': '',
            'date': '2024-02-29',
            'recurringKey': null
          },
        ],
        'rules': [
          {
            'id': 'plan',
            'name': '定投',
            'kind': 'transfer',
            'amountCents': 10000,
            'accountId': 'cash',
            'toAccountId': 'fund',
            'category': '',
            'unit': 'monthly',
            'startDate': '2024-01-31',
            'endDate': null,
            'enabled': true,
            'processedThrough': '2024-02-29'
          },
        ],
        'suppressedRecurringKeys': ['plan:2024-01-31'],
      },
    });

LifeNote sampleNote([String id = 'life-1']) => LifeNote(
      id: id,
      body: '周末散步\n🙂',
      occurredAt: DateTime.utc(2026, 10, 10, 16, 30),
      createdAt: DateTime.utc(2026, 10, 13, 2),
      occurredOffsetMinutes: 480,
      createdOffsetMinutes: 480,
      tags: ['日常'],
    );

void main() {
  late Directory directory;
  late String path;
  late List<LedgerStore> stores;
  LedgerStore openStore() {
    final store = LedgerStore(databasePath: path, factory: databaseFactoryFfi);
    stores.add(store);
    return store;
  }

  Future<Database> raw() => databaseFactoryFfi.openDatabase(path,
      options: OpenDatabaseOptions(singleInstance: false));

  Future<void> createLegacy(
      {bool conflictingTable = false, String? payload}) async {
    final db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1,
            singleInstance: false,
            onCreate: (db, _) async {
              await db.execute(
                  'CREATE TABLE ledger_state (id INTEGER PRIMARY KEY CHECK (id = 1), part_count INTEGER NOT NULL CHECK (part_count > 0))');
              await db.execute(
                  'CREATE TABLE ledger_chunks (part INTEGER PRIMARY KEY CHECK (part >= 0), payload TEXT NOT NULL)');
              await db.insert('ledger_state', {'id': 1, 'part_count': 1});
              await db.insert('ledger_chunks',
                  {'part': 0, 'payload': payload ?? legacyBackup()});
              if (conflictingTable)
                await db
                    .execute('CREATE TABLE finance_accounts (unexpected TEXT)');
            }));
    await db.close();
  }

  void expectAccounting(LedgerData data) {
    expect(accountBalance(data, 'cash'), 86500);
    expect(accountBalance(data, 'fund'), 30000);
    expect(totalAssets(data), 116500);
    final report = reportForMonth(data, DateTime(2024, 2));
    expect(report.expenseCents, 5000);
    expect(report.incomeCents, 2000);
    expect(pendingRecurring(data, DateTime(2024, 2, 29)), isEmpty);
    expect(pendingRecurring(data, DateTime(2024, 3, 31)).length, 1);
    expect(data.suppressedRecurringKeys, ['plan:2024-01-31']);
  }

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('recorder_upgrade_');
    path = '${directory.path}/recorder.sqlite';
    stores = [];
  });
  tearDown(() async {
    for (final store in stores) {
      await store.close();
    }
    await directory.delete(recursive: true);
  });

  test(
      'real SQLite v1 upgrades to schema 5, freezes source and writes new changes to the finance tables',
      () async {
    await createLegacy();
    final store = openStore();
    final loaded = await store.load();
    expectAccounting(loaded);
    reconcileLegacy(legacyBackup(), loaded);
    expect(loaded.notes, isEmpty);
    final db = await raw();
    try {
      expect(await db.getVersion(), 5);
      expect(
          (await db.query('ledger_chunks')).single['payload'], legacyBackup());
      final renamed = loaded.copyWith(accounts: [
        loaded.accounts.first.copyWith(name: '日常现金'),
        loaded.accounts.last
      ]);
      await store.save(renamed);
      await store.close();
      final reopened = await openStore().load();
      expectAccounting(reopened);
      expect(reopened.accounts.first.name, '日常现金');
      expect(
          (await db.query('ledger_chunks')).single['payload'], legacyBackup());
      expect((await db.query('finance_entries')).length, 4);
    } finally {
      await db.close();
    }
  });

  test(
      'failed schema migration rolls back version and retains original ledger bytes',
      () async {
    await createLegacy(conflictingTable: true);
    await expectLater(
        openStore().load(), throwsA(isA<LedgerStorageException>()));
    final db = await raw();
    try {
      expect(await db.getVersion(), 1);
      expect(
          (await db.query('ledger_chunks')).single['payload'], legacyBackup());
      expect((await db.query('ledger_state')).single['part_count'], 1);
      await db.execute('DROP TABLE finance_accounts');
    } finally {
      await db.close();
    }
    final recovered = await openStore().load();
    expectAccounting(recovered);
  });

  test(
      'corrupt legacy snapshot stays intact and does not become an empty ledger',
      () async {
    await createLegacy(payload: '{broken');
    await expectLater(
        openStore().load(), throwsA(isA<LedgerStorageException>()));
    final db = await raw();
    try {
      expect((await db.query('ledger_chunks')).single['payload'], '{broken');
    } finally {
      await db.close();
    }
  });

  test('retired note fields survive only in the archived payload', () async {
    final mixed = decodeBackup(legacyBackup()).copyWith(notes: [sampleNote()]);
    final source = encodeSnapshot(mixed);
    await createLegacy(payload: source);
    final store = openStore();
    final loaded = await store.load();
    expectAccounting(loaded);
    expect(loaded.notes, isEmpty);
    expect(
        await File('${store.migrationBackup!.path}/ledger.json').readAsString(),
        source);
    final modern = await store.exportBackup();
    final fields = (jsonDecode(modern) as Map)['data'] as Map;
    expect(fields.containsKey('notes'), isFalse);
    expect(modern.contains('周末散步'), isFalse);
    await expectLater(
        store.save(mixed), throwsA(isA<LedgerStorageException>()));
    expect(await store.exportBackup(), modern);
  });

  test(
      'failed first finance save leaves both UI and frozen original in place, retry persists',
      () async {
    await createLegacy();
    final store = openStore(), db = await raw();
    final controller = LedgerController(store);
    try {
      await controller.load();
      final before = controller.data;
      final rename = before.copyWith(accounts: [
        before.accounts.first.copyWith(name: '钱包'),
        before.accounts.last
      ]);
      await db.execute(
          "CREATE TRIGGER fail_snapshot BEFORE UPDATE ON finance_state BEGIN SELECT RAISE(ABORT,'disk full'); END");
      await expectLater(controller.update((_) => rename),
          throwsA(isA<LedgerStorageException>()));
      expect(identical(controller.data, before), isTrue);
      expect(controller.saving, isFalse);
      expect(
          (await db.query('ledger_chunks')).single['payload'], legacyBackup());
      expect(
          (await store.load()).accounts.first.name, before.accounts.first.name);
      await db.execute('DROP TRIGGER fail_snapshot');
      await controller.update((_) => rename);
      expect((await openStore().load()).accounts.first.name, '钱包');
    } finally {
      await db.close();
      controller.dispose();
    }
  });

  test(
      'mixed restore requires valid legacy input and replaces only financial data atomically',
      () async {
    final store = openStore(), controller = LedgerController(store);
    await controller.load();
    final current = controller.data;
    final source = encodeSnapshot(
        decodeBackup(legacyBackup()).copyWith(notes: [sampleNote()]));
    final invalid = jsonDecode(source) as Map<String, dynamic>;
    (invalid['data']['notes'][0] as Map)['body'] = '';
    expect(
        () => readFinanceRestore(jsonEncode(invalid)), throwsFormatException);
    final restore = readFinanceRestore(source);
    expect(restore.legacy, isTrue);
    final db = await raw();
    try {
      await db.execute(
          "CREATE TRIGGER fail_restore BEFORE UPDATE ON finance_state BEGIN SELECT RAISE(ABORT,'disk full'); END");
      await expectLater(
          controller.update((_) => restore.data,
              restoredObservations: restore.observations),
          throwsA(isA<LedgerStorageException>()));
      expect(identical(current, controller.data), isTrue);
      expect((await store.load()).entries, isEmpty);
      await db.execute('DROP TRIGGER fail_restore');
      await controller.update((_) => restore.data,
          restoredObservations: restore.observations);
      final saved = await openStore().load();
      expectAccounting(saved);
      expect(saved.notes, isEmpty);
    } finally {
      await db.close();
      controller.dispose();
    }
  });

  test(
      'large Unicode legacy history and names are preserved across migration and queued financial writes',
      () async {
    final data = decodeBackup(legacyBackup());
    final source = encodeSnapshot(data.copyWith(
        notes: List.generate(
            100, (i) => sampleNote('n$i').copyWith(body: '🙂' * 1000))));
    await createLegacy(payload: source);
    final store = openStore();
    final loaded = await store.load();
    expect(
        await File('${store.migrationBackup!.path}/ledger.json').readAsString(),
        source);
    final next = loaded.copyWith(accounts: [
      loaded.accounts.first.copyWith(name: '现金🙂'),
      loaded.accounts.last
    ]);
    await Future.wait([store.save(loaded), store.save(next)]);
    await store.close();
    final restored = await openStore().load();
    expectAccounting(restored);
    expect(restored.accounts.first.name, '现金🙂');
    expect(restored.notes, isEmpty);
  });
}
