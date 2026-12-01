import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/file_transfer.dart';
import 'package:zxc4finance/inventory.dart';
import 'package:zxc4finance/storage.dart';

void main() {
  setUpAll(sqfliteFfiInit);
  late Directory root;
  late String path;
  late LedgerStore store;
  late LedgerController c;
  final day = DateTime(2026, 6, 10), today = DateTime(2026, 6, 20);
  late DateTime clock;
  LedgerStore open([String? target]) => LedgerStore(
      databasePath: target ?? path,
      factory: databaseFactoryFfi,
      now: () => clock);
  Future<Database> db() => databaseFactoryFfi.openDatabase(path,
      options: OpenDatabaseOptions(singleInstance: false));
  setUp(() async {
    clock = today;
    root = await Directory.systemTemp.createTemp('recorder-inventory-');
    path = '${root.path}/recorder.sqlite';
    store = open();
    c = LedgerController(store);
    await c.load();
    final first = DateTime(2026, 1, 1);
    await c.update((_) => LedgerData(accounts: [
          Account(
              id: 'cash',
              name: '现金',
              openingBalanceCents: 10000,
              openingDate: first,
              classHistory: [AccountPolicy(first, AssetClass.cash)])
        ]));
  });
  tearDown(() async {
    c.dispose();
    await store.close();
    await root.delete(recursive: true);
  });
  Future<int> revision(Database db) async =>
      (await db.query('finance_state')).single['revision'] as int;
  Future<InventorySession> balanced(InventorySession session, {DateTime? on}) =>
      c.saveInventoryDraft(
          session,
          session.draft.copyWith(actualCents: {
            'cash': 9000
          }, entries: [
            LedgerEntry(
                id: 'spent',
                accountId: 'cash',
                kind: EntryKind.expense,
                amountCents: 1000,
                category: '其他',
                date: on ?? day)
          ], stage: 2));

  test(
      'existing schema 3 upgrades without changing financial data or observations; empty v8 still restores',
      () async {
    final before = await store.exportBackup();
    final parsed = readFinanceRestore(before);
    expect(
        jsonDecode(encodeFinanceBackup(parsed.data,
            observations: parsed.observations))['version'],
        8);
    c.dispose();
    await store.close();
    final raw = await db();
    await raw.execute('DROP TABLE inventory_chunks');
    await raw.execute('DROP TABLE inventory_documents');
    await raw.execute('DROP TABLE inventory_generation');
    await raw.execute('DROP TABLE inventory_goal_details');
    await raw.execute('DROP TABLE inventory_goal_versions');
    await raw.execute('ALTER TABLE finance_state DROP COLUMN financial_plans');
    await raw.setVersion(3);
    await raw.close();
    store = open();
    c = LedgerController(store);
    await c.load();
    expect(c.error, isNull);
    expect(await store.exportBackup(), before);
    expect(await c.inventoryGoalsAt(day), isNull);
    expect(await c.inventoryGoalsAt(today), isEmpty);
    final check = await db();
    expect(await check.getVersion(), 5);
    await check.close();
    expect(await c.loadInventoryDraft(), isNull);
    expect(await c.inventoryHistory(), isEmpty);
  });

  test(
      'draft CAS survives reopen, rejects stale save and discard, and never updates finance revision',
      () async {
    final check = await db();
    final base = await revision(check);
    final first = await c.startInventory(day);
    final second = await c.startInventory(today);
    expect(second.token, first.token);
    final held = await balanced(first);
    await expectLater(
        c.saveInventoryDraft(second, second.draft.copyWith(stage: 1)),
        throwsA(isA<InventoryDraftConflict>()));
    await expectLater(c.discardInventoryDraft(second),
        throwsA(isA<InventoryDraftConflict>()));
    expect(await revision(check), base);
    expect(c.data.entries, isEmpty);
    c.dispose();
    await store.close();
    store = open();
    c = LedgerController(store);
    await c.load();
    final reopened = (await c.loadInventoryDraft())!;
    expect(reopened.token, held.token);
    expect(reopened.draft.entries.single.id, 'spent');
    await c.discardInventoryDraft(reopened);
    final newDraft = await c.startInventory(day);
    expect(newDraft.draft.id, isNot(first.draft.id));
    await expectLater(c.saveInventoryDraft(held, held.draft),
        throwsA(isA<InventoryDraftConflict>()));
    expect(await revision(check), base);
    await check.close();
  });

  test(
      'an interrupted submission rolls back postings, snapshots, receipt and draft deletion; replay is idempotent',
      () async {
    final pending = await balanced(await c.startInventory(day));
    final raw = await db();
    final before = await revision(raw);
    await raw.execute(
        "CREATE TRIGGER abort_inventory BEFORE DELETE ON inventory_documents WHEN OLD.kind='draft' BEGIN SELECT RAISE(ABORT,'disk full'); END");
    await expectLater(c.submitInventory(pending), throwsA(anything));
    expect(c.data.entries, isEmpty);
    expect(await revision(raw), before);
    expect(await c.inventoryHistory(), isEmpty);
    expect((await c.loadInventoryDraft())!.token, pending.token);
    expect(
        await raw
            .rawQuery("SELECT * FROM asset_snapshots WHERE as_of='2026-06-10'"),
        isEmpty);
    await raw.execute('DROP TRIGGER abort_inventory');
    final both = await Future.wait(
        [c.submitInventory(pending), c.submitInventory(pending)]);
    final result = both.first;
    expect(both.last.toJson(), result.toJson());
    expect(result.id, pending.draft.id);
    expect(result.complete, isTrue);
    expect((await c.inventoryHistory()).length, 1);
    expect(c.data.entries.length, 1);
    expect(await revision(raw), before + 1);
    expect(await c.loadInventoryDraft(), isNull);
    expect(
        (await raw.rawQuery(
                "SELECT * FROM asset_snapshots WHERE series='statement' AND as_of='2026-06-10'"))
            .single['spendable'],
        9000);
    final replay = await c.submitInventory(pending);
    expect(replay.toJson(), result.toJson());
    expect(await revision(raw), before + 1);
    c.dispose();
    await store.close();
    store = open();
    c = LedgerController(store);
    await c.load();
    expect((await c.submitInventory(pending)).toJson(), result.toJson());
    final backdated = c.data.entries.single.copyWith(amountCents: 500);
    await c.update((data) => data.copyWith(entries: [backdated]));
    expect((await c.inventoryReport(result.id))!.toJson(), result.toJson());
    expect(
        (await raw.rawQuery(
                "SELECT * FROM asset_snapshots WHERE series='statement' AND as_of='2026-06-10'"))
            .single['spendable'],
        9500);
    await raw.close();
  });

  test(
      'external financial changes force fresh reconciliation; future and duplicate dates never overwrite history',
      () async {
    final pending = await balanced(await c.startInventory(day));
    final other = open();
    final external = await other.load();
    await other.save(external
        .copyWith(accounts: [external.accounts.first.copyWith(name: '更名')]));
    await other.close();
    await expectLater(
        c.submitInventory(pending), throwsA(isA<InventoryLedgerConflict>()));
    final rebased = await c.rebaseInventoryDraft(pending);
    expect(rebased.draft.actualCents, isEmpty);
    expect(rebased.draft.entries, isEmpty);
    expect(c.data.accounts.single.name, '更名');
    final first = await c.submitInventory(await balanced(rebased));
    var second = await c.startInventory(day);
    second = await c.saveInventoryDraft(
        second, second.draft.copyWith(actualCents: {'cash': 9000}));
    await expectLater(c.submitInventory(second), throwsA(isA<StateError>()));
    expect((await c.inventoryHistory()).single.id, first.id);
    await expectLater(
        c.changeInventoryDate(second, DateTime(2026, 7)), throwsA(anything));
    second = await c.changeInventoryDate(second, today);
    expect(second.draft.previousId, first.id);
    expect(second.draft.actualCents, isEmpty);
    final complete = await c.submitInventory(await c.saveInventoryDraft(
        second, second.draft.copyWith(actualCents: {'cash': 9000})));
    expect(complete.previousId, first.id);
    expect((await c.previousInventory(today))!.id, first.id);
    expect(await c.previousInventory(day), isNull);
    expect((await c.inventoryHistory(limit: 1, offset: 1)).single.id, first.id);
  });

  test(
      'v9 restores immutable receipts, observation history and a resumable draft; changing database generation invalidates stale clients',
      () async {
    final original = readFinanceRestore(await store.exportBackup());
    final old =
        encodeFinanceBackup(original.data, observations: original.observations);
    final used = await balanced(await c.startInventory(day));
    final report = await c.submitInventory(used);
    var draft = await c.startInventory(today);
    draft = await c.saveInventoryDraft(
        draft, draft.draft.copyWith(actualCents: {'cash': 9000}, stage: 1));
    final source = await store.exportBackup();
    final import = readFinanceRestore(source);
    expect(jsonDecode(source)['version'], 9);
    expect(import.legacy, isFalse);
    expect(import.observations, isNotEmpty);
    expect(import.inventory.reports.single.id, report.id);
    expect(import.inventory.draft!.toJson(), draft.draft.toJson());
    await c.update((_) => import.data,
        restoredObservations: import.observations,
        restoredInventory: import.inventory);
    expect(await store.exportBackup(), source);
    final resumed = (await c.loadInventoryDraft())!;
    expect(resumed.token, isNot(draft.token));
    await expectLater(
        c.submitInventory(used), throwsA(isA<InventoryDraftConflict>()));
    await expectLater(c.saveInventoryDraft(draft, draft.draft),
        throwsA(isA<InventoryDraftConflict>()));
    final v8 = readFinanceRestore(old);
    await c.update((_) => v8.data, restoredObservations: v8.observations);
    expect(await c.inventoryHistory(), isEmpty);
    expect(await c.loadInventoryDraft(), isNull);
    final after = readFinanceRestore(await store.exportBackup());
    expect(
        encodeFinanceBackup(after.data, observations: after.observations), old);
    expect(await c.inventoryGoalsAt(day), isNull);
    await expectLater(c.saveInventoryDraft(resumed, resumed.draft),
        throwsA(isA<InventoryDraftConflict>()));
    final malformed = jsonDecode(source) as Map;
    final docs = malformed['inventory']['reports'] as List;
    docs.add(docs.first);
    expect(
        () => readFinanceRestore(jsonEncode(malformed)), throwsFormatException);
  });

  test(
      'backing up a financially stale draft preserves its needs-review flag on another device',
      () async {
    final draft = await balanced(await c.startInventory(day));
    await c.update((data) =>
        data.copyWith(accounts: [data.accounts.first.copyWith(name: '钱包')]));
    final backup = readFinanceRestore(await store.exportBackup());
    expect(backup.inventory.draftNeedsReview, isTrue);
    final target = open('${root.path}/device.sqlite');
    try {
      await target.load();
      await target.replaceFromInventoryBackup(
          backup.data, backup.observations, backup.inventory);
      final other = (await target.loadInventoryDraft())!;
      expect(other.draft.id, draft.draft.id);
      await expectLater(target.submitInventory(other),
          throwsA(isA<InventoryLedgerConflict>()));
      final rebased = await target.editInventory(day, refresh: other);
      expect(rebased.session.draft.actualCents, isEmpty);
      expect((await target.inventoryHistory()), isEmpty);
    } finally {
      await target.close();
    }
  });

  test(
      'two connections racing to save choose one draft; racing to submit charges once',
      () async {
    final other = open();
    try {
      await other.load();
      final created = await c.startInventory(day);
      final observed = (await other.loadInventoryDraft())!;
      Future<Object> capture(Future<InventorySession> operation) async {
        try {
          return await operation;
        } catch (e) {
          return e;
        }
      }

      final saves = await Future.wait([
        capture(store.saveInventoryDraft(
            created, created.draft.copyWith(stage: 1))),
        capture(other.saveInventoryDraft(
            observed, observed.draft.copyWith(stage: 2))),
      ]);
      expect(saves.whereType<InventorySession>(), hasLength(1));
      expect(saves.whereType<InventoryDraftConflict>(), hasLength(1),
          reason: saves.toString());
      final session =
          await balanced(saves.whereType<InventorySession>().single);
      final results = await Future.wait(
          [store.submitInventory(session), other.submitInventory(session)]);
      expect(results.last.report.toJson(), results.first.report.toJson());
      expect((await store.load()).entries, hasLength(1));
      expect((await other.inventoryHistory()), hasLength(1));
    } finally {
      await other.close();
    }
  });

  test(
      'a late inventory creates its own report and preserves earlier published comparisons',
      () async {
    Future<InventoryReport> reconcile(DateTime date) async {
      final s = await c.startInventory(date);
      return c.submitInventory(await c.saveInventoryDraft(
          s, s.draft.copyWith(actualCents: {'cash': 10000})));
    }

    final early = await reconcile(DateTime(2026, 6, 2));
    final late = await reconcile(today);
    final published = late.toJson();
    final middle = await reconcile(day);
    expect(middle.previousId, early.id);
    expect((await c.previousInventory(today))!.id, middle.id);
    expect((await c.inventoryReport(late.id))!.toJson(), published);
    expect((await c.inventoryReport(late.id))!.previousId, early.id);
    final restored = readFinanceRestore(await store.exportBackup());
    expect(restored.inventory.reports, hasLength(3));
  });

  test(
      'failed database replacement preserves the previous draft token, ledger and immutable history',
      () async {
    final empty = readFinanceRestore(await store.exportBackup());
    await c.submitInventory(await balanced(await c.startInventory(day)));
    final held = await c.startInventory(today);
    final source = await store.exportBackup();
    final raw = await db();
    try {
      await raw.execute(
          "CREATE TRIGGER abort_restore BEFORE UPDATE ON finance_state BEGIN SELECT RAISE(ABORT,'failed write'); END");
      await expectLater(
          c.update((_) => empty.data, restoredObservations: empty.observations),
          throwsA(anything));
      expect(await store.exportBackup(), source);
      expect((await c.loadInventoryDraft())!.token, held.token);
      expect(c.data.entries.single.id, 'spent');
    } finally {
      await raw.close();
    }
  });

  test(
      'historical goal configuration is dated at observation and survives whole-backup replacement',
      () async {
    SavingsGoal goal(String name, int amount) => SavingsGoal(
        id: 'g',
        name: name,
        accountId: 'cash',
        targetCents: 60000,
        reservedCents: amount);
    final first = DateTime(2026, 6, 21),
        next = DateTime(2026, 6, 23),
        removed = DateTime(2026, 6, 24);
    final v8 = encodeFinanceBackup(c.data);
    clock = first;
    await c.update((d) => d.copyWith(goals: [goal('第一版', 1000)]));
    await c.update((d) => d.copyWith(goals: [goal('当日最终', 1234)]));
    clock = DateTime(2026, 6, 22);
    await c.update(
        (d) => d.copyWith(accounts: [d.accounts.single.copyWith(name: '零钱')]));
    clock = next;
    await c.update((d) => d.copyWith(goals: [goal('新版', 8000)]));
    clock = removed;
    await c.update((d) => d.copyWith(goals: []));
    expect(await c.inventoryGoalsAt(day), isNull);
    expect(await c.inventoryGoalsAt(today), isEmpty);
    expect((await c.inventoryGoalsAt(first))!.single.name, '当日最终');
    expect(
        (await c.inventoryGoalsAt(DateTime(2026, 6, 22)))!.single.reservedCents,
        1234);
    expect((await c.inventoryGoalsAt(next))!.single.reservedCents, 8000);
    expect(await c.inventoryGoalsAt(removed), isEmpty);
    final pending = await c.startInventory(first);
    final done = await c.submitInventory(await c.saveInventoryDraft(
        pending, pending.draft.copyWith(actualCents: {'cash': 10000})));
    expect(done.goalsAvailable, isTrue);
    expect(done.goals.single.name, '当日最终');
    expect(done.goals.single.reservedCents, 1234);
    final backup = await store.exportBackup(),
        restored = readFinanceRestore(backup);
    expect(restored.inventory.goalVersions.map((v) => v.date),
        [today, first, next, removed]);
    await c
        .update((_) => readFinanceRestore(v8).data, restoredObservations: []);
    expect(await c.inventoryGoalsAt(first), isNull);
    await c.update((_) => restored.data,
        restoredObservations: restored.observations,
        restoredInventory: restored.inventory);
    expect(await store.exportBackup(), backup);
    expect((await c.inventoryGoalsAt(first))!.single.reservedCents, 1234);
    final tampered = jsonDecode(backup) as Map;
    final versions = tampered['inventory']['goalVersions'] as List;
    versions.last['goals'] = versions[1]['goals'];
    expect(
        () => readFinanceRestore(jsonEncode(tampered)), throwsFormatException);
    final empty = open('${root.path}/empty.sqlite');
    try {
      await empty.load();
      expect(jsonDecode(await empty.exportBackup())['version'], 8);
    } finally {
      await empty.close();
    }
  });
}
