import 'dart:math' as math;

import 'finance.dart';

enum NetAssetEvidence { missing, incomplete, covered }

enum BudgetDifferenceKind {
  prepayment,
  allocation,
  refund,
  terminationWriteOff,
  recognizedRefund,
  principal
}

typedef BudgetDifference = ({
  DateTime date,
  LedgerEntry entry,
  BudgetDifferenceKind kind,
  int cents,
});

class FinancialPlanSummary {
  const FinancialPlanSummary({
    required this.yearActualSavingsCents,
    required this.recordedMonths,
    required this.elapsedMonths,
    required this.budgetDifferences,
    required this.annualTargetBasis,
    required this.netAssetEvidence,
    required this.annualProgressCents,
    required this.annualTargetCents,
    required this.annualRemainingCents,
    required this.recommendedMonthlySavingsCents,
    required this.plannedMonthlySavingsCents,
    required this.monthActualSavingsCents,
    required this.monthSavingsDifferenceCents,
    required this.expectedMonthlyIncomeCents,
    required this.usedSpendingCents,
    required this.remainingSpendingCents,
    required this.liquidCashCents,
  });

  final int yearActualSavingsCents;
  final Set<int> recordedMonths;
  final int elapsedMonths;
  final List<BudgetDifference> budgetDifferences;
  final AnnualTargetBasis annualTargetBasis;
  final NetAssetEvidence? netAssetEvidence;
  bool get canCompareAnnualTarget => netAssetEvidence == null
      ? recordedMonths.isNotEmpty
      : netAssetEvidence == NetAssetEvidence.covered;
  final int annualProgressCents;
  final int? annualTargetCents;
  final int? annualRemainingCents;
  final int? recommendedMonthlySavingsCents;
  final int? plannedMonthlySavingsCents;
  final int monthActualSavingsCents;
  final int? monthSavingsDifferenceCents;
  final int? expectedMonthlyIncomeCents;
  final int usedSpendingCents;
  final int? remainingSpendingCents;
  final int liquidCashCents;
}

