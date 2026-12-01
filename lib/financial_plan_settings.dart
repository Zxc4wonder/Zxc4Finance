enum AnnualTargetBasis { netSavings, netAssets }

class FinancialPlanSettings {
  const FinancialPlanSettings({
    required this.year,
    this.annualTargetBasis = AnnualTargetBasis.netSavings,
    this.annualTargetCents,
    this.fixedMonthlySavingsCents,
    this.expectedMonthlyIncomeCents,
  });

  final int year;
  final AnnualTargetBasis annualTargetBasis;
  final int? annualTargetCents;
  final int? fixedMonthlySavingsCents;
  final int? expectedMonthlyIncomeCents;

  bool get isEmpty =>
      annualTargetBasis == AnnualTargetBasis.netSavings &&
      annualTargetCents == null &&
      fixedMonthlySavingsCents == null &&
      expectedMonthlyIncomeCents == null;

  Map<String, Object> toJson() => {
        'year': year,
        if (annualTargetBasis != AnnualTargetBasis.netSavings)
          'annualTargetBasis': annualTargetBasis.name,
        if (annualTargetCents != null) 'annualTargetCents': annualTargetCents!,
        if (fixedMonthlySavingsCents != null)
          'fixedMonthlySavingsCents': fixedMonthlySavingsCents!,
        if (expectedMonthlyIncomeCents != null)
          'expectedMonthlyIncomeCents': expectedMonthlyIncomeCents!,
      };
}
