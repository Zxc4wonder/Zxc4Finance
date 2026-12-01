import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/finance_widgets.dart';
import 'package:zxc4finance/screens/assets_dashboard.dart';
import 'package:zxc4finance/screens/financial_analysis.dart';
import 'package:zxc4finance/screens/ledger.dart';
import 'package:zxc4finance/storage.dart';

class SnapshotStore extends LedgerStore {
  @override
  Future<List<Map<String, Object?>>> snapshotHistory({int limit = 120}) async =>
      [
        for (final version in ['observation', 'statement'])
          {
            'as_of': '2025-10-31',
            'series': version,
            'revision': version == 'observation' ? 3 : 5,
            'policy_version': 1,
            'assets': version == 'observation' ? 90000 : 95000,
            'debts': 20000,
            'unclassified': 0,
            'spendable': 50000,
          }
      ];
}

void main() {
  testWidgets(
      'navigate class breakdown, filter ledger, and trace October consumption without editing data',
      (tester) async {
    final start = DateTime(2025, 1, 1);
    final data = LedgerData(accounts: [
      Account(
          id: 'bank',
          name: '银行卡',
          openingBalanceCents: 100000,
          openingDate: start,
          classHistory: [AccountPolicy(start, AssetClass.cash)]),
      Account(
          id: 'deposit',
          name: '租房押金',
          openingBalanceCents: 0,
          openingDate: start,
          classHistory: [AccountPolicy(start, AssetClass.deposit)]),
    ], entries: [
      LedgerEntry(
          id: 'transfer',
          kind: EntryKind.transfer,
          amountCents: 20000,
          accountId: 'bank',
          toAccountId: 'deposit',
          category: '转账',
          note: '押金付款',
          date: DateTime(2025, 10, 3)),
      LedgerEntry(
          id: 'meal',
          kind: EntryKind.expense,
          amountCents: 3000,
          accountId: 'bank',
          category: '餐饮',
          note: '工作午餐',
          date: DateTime(2025, 10, 4)),
    ]);
    final controller = LedgerController(LedgerStore())
      ..loading = false
      ..data = data;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<void> show(Widget w) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: w)));
      await tester.pumpAndSettle();
    }

    await show(AssetsDashboard(controller: controller, onAccounts: () {}));
    await tester.tap(find.text('可退押金'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, '租房押金'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, '租房押金'));
    await tester.pumpAndSettle();
    expect(find.text('押金付款'), findsOneWidget);
    expect(find.text('期初余额'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await show(LedgerScreen(
        controller: controller,
        month: DateTime(2025, 10),
        onAccounts: () {},
        onEdit: (e) {},
        onAdd: () {}));
    await tester.tap(find.byTooltip('筛选账单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ledger-filter-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('租房押金').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ledger-filter-category')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('转账').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看账单'));
    await tester.pumpAndSettle();
    expect(find.text('押金付款'), findsOneWidget);
    expect(find.text('工作午餐'), findsNothing);
    expect(find.widgetWithText(InputChip, '租房押金 · 转账'), findsOneWidget);
    await tester.tap(find.byTooltip('筛选账单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看账单'));
    await tester.pumpAndSettle();
    expect(find.text('工作午餐'), findsOneWidget);
    await tester.tap(find.byTooltip('搜索账单'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '租房押金');
    await tester.pumpAndSettle();
    expect(find.text('押金付款'), findsOneWidget);
    expect(find.text('工作午餐'), findsNothing);
    LedgerEntry? selected;
    await show(FinancialAnalysis(
        controller: controller,
        month: DateTime(2025, 10),
        onEdit: (e) => selected = e));
    expect(find.text('−¥30.00'), findsOneWidget);
    await tester.tap(find.byTooltip('查看分类金额'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '餐饮'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '工作午餐'));
    await tester.pumpAndSettle();
    expect(selected?.id, 'meal');
    DateTime? chosen;
    await show(FinanceMonthButton(
        month: DateTime(2025, 10), onChanged: (m) => chosen = m));
    await tester.tap(find.byType(FinanceMonthButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('8 月'));
    await tester.pumpAndSettle();
    expect(chosen, DateTime(2025, 8));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'saved end-of-month observations stay distinguishable from recomputed statements',
      (tester) async {
    final controller = LedgerController(SnapshotStore())..loading = false;
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AssetsDashboard(controller: controller, onAccounts: () {}))));
    await tester.tap(find.byTooltip('查看资产历史快照'));
    await tester.pumpAndSettle();
    expect(find.textContaining('当时观测'), findsOneWidget);
    expect(find.textContaining('当前修订'), findsOneWidget);
    expect(find.text('净资产 ¥700.00'), findsOneWidget);
    expect(find.text('净资产 ¥750.00'), findsOneWidget);
    await tester.tap(find.textContaining('当前修订'));
    await tester.pumpAndSettle();
    expect(find.text('账本修订 5 · 统计口径 v1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
