import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/inventory.dart';
import 'package:zxc4finance/screens/assets_dashboard.dart';
import 'package:zxc4finance/screens/inventory_report.dart';
import 'package:zxc4finance/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The reports and account data here come from the real SQLite setup below.
// Synchronous fixture reads keep Flutter's fake frame clock independent of FFI.
class _HistoryReader extends LedgerController {
  _HistoryReader(LedgerController source, this.records) : super(source.store) {
    data = source.data;
    loading = false;
  }
  final List<InventoryReport> records;
  @override
  Future<InventorySession?> loadInventoryDraft() async => null;
  @override
  Future<List<InventoryReport>> inventoryHistory(
          {int limit = 100, int offset = 0}) async =>
      records.skip(offset).take(limit).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Directory directory;
  late LedgerController controller;
  late InventoryReport report;
  _HistoryReader? reader;
  setUp(() async {
    final today = DateTime(2026, 11, 20);
    final opened = DateTime(2026, 10, 1);
    Account account(String id, String name, AssetClass kind, int yuan) =>
        Account(
          id: id,
          name: name,
          openingBalanceCents: yuan * 100,
          openingDate: opened,
          classHistory: [AccountPolicy(opened, kind)],
        );
    final accounts = [
      account('daily', '日常账户', AssetClass.cash, 10000),
      account('fund', '基金组合', AssetClass.investment, 5000),
      account('rent', '季度房租', AssetClass.prepaid, 0),
      account('loan', '借款余额', AssetClass.liability, -1000),
      for (var i = 1; i <= 6; i++)
        account('cash-$i', '备用账户 $i', AssetClass.cash, 0),
    ];
    final seed = LedgerData(accounts: accounts, baselineDate: opened);
    directory =
        await Directory.systemTemp.createTemp('recorder-inventory-history-');
    final store = LedgerStore(
        databasePath: '${directory.path}/recorder.sqlite',
        factory: databaseFactoryFfi,
        now: () => today);
    controller = LedgerController(store);
    await controller.load();
    expect(controller.error, isNull);
    await controller.update((_) => seed);
    final first = await controller.startInventory(DateTime(2026, 10, 31));
    final firstSaved = await controller.saveInventoryDraft(
        first,
        first.draft.copyWith(
          actualCents: {for (final a in accounts) a.id: a.openingBalanceCents},
          entries: [
            inventoryValuation(controller.data, first.draft, 'fund', 500000)
          ],
        ));
    await controller.submitInventory(firstSaved);
    LedgerEntry entry(
      String id,
      EntryKind kind,
      int yuan,
      DateTime date,
      String category, {
      String? to,
      FinanceType type = FinanceType.standard,
      DateTime? service,
    }) =>
        LedgerEntry(
            id: id,
            kind: kind,
            amountCents: yuan * 100,
            date: date,
            accountId: 'daily',
            toAccountId: to,
            category: category,
            financeType: type,
            prepaymentMonths: service == null ? 0 : 3,
            firstServiceMonth: service);
    final november = DateTime(2026, 11, 1);
    await controller.update((d) => d.copyWith(entries: [
          ...d.entries,
          entry('salary', EntryKind.income, 5000, november, '工资'),
          entry('prepay', EntryKind.transfer, 3000, november, '住房',
              to: 'rent', type: FinanceType.prepayment, service: november),
          entry('monthly-fund', EntryKind.transfer, 500, november, '转账',
              to: 'fund'),
        ]));
    final second = await controller.startInventory(today);
    final observed = {
      ...assetPosition(controller.data, today).balances,
      'daily': 1146500,
      'fund': 580000
    };
    final changed = second.draft.copyWith(actualCents: observed, entries: [
      entry('fare', EntryKind.expense, 35, today, '交通'),
      inventoryValuation(controller.data, second.draft, 'fund', 580000)
    ]);
    final saved = await controller.saveInventoryDraft(second, changed);
    report = await controller.submitInventory(saved);
    final m = report.metrics;
    expect([
      m.assetCents,
      m.netCents,
      m.netSavingsCents,
      m.cashNetCents,
      m.investmentCents,
      m.growthCents
    ], [
      1926500,
      1826500,
      396500,
      146500,
      30000,
      426500
    ]);
    expect(report.rows.where((r) => r.reviewed), hasLength(10));
    await controller.update((d) => d.copyWith(entries: [
          ...d.entries,
          entry('late', EntryKind.expense, 10, today, '补录'),
        ]));
    expect((await controller.inventoryReport(report.id))!.metrics.netCents,
        1826500);
    reader = _HistoryReader(controller, await controller.inventoryHistory());
  });
  tearDown(() async {
    reader?.dispose();
    controller.dispose();
    await controller.store.close();
    await directory.delete(recursive: true);
  });

  testWidgets(
      'ten-account reconciliation opens from Assets and history preserves cash, accrual and observed growth',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AssetsDashboard(controller: reader!, onAccounts: () {}))));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次盘点'), findsOneWidget);
    await tester.tap(find.text('盘点记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026-11-20'));
    await tester.pumpAndSettle();
    expect(find.byType(InventoryReportScreen), findsOneWidget);
    expect(find.text('18,265.00'), findsOneWidget);
    expect(find.text('完整盘点 · 已核对 10/10 个账户'), findsOneWidget);
    expect(find.text('+¥4,265.00'), findsOneWidget);
    expect(find.text('+¥3,965.00'), findsOneWidget);
    expect(find.text('+¥1,465.00'), findsOneWidget);
  });
}
