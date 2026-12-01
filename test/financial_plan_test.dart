import 'package:flutter_test/flutter_test.dart';

import '../lib/finance.dart';
import '../lib/financial_plan.dart';

Account account(String id, AssetClass type, {int opening = 0}) => Account(
      id: id,
      name: id,
      openingBalanceCents: opening,
      openingDate: DateTime(2025),
      classHistory: [AccountPolicy(DateTime(2025), type)],
    );

LedgerEntry entry(
  String id,
  String account,
  EntryKind kind,
  int amount,
  DateTime date, {
  String? to,
  FinanceType type = FinanceType.standard,
  String? refund,
  DateTime? serviceMonth,
  int months = 0,
  int interest = 0,
  int? valuation,
  String? recurringKey,
}) =>
    LedgerEntry(
      id: id,
      accountId: account,
      toAccountId: to,
      kind: kind,
      amountCents: amount,
      date: date,
      category: '测试',
      financeType: type,
      refundOf: refund,
      firstServiceMonth: serviceMonth,
      prepaymentMonths: months,
      extraExpenseCents: interest,
      valuationCents: valuation,
      recurringKey: recurringKey,
    );

void main() {
  test('year target uses realized savings and includes the current month', () {
    final data = LedgerData(accounts: [
      account('bank', AssetClass.cash, opening: 30000),
      account('housing', AssetClass.housingFund),
      account('invest', AssetClass.investment),
      account('loan', AssetClass.liability),
      account('old', AssetClass.unclassified),
    ], entries: [
      entry('salary', 'bank', EntryKind.income, 10000, DateTime(2026, 10, 2)),
      entry('cost', 'bank', EntryKind.expense, 2000, DateTime(2026, 10, 3)),
      entry('old', 'old', EntryKind.income, 1000, DateTime(2026, 10, 4)),
      entry(
          'housing', 'housing', EntryKind.income, 7000, DateTime(2026, 10, 5)),
      entry(
          'valuation', 'invest', EntryKind.adjustment, 0, DateTime(2026, 10, 6),
          type: FinanceType.investmentReturn, valuation: 20000),
      entry('borrow', 'loan', EntryKind.transfer, 1000, DateTime(2026, 11),
          to: 'bank', type: FinanceType.movement),
      entry('future', 'bank', EntryKind.income, 60000, DateTime(2026, 11, 2)),
      entry('last-year', 'bank', EntryKind.income, 100000, DateTime(2025, 12)),
    ]);
    final november = financialPlanSummary(
      data,
      const FinancialPlanSettings(year: 2026, annualTargetCents: 10101),
      DateTime(2026, 11),
      asOf: DateTime(2026, 11, 1, 19),
    );
    expect(november.yearActualSavingsCents, 9000);
    expect(november.annualTargetBasis, AnnualTargetBasis.netSavings);
    expect(november.annualProgressCents, 9000);
    expect(november.annualRemainingCents, 1101);
    expect(november.recommendedMonthlySavingsCents, 551);
    expect(november.plannedMonthlySavingsCents, 551);
    expect(november.monthActualSavingsCents, 0);
    expect(november.monthSavingsDifferenceCents, -551);
    expect(november.liquidCashCents, 139000);
  });

  test('net assets include existing balances and debt at the year cutoff', () {
    final data = LedgerData(
      accounts: [
        account('bank', AssetClass.cash, opening: 3000000),
        account('housing', AssetClass.housingFund, opening: 600000),
        account('investment', AssetClass.investment, opening: 700000),
        account('old', AssetClass.unclassified, opening: 200000),
        account('loan', AssetClass.liability, opening: -500000),
      ],
      entries: [
        entry(
            'salary', 'bank', EntryKind.income, 800000, DateTime(2026, 12, 2)),
        entry('cost', 'bank', EntryKind.expense, 400000, DateTime(2026, 12, 3)),
        entry('valuation', 'investment', EntryKind.adjustment, 0,
            DateTime(2026, 12, 4),
            type: FinanceType.investmentReturn, valuation: 1000000),
        entry('future', 'bank', EntryKind.income, 600000, DateTime(2027, 1, 2)),
      ],
    );
    const assetPlan = FinancialPlanSettings(
      year: 2026,
      annualTargetBasis: AnnualTargetBasis.netAssets,
      annualTargetCents: 5000000,
      fixedMonthlySavingsCents: 300000,
      expectedMonthlyIncomeCents: 800000,
    );
    const savingsPlan = FinancialPlanSettings(
      year: 2026,
      annualTargetCents: 5000000,
      fixedMonthlySavingsCents: 300000,
      expectedMonthlyIncomeCents: 800000,
    );
    final period = DateTime(2026, 12);
    final today = DateTime(2026, 12, 4);
    final assets = financialPlanSummary(data, assetPlan, period, asOf: today);
    final savings =
        financialPlanSummary(data, savingsPlan, period, asOf: today);
    expect(assets.annualTargetBasis, AnnualTargetBasis.netAssets);
    expect(assets.annualProgressCents, 4700000);
    expect(assets.annualRemainingCents, 300000);
    expect(assets.liquidCashCents, 3400000);
    expect(assets.yearActualSavingsCents, savings.yearActualSavingsCents);
    expect(assets.monthActualSavingsCents, savings.monthActualSavingsCents);
    expect(assets.plannedMonthlySavingsCents, 300000);
    expect(assets.remainingSpendingCents, 100000);
    expect(assets.remainingSpendingCents, savings.remainingSpendingCents);
    expect(assets.recommendedMonthlySavingsCents, isNull);
    final closedYear = financialPlanSummary(data, assetPlan, period,
        asOf: DateTime(2027, 1, 10));
    expect(closedYear.annualProgressCents, assets.annualProgressCents);
  });

  test('asset gap alone does not create a monthly savings plan', () {
    final data = LedgerData(accounts: [
      account('checking', AssetClass.cash, opening: 4000000),
    ]);
    final summary = financialPlanSummary(
      data,
      const FinancialPlanSettings(
        year: 2026,
        annualTargetBasis: AnnualTargetBasis.netAssets,
        annualTargetCents: 5000000,
        expectedMonthlyIncomeCents: 800000,
      ),
      DateTime(2026, 12),
      asOf: DateTime(2026, 12, 1),
    );
    expect(summary.annualRemainingCents, 1000000);
    expect(summary.recommendedMonthlySavingsCents, isNull);
    expect(summary.plannedMonthlySavingsCents, isNull);
    expect(summary.monthSavingsDifferenceCents, isNull);
    expect(summary.remainingSpendingCents, 800000);
  });

  test('fixed monthly override and explicit zero forecast survive year roll',
      () {
    final data = LedgerData(
      accounts: [account('bank', AssetClass.cash, opening: -400)],
      entries: [
        entry(
            'expense', 'bank', EntryKind.expense, 1000, DateTime(2026, 12, 30)),
      ],
    );
    const plan = FinancialPlanSettings(
      year: 2026,
      annualTargetCents: 12000,
      fixedMonthlySavingsCents: 500,
      expectedMonthlyIncomeCents: 0,
    );
    final december = financialPlanSummary(data, plan, DateTime(2026, 12),
        asOf: DateTime(2026, 12, 31));
    expect(december.recommendedMonthlySavingsCents, 12000);
    expect(december.plannedMonthlySavingsCents, 500);
    expect(december.monthSavingsDifferenceCents, -1500);
    expect(december.remainingSpendingCents, -1500);
    expect(december.liquidCashCents, -1400);
    final afterYear = financialPlanSummary(data, plan, DateTime(2026, 12),
        asOf: DateTime(2027));
    expect(afterYear.recommendedMonthlySavingsCents, isNull);
    expect(afterYear.plannedMonthlySavingsCents, 500);
    final nextYear = financialPlanSummary(data, plan, DateTime(2027, 1),
        asOf: DateTime(2027));
    expect(nextYear.annualTargetCents, isNull);
    expect(nextYear.plannedMonthlySavingsCents, isNull);
    expect(nextYear.remainingSpendingCents, isNull);
  });

  test('the monthly total does not spend the same savings twice', () {
    final data = LedgerData(
      accounts: [account('bank', AssetClass.cash)],
      entries: [
        entry(
            'income', 'bank', EntryKind.income, 100000, DateTime(2026, 12, 1)),
        entry(
            'expense', 'bank', EntryKind.expense, 20000, DateTime(2026, 12, 2)),
      ],
    );
    final summary = financialPlanSummary(
      data,
      const FinancialPlanSettings(
        year: 2026,
        annualTargetCents: 100000,
        expectedMonthlyIncomeCents: 100000,
      ),
      DateTime(2026, 12),
      asOf: DateTime(2026, 12, 10),
    );
    expect(summary.annualRemainingCents, 20000);
    expect(summary.monthActualSavingsCents, 80000);
    expect(summary.recommendedMonthlySavingsCents, 100000);
    expect(summary.remainingSpendingCents, -20000);
  });

  test('prepay budget follows cash timing without charging amortization', () {
    final data = LedgerData(accounts: [
      account('bank', AssetClass.cash, opening: 100000),
      account('rent', AssetClass.prepaid),
      account('other', AssetClass.restricted),
    ], entries: [
      entry('rent', 'bank', EntryKind.transfer, 90000, DateTime(2026, 1, 5),
          to: 'rent',
          type: FinanceType.prepayment,
          serviceMonth: DateTime(2026),
          months: 3),
      entry(
          'cash-return', 'bank', EntryKind.income, 10000, DateTime(2026, 2, 2),
          refund: 'rent'),
      entry('noncash-return', 'other', EntryKind.income, 2000,
          DateTime(2026, 2, 3),
          refund: 'rent'),
    ]);
    const plan =
        FinancialPlanSettings(year: 2026, expectedMonthlyIncomeCents: 100000);
    final january = financialPlanSummary(data, plan, DateTime(2026),
        asOf: DateTime(2026, 1, 31));
    expect(january.monthActualSavingsCents, -30000);
    expect(january.usedSpendingCents, 90000);
    expect(january.remainingSpendingCents, 10000);
    final february = financialPlanSummary(data, plan, DateTime(2026, 2),
        asOf: DateTime(2026, 2, 28));
    expect(february.monthActualSavingsCents, -30000);
    expect(february.usedSpendingCents, -10000);
    expect(february.remainingSpendingCents, 110000);
  });

  test(
      'known credit purchases and separately paid loan principal do not overlap',
      () {
    final data = LedgerData(accounts: [
      account('bank', AssetClass.cash, opening: 100000),
      account('card', AssetClass.liability, opening: -1000),
      account('loan', AssetClass.liability),
      account('receivable', AssetClass.receivable),
      account('invest', AssetClass.investment),
      account('cash2', AssetClass.cash),
    ], entries: [
      entry('credit', 'card', EntryKind.expense, 4000, DateTime(2025, 12, 28)),
      entry('credit-current', 'card', EntryKind.expense, 2300,
          DateTime(2026, 1, 2)),
      entry('card-paid', 'bank', EntryKind.transfer, 7300, DateTime(2026, 1, 4),
          to: 'card', type: FinanceType.movement, interest: 500),
      entry('borrow', 'loan', EntryKind.transfer, 16000, DateTime(2026, 1, 8),
          to: 'bank', type: FinanceType.movement),
      entry(
          'loan-paid', 'bank', EntryKind.transfer, 1500, DateTime(2026, 1, 10),
          to: 'loan', type: FinanceType.movement),
      entry('advance', 'bank', EntryKind.transfer, 2000, DateTime(2026, 1, 11),
          to: 'receivable', type: FinanceType.movement),
      entry('collect', 'receivable', EntryKind.transfer, 2000,
          DateTime(2026, 1, 12),
          to: 'bank', type: FinanceType.movement),
      entry('invest', 'bank', EntryKind.transfer, 2000, DateTime(2026, 1, 12),
          to: 'invest', type: FinanceType.movement),
      entry(
          'cash move', 'bank', EntryKind.transfer, 3000, DateTime(2026, 1, 13),
          to: 'cash2'),
    ]);
    final summary = financialPlanSummary(data, null, DateTime(2026),
        asOf: DateTime(2026, 1, 31));
    expect(summary.monthActualSavingsCents, -2800);
    expect(summary.usedSpendingCents, 2300 + 500 + 1000 + 1500);
    expect(summary.liquidCashCents, 104700);
  });

  test('recurring forecast respects schedule, suppressed dates and cash class',
      () {
    RecurringRule income(String id, String account, int amount, DateTime start,
            {RepeatUnit unit = RepeatUnit.monthly, bool enabled = true}) =>
        RecurringRule(
          id: id,
          name: id,
          kind: EntryKind.income,
          amountCents: amount,
          accountId: account,
          category: '工资',
          unit: unit,
          startDate: start,
          processedThrough: DateTime(2026, 2, 15),
          enabled: enabled,
        );
    final data = LedgerData(accounts: [
      account('bank', AssetClass.cash),
      account('housing', AssetClass.housingFund),
    ], entries: [
      entry('posted', 'bank', EntryKind.income, 10000, DateTime(2026, 2, 5),
          recurringKey: 'part:2026-02-05'),
    ], rules: [
      income('part', 'bank', 10000, DateTime(2026, 1, 5)),
      income('salary', 'bank', 25000, DateTime(2026, 1, 31)),
      income('weekly', 'bank', 2000, DateTime(2026, 2, 1),
          unit: RepeatUnit.weekly),
      income('housing', 'housing', 4000, DateTime(2026, 1, 31)),
      income('disabled', 'bank', 7000, DateTime(2026, 1, 5), enabled: false),
    ], suppressedRecurringKeys: [
      'weekly:2026-02-08',
    ]);
    final february = financialPlanSummary(data, null, DateTime(2026, 2),
        asOf: DateTime(2026, 2, 10));
    expect(february.expectedMonthlyIncomeCents, 10000 + 25000 + 6000);
    expect(february.monthActualSavingsCents, 10000);
    expect(february.liquidCashCents, 10000);
  });
}
