import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/finance_export.dart';
import 'package:zxc4finance/record_export.dart';

void main() {
  test(
      'February Markdown reconciles amortization, linked refunds, interest and excluded original payments',
      () {
    final start = DateTime(2024, 2), end = DateTime(2024, 2, 29);
    final january = DateTime(2024);
    Account account(String id, AssetClass type, int opening) => Account(
          id: id,
          name: id,
          openingBalanceCents: opening,
          openingDate: january,
          classHistory: [AccountPolicy(january, type)],
        );
    // January prepaid 9,000.01; February's usual 3,000 amortization leaves
    // 3,000.01 outstanding. Returning 3,500.01 also reverses 500 of expense.
    final data = LedgerData.fromJson(LedgerData(accounts: [
      account('银行', AssetClass.cash, 1000000),
      account('预付', AssetClass.prepaid, 0),
      account('贷款', AssetClass.liability, -10000),
    ], entries: [
      LedgerEntry(
          id: 'rent',
          accountId: '银行',
          toAccountId: '预付',
          date: DateTime(2024, 1, 4),
          kind: EntryKind.transfer,
          amountCents: 900001,
          category: '居住',
          financeType: FinanceType.prepayment,
          firstServiceMonth: january,
          prepaymentMonths: 3),
      LedgerEntry(
          id: 'purchase',
          accountId: '银行',
          date: DateTime(2024, 1, 20),
          kind: EntryKind.expense,
          amountCents: 3000,
          category: '餐饮'),
      LedgerEntry(
          id: 'salary',
          accountId: '银行',
          date: DateTime(2024, 2, 3),
          kind: EntryKind.income,
          amountCents: 100000,
          category: '工资'),
      LedgerEntry(
          id: 'loan',
          accountId: '银行',
          toAccountId: '贷款',
          date: DateTime(2024, 2, 8),
          kind: EntryKind.transfer,
          amountCents: 10000,
          category: '偿还借款',
          financeType: FinanceType.movement,
          extraExpenseCents: 500),
      LedgerEntry(
          id: 'item-refund',
          accountId: '银行',
          date: DateTime(2024, 2, 10),
          kind: EntryKind.income,
          amountCents: 1000,
          category: '原路退回',
          refundOf: 'purchase'),
      LedgerEntry(
          id: 'rent-refund',
          accountId: '银行',
          date: DateTime(2024, 2, 15),
          kind: EntryKind.income,
          amountCents: 350001,
          category: '房租退回',
          refundOf: 'rent'),
    ]).toJson());
    final options = RecordExportOptions(
        start: start,
        end: end,
        scope: RecordExportScope.ledger,
        accountNames: true);
    expect(financeExportEntries(data, options).map((entry) => entry.id),
        contains('rent'));

    for (final excludeRent in [false, true]) {
      final selected =
          options.copyWith(excludedEntries: excludeRent ? {'rent'} : {});
      final includedIds = data.entries
          .map((entry) => entry.id)
          .where((id) => !selected.excludedEntries.contains(id))
          .toSet();
      final summary = financePeriod(data, start, end, entryIds: includedIds);
      final document = buildFinanceDocument(data, selected, generatedAt: end);
      final markdown = recordExportMarkdown(document);
      expect(summary.incomeCents, 100000);
      expect(summary.consumptionCents, excludeRent ? -50500 : 249500);
      expect(summary.cashInCents, 451001);
      expect(summary.cashOutCents, 10500);
      expect(summary.netSavingsCents, excludeRent ? 150500 : -149500);
      expect(document.incomeCents, summary.incomeCents);
      expect(document.expenseCents, summary.consumptionCents);
      for (final metric in [
        ('非投资收入', summary.incomeCents),
        ('实际消费', summary.consumptionCents),
        ('净储蓄', summary.netSavingsCents),
        ('投资净损益', summary.investmentCents),
        ('现金流入', summary.cashInCents),
        ('现金流出', summary.cashOutCents),
        ('净流量', summary.cashNetCents),
      ]) {
        expect(markdown, contains('${metric.$1} ${money(metric.$2)}'));
      }
      expect(markdown, contains('另付利息 ${money(500)}'));
      expect(markdown, contains('退款 · 原路退回'));
      expect(markdown, contains('退款 · 房租退回'));
      expect(markdown, contains('当期实际消费变动 ${money(-50000)}'));
      expect(markdown, contains('当期实际消费变动 ${money(-1000)}'));
      expect(
          markdown,
          excludeRent
              ? isNot(contains('月度分摊'))
              : contains('居住 · 月度分摊 ${money(300000)}'));
      expect(markdown,
          excludeRent ? isNot(contains('原付款日')) : contains('原付款日 2024-01-04'));
      expect(document.entryCount, excludeRent ? 4 : 5);
    }
  });
}
