import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/app.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/finance_widgets.dart';
import 'app_flow_test.dart'
    show MemoryLedgerStore, oneAccount, phoneApp, tapText, field, openTab;

void main() {
  testWidgets(
      'tab switching retains ledger month, filters and finance entry points',
      (tester) async {
    final store = MemoryLedgerStore(oneAccount);
    await phoneApp(tester, store);
    expect(find.text('资产账户'), findsOneWidget);
    await openTab(tester, '账本');
    final now = DateTime.now(), previous = DateTime(now.year, now.month - 1);
    await tester.tap(find.byType(FinanceMonthButton));
    await tester.pumpAndSettle();
    if (previous.year != now.year) {
      await tester.tap(find.byTooltip('上一年'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('${previous.month} 月')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('筛选账单'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '支出'));
    await tester.pumpAndSettle();
    await tapText(tester, '查看账单');
    await openTab(tester, '资产');
    await openTab(tester, '分析');
    expect(find.text('消费结构'), findsOneWidget);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('导出财务备份'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openTab(tester, '账本');
    final monthControl =
        tester.widget<FinanceMonthButton>(find.byType(FinanceMonthButton));
    expect(monthControl.month, previous);
    expect(find.widgetWithText(InputChip, '支出'), findsOneWidget);
    expect(find.byTooltip('记一笔'), findsOneWidget);
    await tester.tap(find.byTooltip('账本工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, '固定收支'));
    await tester.pumpAndSettle();
    expect(find.text('添加规则'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a cold start opens Assets after either Ledger or Analysis was last used',
      (tester) async {
    var store = MemoryLedgerStore(oneAccount);
    await phoneApp(tester, store);
    for (final previous in ['账本', '分析']) {
      await openTab(tester, previous);
      expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .selectedIndex,
          previous == '账本' ? 1 : 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(store.closeCalls, 1);
      store = MemoryLedgerStore(store.durable);
      await tester.pumpWidget(RecorderApp(store: store));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .selectedIndex,
          0);
      expect(find.text('资产账户'), findsOneWidget);
      expect(store.durable.toJson(), oneAccount.toJson());
    }
  });

  testWidgets(
      'wide screen uses Assets Ledger Analysis rail and keeps settings reachable',
      (tester) async {
    tester.view.physicalSize = const Size(1040, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RecorderApp(store: MemoryLedgerStore(oneAccount)));
    await tester.pumpAndSettle();
    final rail = find.byType(NavigationRail);
    expect(rail, findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 0);
    for (final name in ['资产', '账本', '分析']) {
      expect(
          find.descendant(of: rail, matching: find.text(name)), findsOneWidget);
    }
    await tester.tap(find.descendant(of: rail, matching: find.text('分析')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('从备份恢复'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'asset dashboard immediately reflects a nested account calibration',
      (tester) async {
    final store = MemoryLedgerStore(oneAccount);
    await phoneApp(tester, store);
    expect(find.bySemanticsLabel('净资产 ¥1,000.00'), findsOneWidget);
    await tapText(tester, '管理');
    await tapText(tester, '银行卡');
    await tester.enterText(field('当前余额'), '880.55');
    await tapText(tester, '保存账户');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final netAssets = find.bySemanticsLabel('净资产 ¥880.55');
    await tester.scrollUntilVisible(netAssets, -180);
    expect(netAssets, findsOneWidget);
    expect(find.bySemanticsLabel('净资产 ¥1,000.00'), findsNothing);
    expect(store.durable.entries.single.kind, EntryKind.adjustment);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed rule pause persists after leaving and reopening settings',
      (tester) async {
    final today = dateOnly(DateTime.now());
    final rule = RecurringRule(
        id: 'rent',
        name: '房租',
        kind: EntryKind.expense,
        amountCents: 10000,
        accountId: 'bank',
        category: '居住',
        unit: RepeatUnit.monthly,
        startDate: today,
        processedThrough: today);
    final store = MemoryLedgerStore(oneAccount.copyWith(rules: [rule]));
    await phoneApp(tester, store);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tapText(tester, '固定收支');
    expect(tester.widget<Switch>(find.byType(Switch)).value, true);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(store.durable.rules.single.enabled, false);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tapText(tester, '固定收支');
    expect(tester.widget<Switch>(find.byType(Switch)).value, false);
    expect(store.durable.entries, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
