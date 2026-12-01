import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/screens/settings.dart';
import 'app_flow_test.dart' show MemoryLedgerStore, oneAccount, tapText;

class RestoreStore extends MemoryLedgerStore {
  RestoreStore(super.initial);
  List<Map<String, dynamic>> observed = [];
  @override
  Future<void> replaceFromBackup(
      LedgerData data, List<Map<String, dynamic>> observations) async {
    await save(data);
    observed = observations;
  }
}

void main() {
  final current = oneAccount.copyWith(entries: [
    LedgerEntry(
        id: 'old',
        kind: EntryKind.expense,
        amountCents: 1000,
        accountId: 'bank',
        category: '餐饮',
        note: '现有消费',
        date: DateTime(2025, 1, 11))
  ]);
  final note = LifeNote(
      id: 'legacy-note',
      body: '原随记',
      occurredAt: DateTime.utc(2025, 1, 12),
      createdAt: DateTime.utc(2025, 1, 12));
  final old = oneAccount.copyWith(notes: [
    note
  ], entries: [
    LedgerEntry(
        id: 'restored',
        kind: EntryKind.income,
        amountCents: 30000,
        accountId: 'bank',
        category: '工资',
        note: '来自旧备份',
        date: DateTime(2025, 1, 12)),
  ]);
  String legacy1() {
    final withTransfer = old.copyWith(accounts: [
      ...old.accounts,
      const Account(id: 'wallet', name: '钱包', openingBalanceCents: 0)
    ], entries: [
      ...old.entries,
      LedgerEntry(
          id: 'moved',
          kind: EntryKind.transfer,
          amountCents: 20000,
          accountId: 'bank',
          toAccountId: 'wallet',
          category: '转账',
          date: DateTime(2025, 1, 13))
    ]);
    final doc = jsonDecode(encodeBackup(withTransfer)) as Map<String, dynamic>;
    doc['version'] = 1;
    (doc['data'] as Map).remove('notes');
    return jsonEncode(doc);
  }

  Future<void> openRestore(WidgetTester tester) async {
    final button = find.text('从备份恢复');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<LedgerController> settings(
      WidgetTester tester, RestoreStore store, String source) async {
    final controller = LedgerController(store);
    await controller.load();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SettingsScreen(
                controller: controller, pickBackup: () async => source))));
    await openRestore(tester);
    return controller;
  }

  testWidgets(
      'legacy preview explains financial-only restore and cancel preserves every financial field',
      (tester) async {
    final store = RestoreStore(current);
    await settings(tester, store, encodeBackup(old));
    expect(find.textContaining('旧备份仅恢复财务记录'), findsOneWidget);
    expect(find.textContaining('1 笔账单'), findsOneWidget);
    expect(find.text('¥990.00 → ¥1,300.00'), findsOneWidget);
    await tapText(tester, '取消');
    expect(store.saveCalls, 0);
    expect(store.durable.toJson(), current.toJson());
  });
  testWidgets(
      'v1 confirmed replacement restores transfers and categories by original IDs, removing old records',
      (tester) async {
    final store = RestoreStore(current);
    final controller = await settings(tester, store, legacy1());
    expect(find.textContaining('旧备份仅恢复财务记录'), findsOneWidget);
    await tapText(tester, '替换并恢复');
    expect(store.saveCalls, 1);
    expect(controller.data.entries.first.toJson(), old.entries.single.toJson());
    expect(controller.data.accounts.map((a) => a.id), ['bank', 'wallet']);
    expect(controller.data.entries.last.id, 'moved');
    expect(controller.data.entries.last.toAccountId, 'wallet');
    expect(assetPosition(store.durable, DateTime.now()).balances,
        {'bank': 110000, 'wallet': 20000});
    expect(controller.data.notes, isEmpty);
    expect(assetPosition(store.durable, DateTime.now()).netCents, 130000);
  });
  testWidgets(
      'v2 write failure keeps old balance, cancellation remains safe and retry restores finance only',
      (tester) async {
    final store = RestoreStore(current)..saveFailure = StateError('恢复写入失败');
    final controller = await settings(tester, store, encodeBackup(old));
    await tapText(tester, '替换并恢复');
    expect(store.durable.toJson(), current.toJson());
    expect(controller.data.toJson(), current.toJson());
    expect(find.textContaining('恢复写入失败'), findsOneWidget);
    store.saveFailure = null;
    await openRestore(tester);
    await tapText(tester, '替换并恢复');
    expect(store.durable.entries.single.id, 'restored');
    expect(store.durable.notes, isEmpty);
    expect(store.durable.entries.single.note, '来自旧备份');
    expect(store.durable.accounts.single.assetClass, AssetClass.unclassified);
  });
  testWidgets(
      'modern backup preview and restore retain classification, goals and balance',
      (tester) async {
    final ep = DateTime(2025, 1, 1);
    final imported = current.copyWith(accounts: [
      current.accounts.single.copyWith(
          openingDate: ep, classHistory: [AccountPolicy(ep, AssetClass.cash)])
    ], goals: [
      const SavingsGoal(
          id: 'goal',
          name: '备用金',
          accountId: 'bank',
          targetCents: 50000,
          reservedCents: 10000)
    ]);
    final store = RestoreStore(oneAccount);
    final controller =
        await settings(tester, store, encodeFinanceBackup(imported));
    expect(find.textContaining('1 个目标'), findsOneWidget);
    expect(find.textContaining('旧备份仅恢复'), findsNothing);
    await tapText(tester, '替换并恢复');
    expect(financeFields(controller.data), financeFields(imported));
    expect(store.observed, isEmpty);
  });
  testWidgets('invalid backup never opens a confirmation or writes to disk',
      (tester) async {
    final store = RestoreStore(current);
    await settings(tester, store, '{broken');
    expect(find.text('恢复这份备份？'), findsNothing);
    expect(store.saveCalls, 0);
    expect(store.durable.toJson(), current.toJson());
  });
  testWidgets(
      'large text keeps replace and cancel reachable while many account balances scroll',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final many = LedgerData(accounts: [
      for (var i = 1; i <= 25; i++)
        Account(id: 'a$i', name: '旧账户$i', openingBalanceCents: i * 100)
    ]);
    final store = RestoreStore(current);
    await settings(tester, store, encodeBackup(many));
    final list = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(ListView));
    expect(list, findsOneWidget);
    await tester.drag(list, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('替换并恢复').hitTestable(), findsOneWidget);
    expect(find.text('取消').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tapText(tester, '取消');
    expect(store.saveCalls, 0);
    expect(store.durable.toJson(), current.toJson());
  });
}
