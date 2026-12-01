import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/appearance.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/recorder_theme.dart';
import 'package:zxc4finance/screens/assets_dashboard.dart';
import 'package:zxc4finance/screens/financial_analysis.dart';
import 'package:zxc4finance/screens/financial_plan.dart';
import 'package:zxc4finance/storage.dart';

class _PlanStore extends LedgerStore {
  LedgerData? saved;

  @override
  Future<void> save(LedgerData data) async {
    saved = data;
  }
}

void main() {
  testWidgets('assets plan opens, validates and saves on a narrow dark layout',
      (tester) async {
    final now = dateOnly(DateTime.now());
    final before =
        FinancialPlanSettings(year: now.year - 1, annualTargetCents: 100);
    final original = LedgerData(
      accounts: [
        Account(
          id: 'cash',
          name: '日常账户',
          openingBalanceCents: 100000,
          openingDate: DateTime(now.year, 1),
          classHistory: [AccountPolicy(DateTime(now.year, 1), AssetClass.cash)],
        ),
        Account(
          id: 'housing',
          name: '公积金',
          openingBalanceCents: 600000,
          openingDate: DateTime(now.year, 1),
          classHistory: [
            AccountPolicy(DateTime(now.year, 1), AssetClass.housingFund),
          ],
        ),
      ],
      entries: [
        LedgerEntry(
          id: 'income',
          kind: EntryKind.income,
          amountCents: 500000,
          accountId: 'cash',
          category: '工资',
          date: now,
        ),
        LedgerEntry(
          id: 'expense',
          kind: EntryKind.expense,
          amountCents: 140000,
          accountId: 'cash',
          category: '居住',
          date: now,
        ),
      ],
      financialPlans: {before.year: before},
    );
    final store = _PlanStore();
    final controller = LedgerController(store)
      ..loading = false
      ..data = original;
    addTearDown(controller.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> show(Widget Function() page) async {
      await tester.pumpWidget(MaterialApp(
        theme: recorderTheme(RecorderPalette.forest, Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(
          body: AnimatedBuilder(
              animation: controller, builder: (_, __) => page()),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await show(
        () => AssetsDashboard(controller: controller, onAccounts: () {}));
    expect(find.text('年度储蓄计划'), findsOneWidget);
    expect(find.text('本月消费预算'), findsOneWidget);
    expect(find.text('尚未设置'), findsOneWidget);
    final overview = find.byKey(const ValueKey('financial-plan-overview'));
    await tester.tap(overview);
    await tester.pumpAndSettle();

    Finder field(String label) => find.byWidgetPredicate((widget) =>
        widget is TextField && widget.decoration?.labelText == label);
    final annual = field('年度储蓄目标（可选）');
    final fixed = field('固定月储蓄额（可选）');
    final income = field('预计月收入（可选）');
    await tester.enterText(annual, '24000.001');
    await tester.ensureVisible(find.text('保存计划'));
    await tester.tap(find.text('保存计划'));
    await tester.pumpAndSettle();
    expect(find.text('请输入非负金额，最多两位小数'), findsOneWidget);
    expect(store.saved, isNull);
    await tester.enterText(annual, '24000');
    await tester.enterText(fixed, '2000');
    await tester.enterText(income, '6000');
    await tester.ensureVisible(find.text('保存计划'));
    await tester.tap(find.text('保存计划'));
    await tester.pumpAndSettle();

    expect(store.saved?.financialPlans[now.year]?.annualTargetCents, 2400000);
    expect(store.saved?.financialPlans[now.year]?.fixedMonthlySavingsCents,
        200000);
    expect(store.saved?.financialPlans[now.year]?.expectedMonthlyIncomeCents,
        600000);
    expect(store.saved?.financialPlans[before.year], before);
    expect(store.saved?.entries, original.entries);
    expect(store.saved?.accounts, original.accounts);
    expect(find.text('本月预计剩余预算'), findsOneWidget);
    expect(find.text('¥2,\u200b600.00'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byWidgetPredicate((widget) =>
                widget is LinearProgressIndicator &&
                widget.semanticsLabel == '年度储蓄进度'),
          )
          .value,
      .15,
    );

    await tester.tap(overview);
    await tester.pumpAndSettle();
    expect(find.text('距年度目标 ¥20,400.00'), findsOneWidget);
    expect(find.text('本月实际净储蓄 ¥3,600.00'), findsOneWidget);
    expect(find.text('已达本月储蓄计划'), findsOneWidget);
    expect(find.text('可支配现金'), findsNothing);
    final calculation = find.text('查看计算口径');
    await tester.ensureVisible(calculation);
    await tester.tap(calculation);
    await tester.pumpAndSettle();
    expect(find.text('实际与计划差额'), findsOneWidget);
    await tester.ensureVisible(find.text('可支配现金'));
    expect(find.text('已用消费额度'), findsOneWidget);
    expect(find.text('可支配现金'), findsOneWidget);
    await tester.ensureVisible(find.text('调整计划'));
    await tester.tap(find.text('调整计划'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(fixed).controller!.text, '2000.00');
    final assetsBasis = find.text('年底净资产');
    await tester.ensureVisible(assetsBasis);
    await tester.tap(assetsBasis);
    await tester.pumpAndSettle();
    final assetsTarget = field('年底净资产目标（可选）');
    expect(tester.widget<TextField>(assetsTarget).controller!.text, '24000.00');
    await tester.ensureVisible(find.text('保存计划'));
    await tester.tap(find.text('保存计划'));
    await tester.pumpAndSettle();

    expect(store.saved?.financialPlans[now.year]?.annualTargetBasis,
        AnnualTargetBasis.netAssets);
    expect(find.text('年底净资产目标'), findsOneWidget);
    expect(find.text('年度储蓄计划'), findsNothing);
    expect(find.text('本月预计剩余预算'), findsOneWidget);
    expect(find.text('¥2,\u200b600.00'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byWidgetPredicate((widget) =>
                widget is LinearProgressIndicator &&
                widget.semanticsLabel == '年底净资产进度'),
          )
          .value,
      closeTo(10600 / 24000, .0001),
    );
    await tester.tap(overview);
    await tester.pumpAndSettle();
    expect(find.text('当前净资产（含公积金）'), findsOneWidget);
    expect(find.text('距年度目标 ¥13,400.00'), findsOneWidget);
    expect(find.text('已完成 44.2%'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await show(() => FinancialAnalysis(controller: controller, month: now));
    expect(find.text('本月计划'), findsOneWidget);
    expect(find.text('¥2,000.00'), findsOneWidget);
    expect(find.text('多 ¥1,600.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('budget disclosure explains only actual unmatched principal',
      (tester) async {
    final day = DateTime(2026, 5, 13);
    final opening = DateTime(2026);
    final controller = LedgerController(_PlanStore())
      ..loading = false
      ..data = LedgerData(
        accounts: [
          Account(
            id: 'cash',
            name: '活期',
            openingBalanceCents: 1800000,
            openingDate: opening,
            classHistory: [AccountPolicy(opening, AssetClass.cash)],
          ),
          Account(
            id: 'debt',
            name: '信用账户',
            openingBalanceCents: -360000,
            openingDate: opening,
            classHistory: [AccountPolicy(opening, AssetClass.liability)],
          ),
        ],
        entries: [
          LedgerEntry(
            id: 'salary',
            kind: EntryKind.income,
            amountCents: 1120000,
            accountId: 'cash',
            category: '工资',
            date: day,
          ),
          LedgerEntry(
            id: 'expense',
            kind: EntryKind.expense,
            amountCents: 435000,
            accountId: 'cash',
            category: '生活支出',
            date: day,
          ),
          LedgerEntry(
            id: 'principal',
            kind: EntryKind.transfer,
            financeType: FinanceType.movement,
            amountCents: 85000,
            accountId: 'cash',
            toAccountId: 'debt',
            category: '偿还借款',
            date: day,
          ),
          LedgerEntry(
            id: 'future',
            kind: EntryKind.expense,
            amountCents: 10000,
            accountId: 'cash',
            category: '未来支出',
            date: DateTime(2026, 5, 20),
          ),
        ],
        financialPlans: const {
          2026: FinancialPlanSettings(
            year: 2026,
            annualTargetCents: 3800000,
            fixedMonthlySavingsCents: 500000,
            expectedMonthlyIncomeCents: 1600000,
          ),
        },
      );
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: recorderTheme(RecorderPalette.mauve, Brightness.light),
      home: Scaffold(
        body: FinancialPlanOverview(controller: controller, today: day),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('financial-plan-overview')));
    await tester.pumpAndSettle();
    final expense = find.text('账本实际消费');
    final accountedPrincipal = find.textContaining('还款本金 ¥850.00');
    expect(find.text('本月预计剩余消费预算'), findsOneWidget);
    expect(find.text('¥5,200.00'), findsOneWidget);
    expect(expense, findsNothing);
    expect(accountedPrincipal, findsNothing);
    final calculation = find.text('查看计算口径');
    await tester.ensureVisible(calculation);
    await tester.tap(calculation);
    await tester.pumpAndSettle();
    expect(expense, findsOneWidget);
    expect(find.text('¥4,350.00'), findsOneWidget);
    expect(accountedPrincipal, findsOneWidget);
    expect(find.textContaining('＝ 已用消费额度 ¥5,200.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
