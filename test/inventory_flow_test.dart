import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/inventory.dart' as inv;
import 'package:zxc4finance/screens/inventory.dart';
import 'package:zxc4finance/storage.dart';

class _TestController extends LedgerController {
  _TestController(List<Account> accounts, this.date) : super(LedgerStore()) {
    data = LedgerData(accounts: accounts);
    loading = false;
    session = InventorySession(
        inv.startInventory(data, date, bindComparison: true), '0');
  }

  final DateTime date;
  late InventorySession session;
  int writes = 0;
  List<SavingsGoal>? historicalGoals;
  final goalReads = <DateTime>[];
  @override
  Future<List<SavingsGoal>?> inventoryGoalsAt(DateTime day) async {
    goalReads.add(day);
    return historicalGoals;
  }

  int submissions = 0;
  bool partial = false, discarded = false;
  inv.InventoryReport? result;
  bool refuseNext = false;

  @override
  Future<inv.InventoryReport?> previousInventory(DateTime date) async => null;
  @override
  Future<InventorySession?> loadInventoryDraft() async => session;

  @override
  Future<InventorySession> saveInventoryDraft(
      InventorySession existing, inv.InventoryDraft changed) async {
    if (refuseNext) {
      refuseNext = false;
      throw StateError('草稿保存失败');
    }
    expect(existing.token, session.token);
    writes++;
    return session = InventorySession(changed, writes.toString());
  }

  @override
  Future<void> discardInventoryDraft(InventorySession existing) async {
    expect(existing.token, session.token);
    discarded = true;
  }

  @override
  Future<InventorySession> changeInventoryDate(
      InventorySession existing, DateTime selected) async {
    writes++;
    return session = InventorySession(
        inv.refreshInventory(data, existing.draft,
            date: selected, bindComparison: true),
        writes.toString());
  }

  @override
  Future<InventorySession> rebaseInventoryDraft(
      InventorySession existing) async {
    writes++;
    return session = InventorySession(
        inv.refreshInventory(data, existing.draft, bindComparison: true),
        writes.toString());
  }

  @override
  Future<inv.InventoryReport> submitInventory(InventorySession existing,
      {bool confirmPartial = false}) async {
    expect(existing.token, session.token);
    final completion = inv.completeInventory(data, existing.draft,
        confirmPartial: confirmPartial, historicalGoals: historicalGoals);
    data = completion.ledger;
    result = completion.report;
    submissions++;
    partial = confirmPartial;
    return completion.report;
  }
}

final today = dateOnly(DateTime.now());
Account _account(String name, {AssetClass type = AssetClass.cash}) => Account(
    id: name,
    name: name,
    openingBalanceCents: 10000,
    openingDate: today,
    classHistory: [AccountPolicy(today, type)]);

Future<void> _open(WidgetTester t, _TestController controller) async {
  await t.binding.setSurfaceSize(const Size(420, 850));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Builder(
          builder: (context) => Scaffold(
              body: Center(
                  child: TextButton(
                      onPressed: () => Navigator.push<inv.InventoryReport>(
                          context,
                          MaterialPageRoute(
                              builder: (_) => InventoryScreen(
                                  controller: controller,
                                  draft: controller.session))),
                      child: const Text('打开盘点')))))));
  await _tap(t, '打开盘点');
}

