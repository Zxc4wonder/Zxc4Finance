import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/file_transfer.dart';
import 'package:zxc4finance/inventory.dart';
import 'package:zxc4finance/screens/accounts.dart';
import 'package:zxc4finance/screens/finance_tools.dart';
import 'package:zxc4finance/storage.dart';

class _Store extends LedgerStore {
  _Store(this.state);
  LedgerData state;
  @override
  Future<LedgerData> load() async => state;
  @override
  Future<void> save(LedgerData next) async {
    LedgerData.fromJson(next.toJson());
    state = next;
  }
}

Widget phone(Widget screen) => MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: screen);
void main() {
  testWidgets(
      'editing the total closing value counts a same-day correction once',
      (tester) async {
    final day = DateTime(2025, 5, 15);
    final fund = Account(
        id: 'fund',
        name: '基金',
        openingBalanceCents: 10000,
        openingDate: day,
        classHistory: [AccountPolicy(day, AssetClass.investment)]);
    final mark = LedgerEntry(
        id: 'mark',
        accountId: fund.id,
        category: '期末估值',
        date: day,
        kind: EntryKind.adjustment,
        financeType: FinanceType.investmentReturn,
        amountCents: 1000,
        valuationCents: 11000);
    final correction = LedgerEntry(
        id: 'correction',
        accountId: fund.id,
        category: '余额校准',
        date: day,
        kind: EntryKind.adjustment,
        amountCents: 1000,
        postValuationAdjustment: true);
    final data = LedgerData(accounts: [fund], entries: [mark, correction]);
    final inventoryMark = inventoryValuation(
        data, startInventory(data, day, today: day), fund.id, 13000);
    final store = _Store(data);
    final controller = LedgerController(store);
    await controller.load();
    await tester.binding.setSurfaceSize(const Size(480, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        phone(FinanceToolsScreen(controller: controller, entry: mark)));
    await tester.enterText(find.widgetWithText(TextField, '当日期末总市值（元）'), '130');
    await tester.ensureVisible(find.text('保存交易'));
    await tester.tap(find.text('保存交易'));
    await tester.pumpAndSettle();
    expect(assetPosition(store.state, day).netCents, 13000);
    expect(
        assetPosition(data.copyWith(entries: [inventoryMark, correction]), day)
            .netCents,
        13000);
    expect(
        store.state.entries.singleWhere((e) => e.id == correction.id).toJson(),
        correction.toJson());
  });

  testWidgets(
      'editing the memo of an imported repayment preserves its interest',
      (tester) async {
    final day = DateTime(2025, 1, 1);
    final payment = LedgerEntry(
        id: 'payment',
        accountId: 'bank',
        toAccountId: 'loan',
        category: '住房贷款还款',
        date: day,
        kind: EntryKind.transfer,
        financeType: FinanceType.movement,
        amountCents: 100000,
        extraExpenseCents: 1234);
    final data = LedgerData(accounts: [
      Account(
          id: 'bank',
          name: '现金',
          openingBalanceCents: 200000,
          openingDate: day,
          classHistory: [AccountPolicy(day, AssetClass.cash)]),
      Account(
          id: 'loan',
          name: '贷款',
          openingBalanceCents: -100000,
          openingDate: day,
          classHistory: [AccountPolicy(day, AssetClass.liability)]),
    ], entries: [
      payment
    ]);
    final store = _Store(readFinanceRestore(encodeFinanceBackup(data)).data);
    final controller = LedgerController(store);
    await controller.load();
    await tester.binding.setSurfaceSize(const Size(480, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(phone(FinanceToolsScreen(
        controller: controller, entry: controller.data.entries.single)));
    await tester.enterText(find.widgetWithText(TextField, '备注（选填）'), '已核对');
    await tester.ensureVisible(find.text('保存交易'));
    await tester.tap(find.text('保存交易'));
    await tester.pumpAndSettle();
    expect(store.state.entries.single.toJson(),
        payment.copyWith(note: '已核对').toJson());
    expect(assetPosition(store.state, day).netCents, 98766);
  });

  testWidgets(
      'refund editor updates linked original and records negative consumption',
      (tester) async {
    final today = dateOnly(DateTime.now());
    final bank = Account(
        id: 'Bank',
        name: '现金',
        openingBalanceCents: 50000,
        openingDate: today,
        classHistory: [AccountPolicy(today, AssetClass.cash)]);
    final spent = LedgerEntry(
        id: 'paid',
        kind: EntryKind.expense,
        amountCents: 4000,
        accountId: bank.id,
        category: '餐饮',
        date: today);
    final refund = LedgerEntry(
        id: 'refund',
        kind: EntryKind.income,
        amountCents: 1000,
        accountId: bank.id,
        category: '退款',
        date: today,
        refundOf: spent.id);
    final store =
        _Store(LedgerData(accounts: [bank], entries: [spent, refund]));
    final controller = LedgerController(store);
    await controller.load();
    await tester.binding.setSurfaceSize(const Size(450, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        phone(FinanceToolsScreen(controller: controller, entry: refund)));
    await tester.pumpAndSettle();
    expect(find.text('原消费或预付交易'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '25');
    await tester.ensureVisible(find.text('保存交易'));
    await tester.tap(find.text('保存交易'));
    await tester.pumpAndSettle();
    expect(store.state.entries.last.refundOf, 'paid');
    expect(store.state.entries.last.amountCents, 2500);
    expect(financeMonth(store.state, today).consumptionCents, 1500);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'receivables carry counterparty and due date through account editor',
      (tester) async {
    final day = dateOnly(DateTime.now());
    final receivable = Account(
        id: 'r',
        name: '垫付',
        openingBalanceCents: 50000,
        openingDate: day,
        classHistory: [AccountPolicy(day, AssetClass.receivable)],
        counterparty: '原对方',
        dueDate: day);
    final store = _Store(LedgerData(accounts: [receivable]));
    final controller = LedgerController(store);
    await controller.load();
    await tester.binding.setSurfaceSize(const Size(450, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        phone(AccountEditor(controller: controller, account: receivable)));
    await tester.enterText(
        find.widgetWithText(TextFormField, '往来对方（选填）'), '合租室友');
    await tester.ensureVisible(find.text('保存账户'));
    await tester.tap(find.text('保存账户'));
    await tester.pumpAndSettle();
    expect(store.state.accounts.single.counterparty, '合租室友');
    expect(store.state.accounts.single.dueDate, day);
    expect(store.state.entries, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
