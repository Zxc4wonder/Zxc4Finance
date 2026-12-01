import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late String path;
  late List<LedgerStore> stores;

  LedgerStore openStore() {
    final store = LedgerStore(databasePath: path, factory: databaseFactoryFfi);
    stores.add(store);
    return store;
  }

  final original = LedgerData(
    accounts: const [
      Account(id: 'cash', name: '现金', openingBalanceCents: 100000),
      Account(id: 'fund', name: '基金', openingBalanceCents: 20000),
    ],
    entries: [
      LedgerEntry(
        id: 'buy-fund',
        kind: EntryKind.transfer,
        amountCents: 10000,
        accountId: 'cash',
        toAccountId: 'fund',
        category: '',
        note: '基金定投',
        date: DateTime(2024, 2, 29),
        recurringKey: 'fund-plan:2024-02-29',
      ),
    ],
    rules: [
      RecurringRule(
        id: 'fund-plan',
        name: '基金定投',
        kind: EntryKind.transfer,
        amountCents: 10000,
        accountId: 'cash',
        toAccountId: 'fund',
        category: '',
        unit: RepeatUnit.monthly,
        startDate: DateTime(2024, 1, 31),
        processedThrough: DateTime(2024, 2, 29),
      ),
    ],
    suppressedRecurringKeys: const ['fund-plan:2024-01-31'],
  );

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('recorder_sqlite_test_');
    path = p.join(directory.path, 'ledger.sqlite');
    stores = [];
  });
  tearDown(() async {
    for (final store in stores) {
      await store.close();
    }
    await directory.delete(recursive: true);
  });

  test(
    'first launch opens a real SQLite file with no demonstration data',
    () async {
      final store = openStore();
      final empty = await store.load();
      expect(empty.accounts, isEmpty);
      expect(empty.entries, isEmpty);
      expect(empty.rules, isEmpty);
      expect(await File(path).exists(), isTrue);
      final header = await File(path)
          .openRead(0, 16)
          .fold<List<int>>([], (all, bytes) => all..addAll(bytes));
      expect(String.fromCharCodes(header), 'SQLite format 3\u0000');
    },
  );

  test(
      'reopening restores entries, balances, recurrence cursor and suppression together',
      () async {
    final first = openStore();
    await first.save(original);
    await first.close();
    final second = openStore();
    final loaded = await second.load();
    expect(loaded.toJson(), original.toJson());
    expect(accountBalance(loaded, 'cash'), 90000);
    expect(accountBalance(loaded, 'fund'), 30000);
    expect(totalAssets(loaded), 120000);
    expect(pendingRecurring(loaded, DateTime(2024, 2, 29)), isEmpty);
    expect(pendingRecurring(loaded, DateTime(2024, 3, 31)).length, 1);
  });

  test(
      'invalid replacement is rejected before writing and saved ledger survives reopen',
      () async {
    final store = openStore();
    await store.save(original);
    final invalid = original.copyWith(accounts: []);
    await expectLater(
      store.save(invalid),
      throwsA(isA<LedgerStorageException>()),
    );
    expect((await store.load()).toJson(), original.toJson());
    await store.close();
    expect((await openStore().load()).toJson(), original.toJson());
  });

  test(
      'multi-megabyte Unicode snapshots survive SQLite round-trip without truncation',
      () async {
    final note = '🙂' * 2000;
    final large = original.copyWith(
      entries: List.generate(
        420,
        (index) => LedgerEntry(
          id: 'large-$index',
          kind: EntryKind.expense,
          amountCents: index + 1,
          accountId: 'cash',
          category: '其他',
          note: note,
          date: DateTime(2024, 2, 29),
        ),
      ),
    );
    final store = openStore();
    await store.save(large);
    await store.close();
    final restored = await openStore().load();
    expect(restored.toJson(), large.toJson());
    expect(restored.entries.last.note, note);
    expect(totalAssets(restored), totalAssets(large));
  });

  test('SQLite abort rolls back changes and a later save recovers normally',
      () async {
    final store = openStore();
    await store.save(original);
    final control = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    try {
      // The trigger deliberately touches the existing row before raising an
      // SQLite error. The surrounding transaction must roll that deletion back.
      await control.execute('''
        CREATE TRIGGER fail_snapshot BEFORE UPDATE ON finance_state
        BEGIN
          DELETE FROM finance_entries;
          SELECT RAISE(ABORT, 'simulated write failure');
        END
      ''');
      final changed = original.copyWith(
        accounts: [
          original.accounts[0].copyWith(name: '新名称'),
          original.accounts[1],
        ],
      );
      await expectLater(
        store.save(changed),
        throwsA(isA<LedgerStorageException>()),
      );
      expect((await store.load()).toJson(), original.toJson());
      await control.execute('DROP TRIGGER fail_snapshot');
      await store.save(changed);
      expect((await store.load()).toJson(), changed.toJson());
    } finally {
      await control.close();
    }
  });

  test(
    'concurrent save requests preserve order and immutable snapshots',
    () async {
      final store = openStore();
      final mutableAccounts = [...original.accounts];
      final first = original.copyWith(accounts: mutableAccounts);
      final firstSave = store.save(first);
      mutableAccounts[0] = mutableAccounts[0].copyWith(
        name: 'changed after save call',
      );
      await firstSave;
      expect((await store.load()).accounts[0].name, '现金');

      final second = original.copyWith(
        accounts: [
          original.accounts[0].copyWith(name: '第二次保存'),
          original.accounts[1],
        ],
      );
      final saves = [store.save(original), store.save(second)];
      final queuedLoad = store.load();
      await Future.wait(saves);
      expect((await queuedLoad).toJson(), second.toJson());
    },
  );

  test(
      'corrupt payload is reported and never silently replaced with an empty ledger',
      () async {
    final store = openStore();
    await store.save(original);
    final control = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    try {
      await control.update(
          'finance_entries',
          {
            'payload': '{broken',
          },
          where: 'id = ?',
          whereArgs: ['buy-fund']);
      await expectLater(store.load(), throwsA(isA<LedgerStorageException>()));
      final rows = await control.query('finance_entries');
      expect(rows.single['payload'], '{broken');
    } finally {
      await control.close();
    }
  });
}