Future<void> _tap(WidgetTester t, String text) async {
  final finder = find.text(text).last;
  await t.ensureVisible(finder);
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> _observe(WidgetTester t, String name, String amount) async {
  await _tap(t, name);
  await t.enterText(find.byType(TextField), amount);
  await _tap(t, '确认余额');
}

void main() {
  testWidgets('十个账户显式批量核对，退出重开沿用草稿，完整报告仅在确认后入账', (t) async {
    final c = _TestController(
        List.generate(10, (i) => _account('账户 ${i + 1}')), today);
    await _open(t, c);
    expect(
        t
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, '下一步 · 解释差额'))
            .onPressed,
        isNull);
    expect(find.text('首次盘点'), findsOneWidget);
    await _tap(t, '核对其余 10 户与账面一致');
    expect(c.writes, 0);
    expect(c.goalReads, isEmpty);
    await _tap(t, '已核对，使用账面余额');
    expect(c.session.draft.actualCents.length, 10);
    expect(c.session.draft.actualCents.values, everyElement(10000));
    await _tap(t, '下一步 · 解释差额');
    await _tap(t, '保存退出');
    await _tap(t, '打开盘点');
    expect(find.text('0 项待处理'), findsOneWidget);
    await _tap(t, '预览盘点报告');
    expect(find.text('盘点报告预览'), findsOneWidget);
    await _tap(t, '完成盘点');
    expect(c.submissions, 0);
    await _tap(t, '完成盘点');
    expect(find.text('打开盘点'), findsOneWidget);
    expect(c.submissions, 1);
    expect(c.result?.complete, true);
    expect(c.result?.metrics.netCents, 100000);
    expect(c.result?.metrics.netSavingsCents, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('一笔实际转账核销两个账户差额，预览之前不入账', (t) async {
    final c = _TestController([_account('银行卡'), _account('钱包')], today);
    await _open(t, c);
    await _observe(t, '银行卡', '90');
    await _observe(t, '钱包', '110');
    await _tap(t, '下一步 · 解释差额');
    expect(find.text('2 项待处理'), findsOneWidget);
    expect(find.text('点选账户可补录流水、确认估值或校准余额。'), findsOneWidget);
    expect(find.text(inv.InventoryPreview.unresolvedDifferenceMessage),
        findsNothing);
    expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '预览盘点报告'))
            .onPressed,
        isNull);
    await _tap(t, '银行卡');
    await _tap(t, '转账');
    await t.tap(find.byKey(const ValueKey('inventory-transfer-account')));
    await t.pumpAndSettle();
    await _tap(t, '钱包');
    await _tap(t, '添加到盘点草稿');
    expect(find.text('0 项待处理'), findsOneWidget);
    expect(find.text('点选账户可补录流水、确认估值或校准余额。'), findsNothing);
    final e = c.session.draft.entries.single;
    expect([e.accountId, e.toAccountId, e.amountCents], ['银行卡', '钱包', 1000]);
    expect(e.kind, EntryKind.transfer);
    expect(c.data.entries, isEmpty);
    await _tap(t, '预览盘点报告');
    await _tap(t, '完成盘点');
    await _tap(t, '完成盘点');
    expect(c.data.entries.single.id, e.id);
    expect(c.result?.rows.map((r) => r.gapCents), everyElement(0));
    expect(c.result?.metrics.netCents, 20000);
    expect(t.takeException(), isNull);
  });

  testWidgets('部分盘点需列明未盘账户并二次确认，取消保留草稿', (t) async {
    final c = _TestController(
        [_account('存折'), _account('公积金', type: AssetClass.housingFund)], today);
    await _open(t, c);
    await _observe(t, '存折', '100');
    await _tap(t, '下一步 · 解释差额');
    await _tap(t, '预览盘点报告');
    await _tap(t, '保存部分盘点');
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.textContaining('公积金')),
        findsOneWidget);
    await _tap(t, '取消');
    expect(c.submissions, 0);
    await _tap(t, '保存部分盘点');
    await _tap(t, '确认保存部分盘点');
    expect(c.partial, true);
    expect(c.result?.complete, false);
    expect(c.result?.rows.last.actualCents, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('估值分别显示实盘资产与损益，并可刷新昨日估值', (t) async {
    final c =
        _TestController([_account('基金账户', type: AssetClass.investment)], today);
    await _open(t, c);
    expect(find.textContaining('估值待更新'), findsOneWidget);
    await _observe(t, '基金账户', '108');
    await _tap(t, '下一步 · 解释差额');
    await _tap(t, '基金账户');
    expect(find.textContaining('实盘市值'), findsOneWidget);
    expect(find.textContaining('预计估值损益'), findsOneWidget);
    expect(find.text('预计估值损益　+¥8.00'), findsOneWidget);
    await _tap(t, '记录期末市值');
    expect(c.session.draft.entries.single.valuationCents, 10800);
    expect(c.session.draft.entries.single.amountCents, 800);
    expect(find.text('0 项待处理'), findsOneWidget);
    expect(c.data.entries, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('市值持平也能更新过期估值，更换日期前确认清空草稿', (t) async {
    final before = DateTime(today.year, today.month, today.day - 3);
    final c = _TestController([
      Account(
          id: 'fund',
          name: '指数基金',
          openingBalanceCents: 10000,
          openingDate: before,
          classHistory: [AccountPolicy(before, AssetClass.investment)])
    ], today);
    c.data = c.data.copyWith(entries: [
      LedgerEntry(
          id: 'old-mark',
          kind: EntryKind.adjustment,
          amountCents: 0,
          accountId: 'fund',
          category: '投资估值',
          date: before,
          financeType: FinanceType.investmentReturn,
          valuationCents: 10000)
    ]);
    c.session = InventorySession(
        inv.startInventory(c.data, today, bindComparison: true), '0');
    await _open(t, c);
    await _tap(t, '核对其余 1 户与账面一致');
    await _tap(t, '已核对，使用账面余额');
    await _tap(t, '下一步 · 解释差额');
    expect(find.text('0 项待处理'), findsOneWidget);
    await _tap(t, '指数基金');
    expect(find.textContaining('预计估值损益　¥0.00'), findsOneWidget);
    await _tap(t, '记录期末市值');
    expect(c.session.draft.entries.single.valuationCents, 10000);
    expect(c.session.draft.entries.single.amountCents, 0);
    await _tap(t, '上一步');
    Future<void> pick() async {
      await _tap(t, '盘点日');
      final dialog = find.byType(DatePickerDialog);
      final translations = MaterialLocalizations.of(t.element(dialog));
      await t.tap(find.byTooltip(translations.inputDateModeButtonLabel));
      await t.pumpAndSettle();
      await t.enterText(
          find.descendant(of: dialog, matching: find.byType(TextField)),
          translations.formatCompactDate(before));
      await _tap(t, translations.okButtonLabel);
    }

    await pick();
    await _tap(t, '取消');
    expect(c.session.draft.entries.length, 1);
    expect(c.session.draft.date, today);
    await pick();
    await _tap(t, '更换日期');
    expect(c.session.draft.date, before);
    expect(c.session.draft.actualCents, isEmpty);
    expect(c.session.draft.entries, isEmpty);
    expect(c.data.entries.single.id, 'old-mark');
    expect(t.takeException(), isNull);
  });

  testWidgets('补盘使用有证据的当日目标，忽略今天的不同分配', (t) async {
    final day = DateTime(today.year, today.month, today.day - 2);
    final account = Account(
        id: 'cash',
        name: '存款',
        openingBalanceCents: 10000,
        openingDate: day,
        classHistory: [AccountPolicy(day, AssetClass.cash)]);
    final c = _TestController([account], day);
    c.historicalGoals = const [
      SavingsGoal(
          id: 'old',
          name: '当时的旅行储蓄',
          accountId: 'cash',
          targetCents: 9000,
          reservedCents: 2500)
    ];
    c.data = c.data.copyWith(goals: const [
      SavingsGoal(
          id: 'today',
          name: '今天的备用金',
          accountId: 'cash',
          targetCents: 10000,
          reservedCents: 8000)
    ]);
    c.session = InventorySession(
        inv.startInventory(c.data, day, bindComparison: true), '0');
    await _open(t, c);
    expect(c.goalReads, [day]);
    await _tap(t, '核对其余 1 户与账面一致');
    await _tap(t, '已核对，使用账面余额');
    await _tap(t, '下一步 · 解释差额');
    await _tap(t, '预览盘点报告');
    final name = find.text('当时的旅行储蓄');
    await t.scrollUntilVisible(name, 350,
        scrollable: find.byType(Scrollable).first);
    expect(name, findsOneWidget);
    expect(find.text('已预留 ¥25.00 / ¥90.00'), findsOneWidget);
    expect(find.text('今天的备用金'), findsNothing);
    await _tap(t, '完成盘点');
    await _tap(t, '完成盘点');
    expect(c.result?.goals.single.reservedCents, 2500);
  });

  testWidgets('放弃草稿必须在二次确认后执行，不写入正式账本', (t) async {
    final c = _TestController([_account('卡')], today);
    await _open(t, c);
    await _observe(t, '卡', '90');
    Future<void> openMenu() async {
      await t.tap(find.byTooltip('盘点选项'));
      await t.pumpAndSettle();
      await _tap(t, '放弃草稿');
    }

    await openMenu();
    await _tap(t, '取消');
    expect(c.discarded, isFalse);
    expect(c.session.draft.actualCents['卡'], 9000);
    await openMenu();
    await _tap(t, '放弃草稿');
    expect(c.discarded, isTrue);
    expect(c.result, isNull);
    expect(c.data.entries, isEmpty);
    expect(find.text('打开盘点'), findsOneWidget);
  });

  testWidgets('账本修订后必须明确重新核对，临时写入错误可恢复', (t) async {
    final c = _TestController([_account('工资卡')], today);
    await _open(t, c);
    c.refuseNext = true;
    await _observe(t, '工资卡', '100');
    expect(find.textContaining('草稿保存失败'), findsOneWidget);
    await _tap(t, '重试');
    expect(c.session.draft.actualCents['工资卡'], 10000);
    await _tap(t, '保存退出');
    c.data = c.data.copyWith(entries: [
      LedgerEntry(
          id: 'late',
          kind: EntryKind.expense,
          accountId: '工资卡',
          category: '餐饮',
          amountCents: 1200,
          date: today)
    ]);
    await _tap(t, '打开盘点');
    expect(find.text('按最新账本重新核对'), findsOneWidget);
    await _tap(t, '按最新账本重新核对');
    await _tap(t, '取消');
    expect(c.session.draft.actualCents['工资卡'], 10000);
    await _tap(t, '按最新账本重新核对');
    await _tap(t, '重新核对');
    expect(c.session.draft.actualCents, isEmpty);
    expect(find.textContaining('88.00'), findsOneWidget);
    expect(c.submissions, 0);
    expect(t.takeException(), isNull);
  });
}
