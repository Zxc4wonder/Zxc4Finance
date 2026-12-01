import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/screens/recurring.dart';
import 'package:zxc4finance/screens/financial_analysis.dart';
import 'package:zxc4finance/storage.dart';

class MemoryStore extends LedgerStore {
  MemoryStore(this.snapshot);
  LedgerData snapshot;
  Completer<void>? commit;
  int writes = 0;

  @override
  Future<LedgerData> load() async => snapshot;
  @override
  Future<void> save(LedgerData data) async {
    writes++;
    if (commit != null) await commit!.future;
    snapshot = data;
  }

  @override
  Future<void> close() async {}
}

Widget phone(Widget page) => MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: child!,
      ),
      home: page,
    );

const accounts = [
  Account(id: 'bank', name: '银行卡', openingBalanceCents: 500000),
  Account(id: 'fund', name: '基金', openingBalanceCents: 0),
];

void main() {
  testWidgets(
    'today rule previews first and publishes rule plus entry only after save',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryStore(const LedgerData(accounts: accounts));
      final controller = LedgerController(store);
      await controller.load();
      await tester.pumpWidget(phone(RecurringScreen(controller: controller)));
      await tester.tap(find.text('添加规则'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), '每月房租');
      await tester.enterText(find.byType(TextFormField).at(1), '1800.50');
      await tester.scrollUntilVisible(
        find.text('保存规则'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('保存规则'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('保存并记入 1 笔账单？'), findsOneWidget);
      expect(controller.data.rules, isEmpty);
      expect(controller.data.entries, isEmpty);
      expect(store.writes, 0);
      expect(tester.takeException(), isNull);

      store.commit = Completer<void>();
      await tester.tap(find.text('保存并记账'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.writes, 1);
      expect(controller.data.rules, isEmpty);
      expect(controller.data.entries, isEmpty);
      store.commit!.complete();
      await tester.pumpAndSettle();
      expect(controller.data.rules.single.name, '每月房租');
      expect(controller.data.entries.single.amountCents, 180050);
      expect(controller.data.entries.single.date, dateOnly(DateTime.now()));
      expect(accountBalance(controller.data, 'bank'), 319950);
      expect(pendingRecurring(controller.data, DateTime.now()), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('canceling the recurring preview writes neither rule nor entry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = MemoryStore(const LedgerData(accounts: accounts));
    final controller = LedgerController(store);
    await controller.load();
    await tester.pumpWidget(phone(RecurringScreen(controller: controller)));
    await tester.tap(find.text('添加规则'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '暂不添加');
    await tester.enterText(find.byType(TextFormField).at(1), '10');
    await tester.scrollUntilVisible(
      find.text('保存规则'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('保存规则'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.writes, 0);
    expect(controller.data.rules, isEmpty);
    expect(controller.data.entries, isEmpty);
    expect(find.text('保存规则'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets(
    'analysis traces actual consumption, excludes internal transfers and respects date cutoff',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final today = dateOnly(DateTime.now());
      final previous = DateTime(today.year, today.month - 1, 1);
      final previousDays = DateTime(today.year, today.month, 0).day;
      final data = LedgerData(
        accounts: accounts,
        entries: [
          LedgerEntry(
            id: 'food',
            kind: EntryKind.expense,
            amountCents: 10000,
            accountId: 'bank',
            category: '餐饮',
            date: today,
          ),
          LedgerEntry(
            id: 'old-food',
            kind: EntryKind.expense,
            amountCents: 20000,
            accountId: 'bank',
            category: '餐饮',
            date: previous,
          ),
          if (today.day < previousDays)
            LedgerEntry(
              id: 'prior-late',
              kind: EntryKind.expense,
              amountCents: 70000,
              accountId: 'bank',
              category: '购物',
              date: DateTime(previous.year, previous.month, today.day + 1),
            ),
          LedgerEntry(
            id: 'funding',
            kind: EntryKind.transfer,
            amountCents: 123456,
            accountId: 'bank',
            toAccountId: 'fund',
            category: '转账',
            date: today,
          ),
          LedgerEntry(
            id: 'salary',
            kind: EntryKind.income,
            amountCents: 100000,
            accountId: 'bank',
            category: '工资',
            date: today,
          ),
        ],
      );
      final controller = LedgerController(MemoryStore(data));
      await controller.load();
      LedgerEntry? opened;
      await tester.pumpWidget(phone(Scaffold(
          body: FinancialAnalysis(
              controller: controller,
              month: today,
              onEdit: (e) => opened = e))));
      await tester.pumpAndSettle();
      expect(find.text('¥900.00'), findsOneWidget);
      expect(find.text('收入 ¥1,000.00  −  实际消费 ¥100.00'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('¥100.00'), findsOneWidget);
      expect(find.text('¥1,234.56'), findsNothing);
      final through = DateTime(
          previous.year, previous.month, today.day.clamp(1, previousDays));
      expect(financePeriod(data, previous, through).consumptionCents, 20000);
      expect(financeMonth(data, previous, asOf: today).consumptionCents,
          today.day < previousDays ? 90000 : 20000);
      await tester.tap(find.byTooltip('查看分类金额'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '餐饮'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, '¥100.00'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, '¥100.00'));
      await tester.pumpAndSettle();
      expect(opened?.id, 'food');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('analysis shows grouped categories, real zero and plan evidence',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final semantics = tester.ensureSemantics();
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    final previous = DateTime(now.year, now.month - 1);
    final older = DateTime(now.year, now.month - 3);
    const categoryNames = ['餐饮', '居住', '交通', '购物', '教育', '医疗'];
    final controller = LedgerController(MemoryStore(LedgerData(
      accounts: accounts,
      financialPlans: {
        for (final year in {now.year, previous.year})
          year:
              FinancialPlanSettings(year: year, fixedMonthlySavingsCents: 5000),
      },
      entries: [
        for (var i = 0; i < categoryNames.length; i++)
          LedgerEntry(
            id: 'expense-$i',
            kind: EntryKind.expense,
            amountCents: 6000 - i * 1000,
            accountId: 'bank',
            category: categoryNames[i],
            date: current,
          ),
        LedgerEntry(
          id: 'past-purchase',
          kind: EntryKind.expense,
          amountCents: 2000,
          accountId: 'bank',
          category: '退款示例',
          date: older,
        ),
        LedgerEntry(
          id: 'refund',
          kind: EntryKind.income,
          amountCents: 2000,
          accountId: 'bank',
          category: '退款示例',
          date: current,
          refundOf: 'past-purchase',
        ),
        for (final kind in [EntryKind.income, EntryKind.expense])
          LedgerEntry(
            id: 'zero-${kind.name}',
            kind: kind,
            amountCents: 1000,
            accountId: 'bank',
            category: '往月记录',
            date: previous,
          ),
      ],
    )));
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.6)),
        child: child!,
      ),
      home: Scaffold(
        body: FinancialAnalysis(controller: controller, month: current),
      ),
    ));
    await tester.pumpAndSettle();
    final refund = find.textContaining('净退款分类合计 −¥20.00');
    await tester.scrollUntilVisible(refund, 100,
        scrollable: find.byType(Scrollable).first);
    expect(refund, findsOneWidget);
    await tester.ensureVisible(find.text('其余分类'));
    await tester.tap(find.text('其余分类'));
    await tester.pumpAndSettle();
    expect(find.text('其余消费分类'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '医疗'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final zero = find.bySemanticsLabel(
      '${previous.year} 年 ${previous.month} 月，实际 ¥0.00，计划 ¥50.00',
    );
    await tester.ensureVisible(zero);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('暂无实际')), findsWidgets);
    await tester.tap(zero);
    await tester.pumpAndSettle();
    expect(find.text('${previous.year} 年 ${previous.month} 月'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '净储蓄'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '储蓄计划'), findsOneWidget);
    semantics.dispose();
    expect(tester.takeException(), isNull);
  });
}
