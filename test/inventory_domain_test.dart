import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/inventory.dart';

final jan = DateTime(2024, 1, 31),
    feb = DateTime(2024, 2, 29),
    today = DateTime(2024, 3, 1);
Account account(String id, int opening, AssetClass cls, {DateTime? from}) {
  final date = from ?? DateTime(2024);
  return Account(
      id: id,
      name: id,
      openingBalanceCents: opening,
      openingDate: date,
      classHistory: [AccountPolicy(date, cls)]);
}

LedgerEntry entry(
        String id, String from, int cents, EntryKind kind, DateTime date,
        {String? to, int? valuation, bool after = false}) =>
    LedgerEntry(
        id: id,
        kind: kind,
        accountId: from,
        toAccountId: to,
        date: date,
        amountCents: cents,
        category: '盘点',
        note: '凭证 $id',
        financeType: valuation == null
            ? FinanceType.standard
            : FinanceType.investmentReturn,
        valuationCents: valuation,
        postValuationAdjustment: after);
LedgerData base() => LedgerData(accounts: [
      account('bank', 200000, AssetClass.cash),
      account('cash', 5000, AssetClass.cash),
      account('fund', 100000, AssetClass.investment)
    ]);
InventoryDraft all(LedgerData ledger, DateTime day,
        {InventoryReport? previous}) =>
    startInventory(ledger, day,
            today: today, previous: previous, bindComparison: true)
        .copyWith(actualCents: assetPosition(ledger, day).balances);

