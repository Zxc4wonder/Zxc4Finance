import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/app.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/storage.dart';

class MemoryLedgerStore extends LedgerStore {
  MemoryLedgerStore([this.durable = const LedgerData()]);

  LedgerData durable;
  Completer<LedgerData>? loadGate;
  Completer<void>? saveGate;
  Object? saveFailure;
  int saveCalls = 0;
  int closeCalls = 0;
  @override
  Future<LedgerData> load() async =>
      loadGate == null ? durable : await loadGate!.future;

  @override
  Future<void> save(LedgerData data) async {
    saveCalls++;
    final snapshot = encodeFinanceBackup(data);
    if (saveGate != null) await saveGate!.future;
    if (saveFailure != null) throw saveFailure!;
    durable = decodeFinanceFile(snapshot);
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

const oneAccount = LedgerData(accounts: [
  Account(id: 'bank', name: '银行卡', openingBalanceCents: 100000),
]);

Finder field(String label) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label);

Future<void> phoneApp(WidgetTester tester, MemoryLedgerStore store) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RecorderApp(store: store));
  await tester.pumpAndSettle();
}

Future<void> tapText(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.pump();
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> openTab(WidgetTester tester, String name) async {
  await tester.tap(find.descendant(
      of: find.byType(NavigationBar), matching: find.text(name)));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'phone flow: empty ledger, first account, expense, second account and transfer',
      (tester) async {
    final store = MemoryLedgerStore();
    await phoneApp(tester, store);
    expect(find.text('添加第一个账户'), findsOneWidget);
    expect(find.bySemanticsLabel('暂无账户余额'), findsOneWidget);

    // The primary action guides the user through the required first account,
    // then continues directly into the entry form.
    await openTab(tester, '账本');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(field('账户名称'), '银行卡');
    await tester.enterText(field('初始余额'), '1000.00');
    await tapText(tester, '保存账户');
    expect(store.durable.accounts.single.name, '银行卡');
    expect(totalAssets(store.durable), 100000);
    expect(field('金额'), findsOneWidget);

    // AccountEditor returns before the following EntryEditor has keyboard focus.
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tester.enterText(field('金额'), '19.99');
    await tester.pump();
    expect(tester.widget<TextField>(field('金额')).controller!.text, '19.99',
        reason: '输入金额后应当立即写入当前编辑器');
    await tester.enterText(field('备注（选填）'), '午饭');
    await tester.pump();
    expect(tester.widget<TextField>(field('金额')).controller!.text, '19.99');
    expect(tester.widget<TextField>(field('备注（选填）')).controller!.text, '午饭');
    await tapText(tester, '保存账单');
    expect(store.durable.entries, hasLength(1));
    expect(store.durable.entries.single.amountCents, 1999);
    expect(store.durable.entries.single.note, '午饭');
    expect(totalAssets(store.durable), 98001);
    expect(find.text('¥19.99'), findsWidgets);
    await openTab(tester, '资产');
    expect(find.bySemanticsLabel('净资产 ¥980.01'), findsOneWidget);

    await tapText(tester, '管理');
    await tapText(tester, '添加账户');
    await tester.enterText(field('账户名称'), '基金');
    await tester.enterText(field('初始余额'), '200.00');
    await tapText(tester, '保存账户');
    expect(store.durable.accounts.length, 2);
    expect(totalAssets(store.durable), 118001);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await openTab(tester, '账本');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tapText(tester, '转账');
    await tester.enterText(field('金额'), '100.00');
    await tapText(tester, '保存账单');
    final bank = store.durable.accounts.first;
    final fund = store.durable.accounts.last;
    expect(store.durable.entries.last.kind, EntryKind.transfer);
    expect(accountBalance(store.durable, bank.id), 88001);
    expect(accountBalance(store.durable, fund.id), 30000);
    expect(totalAssets(store.durable), 118001);
    expect(financeMonth(store.durable, DateTime.now()).consumptionCents, 1999);
    expect(find.bySemanticsLabel(RegExp('转账金额')), findsWidgets);
    expect(find.text('100.00'), findsWidgets);
    await openTab(tester, '资产');
    expect(find.bySemanticsLabel('净资产 ¥1,180.01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'expense save failure preserves the ledger and retry saves exactly once',
      (tester) async {
    final store = MemoryLedgerStore(oneAccount);
    await phoneApp(tester, store);
    await openTab(tester, '账本');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(field('金额'), '12.50');
    store.saveFailure =
        LedgerStorageException('模拟写入失败', StateError('disk full'));
    await tapText(tester, '保存账单');
    expect(find.textContaining('模拟写入失败'), findsOneWidget);
    expect(field('金额'), findsOneWidget);
    expect(store.durable.toJson(), oneAccount.toJson());
    expect(store.durable.entries, isEmpty);

    store.saveFailure = null;
    await tapText(tester, '保存账单');
    expect(store.durable.entries.length, 1);
    expect(store.durable.entries.single.amountCents, 1250);
    expect(totalAssets(store.durable), 98750);
    expect(find.text('¥12.50'), findsWidgets);
    await openTab(tester, '资产');
    expect(find.bySemanticsLabel('净资产 ¥987.50'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'account balance calibration failure is recoverable and correction stays out of reports',
      (tester) async {
    final store = MemoryLedgerStore(oneAccount);
    await phoneApp(tester, store);
    await tapText(tester, '管理');
    await tapText(tester, '银行卡');
    await tester.enterText(field('账户名称'), '新银行卡');
    await tester.enterText(field('当前余额'), '880.55');
    store.saveFailure =
        LedgerStorageException('模拟账户保存失败', StateError('disk full'));
    await tapText(tester, '保存账户');
    expect(find.textContaining('模拟账户保存失败'), findsOneWidget);
    expect(store.durable.toJson(), oneAccount.toJson());

    store.saveFailure = null;
    await tapText(tester, '保存账户');
    expect(store.durable.accounts.single.name, '新银行卡');
    expect(store.durable.accounts.single.openingBalanceCents, 100000);
    expect(store.durable.entries.single.kind, EntryKind.adjustment);
    expect(store.durable.entries.single.amountCents, -11945);
    expect(totalAssets(store.durable), 88055);
    final report = financeMonth(store.durable, DateTime.now());
    expect(report.incomeCents, 0);
    expect(report.consumptionCents, 0);
    expect(report.cashNetCents, 0);
    expect(report.adjustmentCents, -11945);
    expect(find.text('¥880.55'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'editing the posted prepayment from its allocation keeps one source and reprices every covered month',
      (tester) async {
    final today = dateOnly(DateTime.now()),
        first = DateTime(today.year, today.month);
    final cash = Account(
        id: 'bank',
        name: '银行卡',
        openingBalanceCents: 2000000,
        openingDate: first,
        classHistory: [AccountPolicy(first, AssetClass.cash)]);
    final prepaid = Account(
        id: 'rent',
        name: '房租预付',
        openingBalanceCents: 0,
        openingDate: first,
        classHistory: [AccountPolicy(first, AssetClass.prepaid)]);
    final store = MemoryLedgerStore(LedgerData(accounts: [
      cash,
      prepaid
    ], entries: [
      LedgerEntry(
          id: 'quarter',
          date: today,
          kind: EntryKind.transfer,
          financeType: FinanceType.prepayment,
          category: '居住',
          note: '季度房租',
          accountId: 'bank',
          toAccountId: 'rent',
          amountCents: 900001,
          firstServiceMonth: first,
          prepaymentMonths: 3),
    ]));
    await phoneApp(tester, store);
    await openTab(tester, '账本');
    expect(find.text('季度房租'), findsNWidgets(2));
    expect(find.text('−3,000.00'), findsOneWidget);
    await tester.tap(find.text('−3,000.00'));
    await tester.pumpAndSettle();
    expect(find.text('财务交易'), findsOneWidget);
    await tester.enterText(field('金额（元）'), '12000.02');
    await tester.ensureVisible(field('分摊月数'));
    await tester.enterText(field('分摊月数'), '3');
    await tapText(tester, '保存交易');
    final source = store.durable.entries.single;
    expect(source.id, 'quarter');
    expect(source.financeType, FinanceType.prepayment);
    final third = DateTime(first.year, first.month + 2),
        end = DateTime(third.year, third.month + 1, 0);
    expect(
        financeMonth(store.durable, first, asOf: today).cashOutCents, 1200002);
    expect(financeMonth(store.durable, first, asOf: today).consumptionCents,
        400000);
    expect(financeMonth(store.durable, third, asOf: end).cashOutCents, 0);
    expect(
        financeMonth(store.durable, third, asOf: end).consumptionCents, 400002);
    expect(assetPosition(store.durable, end).balances['rent'], 0);
    expect(find.text('−4,000.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'partial debt repayment edits principal and interest without adding a second payment',
      (tester) async {
    final today = dateOnly(DateTime.now());
    final cash = Account(
        id: 'cash',
        name: '活期',
        openingBalanceCents: 100000,
        openingDate: today,
        classHistory: [AccountPolicy(today, AssetClass.cash)]);
    final loan = Account(
        id: 'loan',
        name: '借款',
        openingBalanceCents: -50000,
        openingDate: today,
        classHistory: [AccountPolicy(today, AssetClass.liability)]);
    final store = MemoryLedgerStore(LedgerData(accounts: [
      cash,
      loan
    ], entries: [
      LedgerEntry(
          id: 'repayment',
          date: today,
          kind: EntryKind.transfer,
          financeType: FinanceType.movement,
          category: '偿还借款',
          note: '首期还款',
          accountId: 'cash',
          toAccountId: 'loan',
          amountCents: 10000,
          extraExpenseCents: 500),
    ]));
    await phoneApp(tester, store);
    await openTab(tester, '账本');
    await tapText(tester, '首期还款');
    await tester.enterText(field('偿还本金（元）'), '150');
    await tester.enterText(field('同笔支付的利息（元，选填）'), '8');
    await tapText(tester, '保存交易');
    expect(store.durable.entries.single.id, 'repayment');
    final pos = assetPosition(store.durable, today),
        period = financeMonth(store.durable, today, asOf: today);
    expect(pos.balances['cash'], 84200);
    expect(pos.balances['loan'], -35000);
    expect(period.cashOutCents, 15800);
    expect(period.consumptionCents, 800);
    expect(period.categories['借款利息'], 800);
    expect(find.text('¥8.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'disposing the app during load does not notify or build a removed widget',
      (tester) async {
    final gate = Completer<LedgerData>();
    final store = MemoryLedgerStore()..loadGate = gate;
    await tester.pumpWidget(RecorderApp(store: store));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete(oneAccount);
    await tester.pumpAndSettle();
    expect(store.closeCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'disposing the app while an entry is saving does not notify or navigate after dispose',
      (tester) async {
    final gate = Completer<void>();
    final store = MemoryLedgerStore(oneAccount)..saveGate = gate;
    await phoneApp(tester, store);
    await openTab(tester, '账本');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(field('金额'), '20.00');
    await tester.ensureVisible(find.text('保存账单'));
    await tester.tap(find.text('保存账单'));
    await tester.pump();
    expect(find.text('正在保存…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await tester.pumpAndSettle();
    expect(store.closeCalls, 1);
    expect(store.durable.entries.length, 1);
    expect(tester.takeException(), isNull);
  });

  test(
      'controller does not replace current data until save finishes; concurrent edit is rejected',
      () async {
    final gate = Completer<void>();
    final store = MemoryLedgerStore(oneAccount)..saveGate = gate;
    final controller = LedgerController(store);
    await controller.load();
    final saving = controller.update((data) => data.copyWith(accounts: [
          data.accounts.single.copyWith(name: '新名称'),
        ]));
    expect(controller.saving, isTrue);
    expect(controller.data.accounts.single.name, '银行卡');
    await expectLater(controller.update((data) => data), throwsStateError);
    gate.complete();
    await saving;
    expect(controller.data.accounts.single.name, '新名称');
    expect(controller.saving, isFalse);
    controller.dispose();
  });

  test('controller preserves the exact previous state after store failure',
      () async {
    final store = MemoryLedgerStore(oneAccount)
      ..saveFailure = StateError('disk full');
    final controller = LedgerController(store);
    await controller.load();
    final before = controller.data;
    await expectLater(
        controller.update((data) => const LedgerData()), throwsStateError);
    expect(identical(controller.data, before), isTrue);
    expect(controller.saving, isFalse);
    controller.dispose();
  });

  test('controller load completing after dispose is silent, including failure',
      () async {
    for (final shouldFail in [false, true]) {
      final gate = Completer<LedgerData>();
      final store = MemoryLedgerStore()..loadGate = gate;
      final controller = LedgerController(store);
      var notifications = 0;
      controller.addListener(() => notifications++);
      final loading = controller.load();
      expect(notifications, 1);
      controller.dispose();
      if (shouldFail) {
        gate.completeError(StateError('read failure'));
      } else {
        gate.complete(oneAccount);
      }
      await loading;
      expect(notifications, 1);
    }
  });

  test('controller save completing after dispose is silent, including failure',
      () async {
    for (final shouldFail in [false, true]) {
      final gate = Completer<void>();
      final store = MemoryLedgerStore(oneAccount)..saveGate = gate;
      final controller = LedgerController(store);
      await controller.load();
      var notifications = 0;
      controller.addListener(() => notifications++);
      final saving = controller.update((data) => data.copyWith(accounts: [
            data.accounts.single.copyWith(name: '新名称'),
          ]));
      expect(notifications, 1);
      controller.dispose();
      if (shouldFail) {
        final expectation = expectLater(saving, throwsStateError);
        gate.completeError(StateError('write failure'));
        await expectation;
      } else {
        gate.complete();
        await saving;
      }
      expect(notifications, 1);
    }
  });
}
