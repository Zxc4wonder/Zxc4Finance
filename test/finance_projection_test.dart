import 'package:flutter_test/flutter_test.dart';
import '../lib/finance.dart';

Account account(String id, AssetClass cls, {int opening = 0}) => Account(
    id: id,
    name: id,
    openingBalanceCents: opening,
    openingDate: DateTime(2024),
    classHistory: [AccountPolicy(DateTime(2024), cls)]);
LedgerEntry row(String id, String account, EntryKind kind, int cents, int month,
        {String? to,
        FinanceType type = FinanceType.standard,
        int? estimate,
        DateTime? start,
        int months = 0,
        int interest = 0}) =>
    LedgerEntry(
        id: id,
        accountId: account,
        kind: kind,
        amountCents: cents,
        toAccountId: to,
        date: DateTime(2024, month, 4),
        category: id,
        financeType: type,
        valuationCents: estimate,
        firstServiceMonth: start,
        prepaymentMonths: months,
        extraExpenseCents: interest);
void main() {
  final data = LedgerData(accounts: [
    account('bank', AssetClass.cash, opening: 1000000),
    account('rent', AssetClass.prepaid),
    account('credit', AssetClass.liability),
    account('invest', AssetClass.investment)
  ], entries: [
    row('rent payment', 'bank', EntryKind.transfer, 900001, 1,
        to: 'rent',
        type: FinanceType.prepayment,
        start: DateTime(2024),
        months: 3),
    row('shopping', 'credit', EntryKind.expense, 4000, 1),
    row('repay', 'bank', EntryKind.transfer, 4000, 2,
        to: 'credit', type: FinanceType.movement, interest: 500),
    row('subscribe', 'bank', EntryKind.transfer, 4000, 1,
        to: 'invest', type: FinanceType.movement),
    row('mark', 'invest', EntryKind.adjustment, 300, 1,
        type: FinanceType.investmentReturn, estimate: 4300),
    row('redeem', 'invest', EntryKind.transfer, 4300, 2,
        to: 'bank', type: FinanceType.movement),
  ]);
  test('cash, expenses, interest and last-month rent reconcile to cents', () {
    final jan = financeMonth(data, DateTime(2024), asOf: DateTime(2024, 1, 31));
    expect(jan.cashNetCents, -904001);
    expect(jan.consumptionCents, 304000);
    expect(jan.investmentCents, 300);
    final feb =
        financeMonth(data, DateTime(2024, 2), asOf: DateTime(2024, 2, 29));
    expect(feb.cashNetCents, -200);
    expect(feb.consumptionCents, 300500);
    expect(feb.investmentCents, 0);
    final end = assetPosition(data, DateTime(2024, 3, 31));
    expect(end.balances['rent'], 0);
    expect(end.balances['invest'], 0);
    expect(end.balances['credit'], 0);
    expect(end.netCents, 1000000 - 900001 - 4000 - 500 + 300);
    final report = financePeriod(data, DateTime(2024), DateTime(2024, 3, 31),
        entryIds: {'rent payment'});
    expect(report.cashNetCents, -900001);
    expect(report.consumptionCents, 900001);
    expect(
        financeRows(data, DateTime(2024, 2), DateTime(2024, 2, 29),
            entryIds: {'rent payment'}).single.allocated,
        isTrue);
  });
  test(
      'valuation is an absolute observation after backdated edits and on filtered reports',
      () {
    final revised = data.copyWith(entries: [
      ...data.entries,
      row('additional purchase', 'bank', EntryKind.transfer, 100, 1,
          to: 'invest', type: FinanceType.movement)
    ]);
    expect(
        assetPosition(revised, DateTime(2024, 1, 31)).balances['invest'], 4300);
    expect(
        financePeriod(revised, DateTime(2024), DateTime(2024, 1, 31),
            entryIds: {'mark'}).investmentCents,
        200);
  });
  test('as-of and classification coverage survive financial decoding', () {
    final withGoal = data.copyWith(goals: [
      const SavingsGoal(
          id: 'g',
          name: 'g',
          accountId: 'bank',
          targetCents: 50000,
          reservedCents: 10000)
    ]);
    final copy = LedgerData.fromJson(withGoal.toJson());
    expect(copy.toJson(), withGoal.toJson());
    expect(assetPosition(copy, DateTime(2024, 1, 3)).netCents, 1000000);
    final legacy = LedgerData(accounts: [
      const Account(id: 'a', name: 'a', openingBalanceCents: -180)
    ], baselineDate: DateTime(2024, 5, 1));
    expect(assetPosition(legacy, DateTime(2024, 4, 30)).covered, isFalse);
    expect(assetPosition(legacy, DateTime(2024, 5, 1)).unclassifiedCents, -180);
    expect(assetPosition(legacy, DateTime(2024, 5, 1)).spendableCents, 0);
  });
  LedgerEntry refund(String source, int cents, int month,
          {bool end = false, String id = 'refund'}) =>
      LedgerEntry(
          id: id,
          accountId: 'bank',
          kind: EntryKind.income,
          amountCents: cents,
          category: '退款',
          date: DateTime(2024, month, 15),
          refundOf: source,
          terminatePrepayment: end);
  test(
      'partial prepayment refunds preserve recognized months and cap the remaining schedule',
      () {
    final revised = data.copyWith(
        entries: [...data.entries, refund('rent payment', 120000, 2)]);
    final feb = financePeriod(revised, DateTime(2024, 2), DateTime(2024, 2, 29),
        entryIds: {'rent payment', 'refund'});
    expect(feb.consumptionCents, 300000);
    expect(feb.cashNetCents, 120000);
    final march =
        financePeriod(revised, DateTime(2024, 3), DateTime(2024, 3, 31));
    expect(march.consumptionCents, 180001);
    expect(assetPosition(revised, DateTime(2024, 3, 31)).balances['rent'], 0);
  });
  test(
      'termination writes off only the outstanding nonrefundable portion on the end date',
      () {
    final restored = LedgerData.fromJson(data.copyWith(entries: [
      ...data.entries,
      refund('rent payment', 200000, 2, end: true)
    ]).toJson());
    final closing = financePeriod(
        restored, DateTime(2024, 2), DateTime(2024, 2, 29),
        entryIds: {'refund'});
    expect(closing.incomeCents, 0);
    expect(closing.cashNetCents, 200000);
    expect(closing.consumptionCents, 100001);
    final march = financeMonth(restored, DateTime(2024, 3));
    expect(march.consumptionCents, 0);
    final noRefund = LedgerData.fromJson(data.copyWith(entries: [
      ...data.entries,
      refund('rent payment', 0, 2, end: true)
    ]).toJson());
    expect(
        financePeriod(noRefund, DateTime(2024, 2), DateTime(2024, 2, 29),
            entryIds: {'refund'}).consumptionCents,
        300001);
  });
  test(
      'refund reverses earlier expense on refund day and rejects excess/absent source',
      () {
    final restored = LedgerData.fromJson(data.copyWith(
        entries: [...data.entries, refund('shopping', 3500, 2)]).toJson());
    final feb = financePeriod(
        restored, DateTime(2024, 2), DateTime(2024, 2, 29),
        entryIds: {'refund'});
    expect(feb.incomeCents, 0);
    expect(feb.consumptionCents, -3500);
    expect(feb.categories, {'shopping': -3500});
    expect(feb.cashNetCents, 3500);
    expect(
        () => LedgerData.fromJson(data.copyWith(entries: [
              ...restored.entries,
              refund('shopping', 501, 2, id: 'more')
            ]).toJson()),
        throwsFormatException);
    expect(
        () => LedgerData.fromJson(
            deleteLedgerEntry(restored, 'shopping').toJson()),
        throwsFormatException);
    final over = LedgerData.fromJson(data.copyWith(entries: [
      ...data.entries,
      refund('rent payment', 400000, 2)
    ]).toJson());
    expect(
        financePeriod(over, DateTime(2024, 2), DateTime(2024, 2, 29),
            entryIds: {'refund'}).consumptionCents,
        -99999);
  });
  test('requested snapshots are sorted unique accurate end-of-day values', () {
    final dates = [
      DateTime(2024, 3, 31),
      DateTime(2024, 1, 3),
      DateTime(2024, 2, 29),
      DateTime(2024, 2, 29)
    ];
    final snapshots = assetPositionsOn(data, dates);
    expect(snapshots.map((p) => p.asOf),
        [DateTime(2024, 1, 3), DateTime(2024, 2, 29), DateTime(2024, 3, 31)]);
    for (final snapshot in snapshots) {
      expect(snapshot.netCents,
          assetPosition(data.copyWith(), snapshot.asOf).netCents);
    }
  });
  test(
      'same-day reconciliation after an estimate stays separate from investment returns',
      () {
    final estimate = row('observed', 'invest', EntryKind.adjustment, 230, 1,
        type: FinanceType.investmentReturn, estimate: 330);
    final correction = LedgerEntry(
        id: 'count-again',
        kind: EntryKind.adjustment,
        accountId: 'invest',
        amountCents: -20,
        category: '余额校准',
        date: estimate.date,
        postValuationAdjustment: true);
    final revised = LedgerData.fromJson(LedgerData(
        accounts: [account('invest', AssetClass.investment, opening: 100)],
        entries: [correction, estimate]).toJson());
    final month = financeMonth(revised, DateTime(2024));
    expect(assetPosition(revised, estimate.date).balances['invest'], 310);
    expect(month.investmentCents, 230);
    expect(month.adjustmentCents, -20);
  });
  test(
      'opening dates gate unsupported backdating, and legacy unknown starts remain readable',
      () {
    final d = LedgerData(accounts: [
      Account(
          id: 'a',
          name: 'a',
          openingBalanceCents: 100,
          openingDate: DateTime(2024, 2))
    ], entries: [
      row('past', 'a', EntryKind.expense, 20, 1)
    ]);
    expect(() => LedgerData.fromJson(d.toJson()), throwsFormatException);
    final legacy = d.copyWith(accounts: [
      const Account(id: 'a', name: 'a', openingBalanceCents: 100)
    ]);
    expect(LedgerData.fromJson(legacy.toJson()).entries.length, 1);
  });
  test(
      'forecast stops paying returns after deficits exhaust the investment base',
      () {
    final d = LedgerData(
        accounts: [account('invest', AssetClass.investment, opening: 10000)]);
    expect(
        forecastAssets(d, DateTime(2024, 1, 4),
            monthlySavings: -15000, months: 2, annualPercent: 0),
        -20000);
    final once = forecastAssets(d, DateTime(2024, 1, 4),
        monthlySavings: -15000, months: 1, annualPercent: 50);
    expect(
        forecastAssets(d, DateTime(2024, 1, 4),
            monthlySavings: -15000, months: 2, annualPercent: 50),
        once - 15000);
    expect(
        () => forecastAssets(d, DateTime(2024),
            monthlySavings: 0, months: 12, annualPercent: double.nan),
        throwsArgumentError);
  });
}