void main() {
  test(
      'one transfer explains both accounts, keeps previews side-effect free, and freezes adopted vouchers',
      () {
    final data = base(), before = jsonEncode(base().toJson());
    var draft = startInventory(data, feb, today: today)
        .copyWith(actualCents: {'bank': 198000, 'cash': 7000, 'fund': 100000});
    expect(previewInventory(data, draft, today: today).canCommit, false);
    final transfer =
        entry('x', 'bank', 2000, EntryKind.transfer, feb, to: 'cash');
    draft = withInventoryEntry(draft, transfer);
    final view = previewInventory(data, draft, today: today);
    expect(view.canCommit, true);
    expect(
        view.rows
            .where((r) => r.entryIds.contains('x'))
            .map((r) => r.accountId),
        ['bank', 'cash']);
    expect(view.metrics.netCents, 305000);
    expect(view.metrics.growthCents, null);
    expect(view.metrics.netSavingsCents, null);
    expect(jsonEncode(data.toJson()), before);
    final saved = completeInventory(data, draft, today: today);
    expect(saved.ledger.entries.single.id, 'x');
    expect(saved.report.complete, true);
    expect(saved.report.entries.single.note, '凭证 x');
    final copy =
        InventoryReport.fromJson(jsonDecode(jsonEncode(saved.report.toJson())));
    expect(copy.toJson(), saved.report.toJson());
    expect(() => copy.rows.clear(), throwsUnsupportedError);
    expect(() => saved.report.entries.clear(), throwsUnsupportedError);
    final changed = saved.ledger.copyWith(entries: []);
    expect(changed.entries, isEmpty);
    expect(copy.entryIds, ['x']);
  });

  test(
      'same-day valuation safely reuses identity and separates old and proposed post-observation corrections',
      () {
    final data = base().copyWith(entries: [
      entry('move', 'bank', 10000, EntryKind.transfer, feb, to: 'fund'),
      entry('old-mark', 'fund', 8000, EntryKind.adjustment, feb,
          valuation: 118000),
      entry('correction', 'fund', -3000, EntryKind.adjustment, feb,
          after: true),
    ]);
    var draft = all(data, feb).copyWith(
        actualCents: {...assetPosition(data, feb).balances, 'fund': 121000});
    final mark = inventoryValuation(data, draft, 'fund', 121000);
    expect(mark.id, 'old-mark');
    expect(mark.valuationCents, 124000);
    expect(mark.amountCents, 14000);
    draft = withInventoryEntry(draft, mark);
    final saved = completeInventory(data, draft, today: today);
    expect(
        saved.ledger.entries.where((e) => e.valuationCents != null).length, 1);
    expect(saved.report.replacedEntries.single.valuationCents, 118000);
    expect(saved.report.rows.last.valuationDate, feb);
    expect(saved.report.rows.last.projectedCents, 121000);
    expect(financePeriod(saved.ledger, feb, feb).adjustmentCents, -3000);
    final extra = entry('extra', 'fund', -1000, EntryKind.adjustment, feb);
    final withAdjustment = withInventoryEntry(draft, extra);
    final newer = inventoryValuation(data, withAdjustment, 'fund', 121000);
    expect(newer.valuationCents, 125000);
    expect(
        completeInventory(data, withInventoryEntry(withAdjustment, newer),
                today: today)
            .report
            .entries
            .last
            .valuationCents,
        125000);
    expect(
        previewInventory(
                data, withInventoryEntry(draft, mark.copyWith(id: 'unrelated')),
                today: today)
            .canCommit,
        false);
  });

  test(
      'unchanged investment can explicitly refresh the observation date with zero gain',
      () {
    final data = base().copyWith(entries: [
      entry('previous-mark', 'fund', 0, EntryKind.adjustment, jan,
          valuation: 100000)
    ]);
    final draft = all(data, feb);
    expect(previewInventory(data, draft, today: today).rows.last.staleValuation,
        isTrue);
    final updated = inventoryValuation(data, draft, 'fund', 100000);
    expect(updated.amountCents, 0);
    final saved = completeInventory(data, withInventoryEntry(draft, updated),
        today: today);
    expect(saved.report.rows.last.staleValuation, false);
    expect(saved.report.rows.last.valuationDate, feb);
    expect(financePeriod(saved.ledger, feb, feb).investmentCents, 0);
  });

  test(
      'report period starts after previous close, includes accrued rent and investment changes, omits future flows',
      () {
    final data = base().copyWith(accounts: [
      ...base().accounts,
      account('rent', 0, AssetClass.prepaid)
    ], entries: [
      LedgerEntry(
          id: 'rent',
          kind: EntryKind.transfer,
          accountId: 'bank',
          toAccountId: 'rent',
          amountCents: 90001,
          date: DateTime(2024, 1, 20),
          category: '租金',
          financeType: FinanceType.prepayment,
          firstServiceMonth: DateTime(2024),
          prepaymentMonths: 3),
      entry('old-salary', 'bank', 2000, EntryKind.income, jan),
      entry('salary', 'bank', 50000, EntryKind.income, DateTime(2024, 2, 1)),
      entry('gain', 'fund', 2500, EntryKind.adjustment, feb, valuation: 102500),
      entry('future', 'cash', 90000, EntryKind.income, DateTime(2024, 3, 1)),
    ]);
    final first = completeInventory(data, all(data, jan), today: today).report;
    final saved = completeInventory(data, all(data, feb, previous: first),
            previous: first, today: today)
        .report;
    expect(saved.previousDate, jan);
    expect(saved.metrics.incomeCents, 50000);
    expect(saved.metrics.cashNetCents, 50000);
    expect(saved.metrics.consumptionCents, 30000);
    expect(saved.metrics.netSavingsCents, 20000);
    expect(saved.metrics.investmentCents, 2500);
    expect(saved.metrics.growthCents, 22500);
    expect(saved.goalsAvailable, false);
    expect(saved.goals, isEmpty);
    expect(
        InventoryReport.fromJson(jsonDecode(jsonEncode(saved.toJson())))
            .toJson(),
        saved.toJson());
  });

  test(
      'partial reports need confirmation, cannot bury reviewed differences or invent a measured gain',
      () {
    final data = base();
    final draft = startInventory(data, jan, today: today);
    expect(
        () =>
            completeInventory(data, draft, confirmPartial: true, today: today),
        throwsStateError);
    final partial = draft.copyWith(actualCents: {'bank': 200000});
    expect(
        () => completeInventory(data, partial, today: today), throwsStateError);
    final prior =
        completeInventory(data, partial, confirmPartial: true, today: today)
            .report;
    expect(prior.complete, false);
    expect(prior.rows.last.actualCents, isNull);
    expect(
        completeInventory(data, all(data, feb, previous: prior),
                previous: prior, today: today)
            .report
            .metrics
            .growthCents,
        isNull);
    expect(
        () => completeInventory(
            data, partial.copyWith(actualCents: {'bank': 0}),
            confirmPartial: true, today: today),
        throwsStateError);
    expect(
        () => completeInventory(
            data,
            withInventoryEntry(
                partial, entry('x', 'cash', 500, EntryKind.income, jan)),
            confirmPartial: true,
            today: today),
        throwsStateError);
  });

  test('stale ledger, changed prior or invalid calendar do not silently rebase',
      () {
    final data = base();
    final draft = all(data, feb);
    final changed = data
        .copyWith(entries: [entry('cash', 'cash', 100, EntryKind.income, jan)]);
    expect(() => completeInventory(changed, draft, today: today),
        throwsStateError);
    final fresh = refreshInventory(changed, draft, today: today);
    expect(fresh.id, draft.id);
    expect(fresh.actualCents, isEmpty);
    expect(fresh.entries, isEmpty);
    final earlier =
        completeInventory(data, all(data, jan), today: today).report;
    expect(
        () => completeInventory(data, draft, previous: earlier, today: today),
        throwsStateError);
    expect(() => startInventory(data, DateTime(2024, 3, 2), today: today),
        throwsFormatException);
    final late = LedgerData(
        accounts: [account('future', 200, AssetClass.cash, from: today)]);
    expect(
        previewInventory(late, startInventory(late, feb, today: today),
                today: today)
            .rows,
        isEmpty);
    final reordered = data.copyWith(accounts: data.accounts.reversed.toList());
    expect(inventoryRevision(data), inventoryRevision(reordered));
    expect(
        InventoryDraft.fromJson(jsonDecode(jsonEncode(draft.toJson())))
            .toJson(),
        draft.toJson());
    final mutable = <LedgerEntry>[];
    final byReference = data.copyWith(entries: mutable);
    final old = all(byReference, feb);
    mutable.add(entry('new', 'cash', 100, EntryKind.income, jan));
    expect(() => completeInventory(byReference, old, today: today),
        throwsStateError);
  });

  test(
      'first observation of migrated unknown opening cannot fabricate historic growth; goals freeze at current date',
      () {
    final source = LedgerData(
        accounts: [
          const Account(id: 'old', name: '待分类', openingBalanceCents: 20000),
          account('cash', 2000, AssetClass.cash)
        ],
        baselineDate: today,
        goals: [
          const SavingsGoal(
              id: 'g1',
              name: '旅行',
              accountId: 'cash',
              targetCents: 5000,
              reservedCents: 1500),
          const SavingsGoal(
              id: 'g2',
              name: '房租',
              accountId: 'cash',
              targetCents: 5000,
              reservedCents: 1000),
        ]);
    final previous =
        completeInventory(source, all(source, feb), today: today).report;
    expect(previous.metrics.covered, false);
    final current = completeInventory(
            source, all(source, today, previous: previous),
            today: today, previous: previous)
        .report;
    expect(current.metrics.growthCents, isNull);
    expect(current.goalsAvailable, true);
    expect(current.goals.first.accountShortfallCents, 500);
    expect(current.goals.first.progress, 0.3);
    expect(current.goals.last.accountShortfallCents, 500);
    final bad = current.toJson();
    bad['metrics'] = {...current.metrics.toJson(), 'netCents': 99};
    expect(() => InventoryReport.fromJson(bad), throwsFormatException);
  });
  test(
      'first inventory freezes actual valuation return after a later-added funding transfer',
      () {
    final data = base();
    var draft = all(data, feb)
        .copyWith(actualCents: {'bank': 190000, 'cash': 5000, 'fund': 115000});
    final mark = inventoryValuation(data, draft, 'fund', 115000);
    expect(mark.amountCents, 15000);
    draft = withInventoryEntry(draft, mark);
    draft = withInventoryEntry(draft,
        entry('funding', 'bank', 10000, EntryKind.transfer, feb, to: 'fund'));
    final result = completeInventory(data, draft, today: today);
    expect(result.report.metrics.investmentCents, isNull);
    expect(result.report.valuationGains, {mark.id: 5000});
    expect(financePeriod(result.ledger, feb, feb).netSavingsCents, 0);
    expect(
        InventoryReport.fromJson(jsonDecode(jsonEncode(result.report.toJson())))
            .valuationGains[mark.id],
        5000);
    final altered =
        jsonDecode(jsonEncode(result.report.toJson())) as Map<String, dynamic>;
    (altered['rows'] as List)
        .firstWhere((r) => r['accountId'] == 'cash')['entryIds'] = ['funding'];
    expect(() => InventoryReport.fromJson(altered), throwsFormatException);
    final malformed = result.report.toJson()
      ..['completedAt'] = '2024-02-31T00:00:00.000Z';
    expect(() => InventoryReport.fromJson(malformed), throwsFormatException);
  });
  test(
      'prepaid refunds and loan repayment explain actual account legs, not operating income or principal expense',
      () {
    final rent = LedgerEntry(
        id: 'rent',
        kind: EntryKind.transfer,
        accountId: 'bank',
        toAccountId: 'rent',
        amountCents: 6000,
        date: DateTime(2024, 1, 10),
        category: '房租',
        financeType: FinanceType.prepayment,
        firstServiceMonth: DateTime(2024),
        prepaymentMonths: 3);
    final data = LedgerData(accounts: [
      account('bank', 200000, AssetClass.cash),
      account('rent', 0, AssetClass.prepaid),
      account('debt', -10000, AssetClass.liability)
    ], entries: [
      rent
    ]);
    final prior = completeInventory(data, all(data, jan), today: today).report;
    final refund = LedgerEntry(
        id: 'r',
        kind: EntryKind.income,
        accountId: 'bank',
        amountCents: 1500,
        date: feb,
        category: '退款',
        refundOf: 'rent');
    final payment = LedgerEntry(
        id: 'l',
        kind: EntryKind.transfer,
        financeType: FinanceType.movement,
        accountId: 'bank',
        toAccountId: 'debt',
        amountCents: 8000,
        extraExpenseCents: 500,
        category: '还款',
        date: feb);
    var draft = startInventory(data, feb, previous: prior, today: today)
        .copyWith(actualCents: {'rent': 500, 'debt': -2000});
    draft = withInventoryEntry(withInventoryEntry(draft, refund), payment);
    final report = completeInventory(data, draft,
            confirmPartial: true, previous: prior, today: today)
        .report;
    expect(
        report.rows.firstWhere((r) => r.accountId == 'rent').entryIds, ['r']);
    expect(report.rows.firstWhere((r) => r.accountId == 'bank').entryIds,
        unorderedEquals(['r', 'l']));
    expect(report.metrics.consumptionCents, 2500);
    expect(report.metrics.netSavingsCents, -2500);
    expect(report.metrics.incomeCents, 0);
    expect(report.metrics.cashNetCents, -7000);
    expect(
        InventoryReport.fromJson(jsonDecode(jsonEncode(report.toJson())))
            .toJson(),
        report.toJson());
  });
  test(
      'calendar boundaries and submission UTC instants survive a round trip independently',
      () {
    final first = DateTime(1, 1, 1), last = DateTime(9999, 12, 31);
    final calendar = LedgerData(
        accounts: [account('cash', 100, AssetClass.cash, from: first)]);
    InventoryReport observe(DateTime day, DateTime now,
        {InventoryReport? previous}) {
      final draft =
          startInventory(calendar, day, today: now, previous: previous)
              .copyWith(actualCents: {'cash': 100});
      final saved =
          completeInventory(calendar, draft, today: now, previous: previous)
              .report;
      final decoded =
          InventoryReport.fromJson(jsonDecode(jsonEncode(saved.toJson())));
      expect(dateKey(decoded.date), dateKey(day));
      expect(decoded.completedAt.isAtSameMomentAs(now), true);
      return decoded;
    }

    expect(dateKey(observe(first, first).date), '0001-01-01');
    final prior = observe(DateTime(9999, 12, 30), last);
    expect(observe(last, last, previous: prior).metrics.growthCents, 0);
    final instant = DateTime.utc(2024, 2, 28, 18, 30);
    expect(observe(dateOnly(instant.toLocal()), instant).goalsAvailable, true);
    expect(
        () => InventoryDraft.fromJson({
              ...startInventory(calendar, first, today: last).toJson(),
              'date': '2023-02-29'
            }),
        throwsFormatException);
  });
  test(
      'retrospective goals require date-specific evidence, distinguish an empty configuration, and ignore current or future reservations',
      () {
    final current = const SavingsGoal(
        id: 'new',
        name: '后来的目标',
        accountId: 'cash',
        targetCents: 9000,
        reservedCents: 2000);
    final old = const SavingsGoal(
        id: 'old',
        name: '当月目标',
        accountId: 'cash',
        targetCents: 8000,
        reservedCents: 6000);
    final removed = const SavingsGoal(
        id: 'gone',
        name: '历史目标',
        accountId: 'removed-account',
        targetCents: 5000,
        reservedCents: 1500);
    final data = base().copyWith(goals: [current]), draft = all(data, feb);
    expect(previewInventory(data, draft, today: today).goalsAvailable, false);
    final knownEmpty =
        previewInventory(data, draft, today: today, historicalGoals: []);
    expect(knownEmpty.goalsAvailable, true);
    expect(knownEmpty.goals, isEmpty);
    final historical = completeInventory(data, draft,
        today: today, historicalGoals: [old, removed]).report;
    expect(historical.goals.map((g) => g.id), ['old', 'gone']);
    expect(historical.goals.first.accountShortfallCents, 1000);
    expect(historical.goals.last.fundingKnown, false);
    expect(
        InventoryReport.fromJson(jsonDecode(jsonEncode(historical.toJson())))
            .toJson(),
        historical.toJson());
    final currentDay = completeInventory(data, all(data, today),
        today: today, historicalGoals: [old]).report;
    expect(currentDay.goals.single.id, 'new');
  });
}