FinancialPlanSummary financialPlanSummary(
  LedgerData data,
  FinancialPlanSettings? settings,
  DateTime month, {
  DateTime? asOf,
}) {
  final cutoff = dateOnly(asOf ?? DateTime.now());
  final yearEnd = DateTime(month.year, 12, 31);
  final end = cutoff.isBefore(yearEnd) ? cutoff : yearEnd;
  final monthStart = DateTime(month.year, month.month);
  final monthEnd = DateTime(month.year, month.month + 1, 0);
  final plan = settings?.year == month.year ? settings : null;
  final accounts = {for (final account in data.accounts) account.id: account};
  AssetClass accountClass(String? id, DateTime date) {
    final account = accounts[id];
    return account == null
        ? AssetClass.unclassified
        : assetClassAt(account, date);
  }

  final recordedMonths = <int>{};
  final budgetDifferences = <BudgetDifference>[];
  var yearActual = 0;
  var actualBeforeMonth = 0;
  var monthActual = 0;
  var usedSpending = 0;
  if (end.year >= month.year) {
    // Keep earlier entries in the replay so a card payment cannot charge an
    // already budgeted credit purchase again, even across calendar years.
    final entries = {for (final entry in data.entries) entry.id: entry};
    final liabilities = {
      for (final account in data.accounts)
        if (account.classHistory
            .any((policy) => policy.assetClass == AssetClass.liability))
          account.id: _BudgetLiability(account.openingBalanceCents),
    };
    for (final row in financeRows(data, DateTime(1), end)) {
      final entry = row.entry;
      final accountType = accountClass(entry.accountId, row.date);
      final inMonth =
          !row.date.isBefore(monthStart) && !row.date.isAfter(monthEnd);
      if (row.date.year == month.year) {
        // Unclassified earned income preserves older imported ledgers.
        final income = accountType == AssetClass.cash ||
                accountType == AssetClass.unclassified
            ? row.incomeCents
            : 0;
        if (contributesToSavings(row.incomeCents, row.consumptionCents)) {
          recordedMonths.add(row.date.month);
        }
        final savings = income - row.consumptionCents;
        yearActual += savings;
        if (row.date.isBefore(monthStart)) actualBeforeMonth += savings;
        if (inMonth) monthActual += savings;
      }
      if (row.date.isAfter(monthEnd)) continue;
      final original = entries[entry.refundOf];
      final prepaymentRefund = original?.financeType == FinanceType.prepayment;
      final charge = switch (entry.financeType) {
        _ when row.allocated => 0,
        _ when prepaymentRefund => accountType == AssetClass.liability &&
                accountClass(original!.accountId, original.date) ==
                    AssetClass.liability
            ? -entry.amountCents
            : -math.max(0, row.cashNetCents),
        FinanceType.prepayment => accountType == AssetClass.liability
            ? entry.amountCents
            : math.max(0, -row.cashNetCents),
        _ => row.consumptionCents,
      };
      void addDifference(BudgetDifferenceKind kind, int cents) {
        if (cents != 0) {
          budgetDifferences
              .add((date: row.date, entry: entry, kind: kind, cents: cents));
        }
      }

      if (inMonth) {
        usedSpending += charge;
        final delta = charge - row.consumptionCents;
        if (delta != 0) {
          if (prepaymentRefund) {
            // Returning money releases budget. A termination write-off or a
            // refund of consumed service also changes book consumption.
            addDifference(BudgetDifferenceKind.refund, charge);
            addDifference(
                row.consumptionCents > 0
                    ? BudgetDifferenceKind.terminationWriteOff
                    : BudgetDifferenceKind.recognizedRefund,
                -row.consumptionCents);
          } else {
            addDifference(
                row.allocated
                    ? BudgetDifferenceKind.allocation
                    : BudgetDifferenceKind.prepayment,
                delta);
          }
        }
      }
      final cashRepayment = entry.kind == EntryKind.transfer &&
          entry.financeType != FinanceType.prepayment &&
          accountType == AssetClass.cash &&
          accountClass(entry.toAccountId, row.date) == AssetClass.liability;
      for (final leg in row.legs.entries) {
        final liability = liabilities[leg.key];
        if (liability == null) continue;
        final isLiability =
            accountClass(leg.key, row.date) == AssetClass.liability;
        final unmatchedPrincipal = liability.apply(
          leg.value,
          isLiability: isLiability,
          countedCharge: leg.key == entry.accountId ? math.max(0, charge) : 0,
          isRefund: entry.refundOf != null,
        );
        if (inMonth && cashRepayment && leg.key == entry.toAccountId) {
          usedSpending += unmatchedPrincipal;
          addDifference(BudgetDifferenceKind.principal, unmatchedPrincipal);
        }
      }
    }
  }

  final annualTarget = plan?.annualTargetCents;
  final basis = plan?.annualTargetBasis ?? AnnualTargetBasis.netSavings;
  var progress = yearActual;
  NetAssetEvidence? netAssetEvidence;
  if (basis == AnnualTargetBasis.netAssets) {
    final position = assetPosition(data, end);
    progress = position.netCents;
    netAssetEvidence = position.covered
        ? NetAssetEvidence.covered
        : data.accounts.any(
                (a) => a.openingDate == null || !a.openingDate!.isAfter(end))
            ? NetAssetEvidence.incomplete
            : NetAssetEvidence.missing;
  }
  final remaining = annualTarget == null ||
          netAssetEvidence != null &&
              netAssetEvidence != NetAssetEvidence.covered
      ? null
      : math.max(0, annualTarget - progress);
  final monthsRemaining = month.year < cutoff.year ? 0 : 13 - month.month;
  // The recommendation is the total for the selected month. Using that month's
  // actual savings here would let consumption use up those savings again.
  final recommended = basis == AnnualTargetBasis.netAssets ||
          annualTarget == null ||
          monthsRemaining == 0
      ? null
      : (math.max(0, annualTarget - actualBeforeMonth) + monthsRemaining - 1) ~/
          monthsRemaining;
  final planned = plan?.fixedMonthlySavingsCents ?? recommended;
  final expected = plan?.expectedMonthlyIncomeCents ??
      _recurringCashIncome(data, accounts, monthStart, monthEnd);
  return FinancialPlanSummary(
    yearActualSavingsCents: yearActual,
    recordedMonths: Set.unmodifiable(recordedMonths),
    elapsedMonths: end.year == month.year ? end.month : 0,
    budgetDifferences: List.unmodifiable(budgetDifferences),
    annualTargetBasis: basis,
    netAssetEvidence: netAssetEvidence,
    annualProgressCents: progress,
    annualTargetCents: annualTarget,
    annualRemainingCents: remaining,
    recommendedMonthlySavingsCents: recommended,
    plannedMonthlySavingsCents: planned,
    monthActualSavingsCents: monthActual,
    monthSavingsDifferenceCents: planned == null ? null : monthActual - planned,
    expectedMonthlyIncomeCents: expected,
    usedSpendingCents: usedSpending,
    remainingSpendingCents:
        expected == null ? null : expected - (planned ?? 0) - usedSpending,
    liquidCashCents: assetPosition(data, cutoff).spendableCents,
  );
}

int? _recurringCashIncome(
  LedgerData data,
  Map<String, Account> accounts,
  DateTime monthStart,
  DateTime monthEnd,
) {
  final suppressed = data.suppressedRecurringKeys.toSet();
  int? income;
  for (final rule in data.rules) {
    final account = accounts[rule.accountId];
    if (!rule.enabled || rule.kind != EntryKind.income || account == null) {
      continue;
    }
    for (final date in recurringDates(rule, monthStart, monthEnd)) {
      if (assetClassAt(account, date) != AssetClass.cash ||
          (account.openingDate?.isAfter(date) ?? false) ||
          suppressed.contains('${rule.id}:${dateKey(date)}')) {
        continue;
      }
      income = (income ?? 0) + rule.amountCents;
    }
  }
  return income;
}

/// Only the debt actually retired by a payment can consume cash budget.
/// Prefer the unexplained balance when there is no purchase-level linkage.
class _BudgetLiability {
  _BudgetLiability(this.balance);

  int balance;
  int countedDebt = 0;

  int apply(
    int change, {
    required bool isLiability,
    required int countedCharge,
    required bool isRefund,
  }) {
    final previousDebt = math.max(0, -balance);
    balance += change;
    countedDebt = math.min(countedDebt, previousDebt);
    if (!isLiability) {
      countedDebt = 0;
      return 0;
    }
    final debtChange = math.max(0, -balance) - previousDebt;
    if (debtChange >= 0) {
      countedDebt += math.min(debtChange, countedCharge);
      return 0;
    }
    final paid = -debtChange;
    final countedPaid = isRefund
        ? math.min(countedDebt, paid)
        : math.max(0, paid - (previousDebt - countedDebt));
    countedDebt -= countedPaid;
    return paid - countedPaid;
  }
}
