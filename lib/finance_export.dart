import 'brand.dart';
import 'finance.dart';
import 'record_export.dart';

List<LedgerEntry> financeExportEntries(
    LedgerData data, RecordExportOptions options) {
  final rows = financeRows(data, options.start, options.end);
  final entries = {for (final row in rows) row.entry.id: row.entry};
  return entries.values.toList()
    ..sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate != 0 ? byDate : a.id.compareTo(b.id);
    });
}

RecordExportDocument buildFinanceDocument(
    LedgerData data, RecordExportOptions options,
    {DateTime? generatedAt}) {
  if (options.end.isBefore(options.start)) {
    throw const FormatException('结束日期不能早于开始日期。');
  }
  final ids = {
    for (final entry in data.entries)
      if (!options.excludedEntries.contains(entry.id)) entry.id
  };
  final rows = financeRows(data, options.start, options.end, entryIds: ids);
  final summary =
      financePeriod(data, options.start, options.end, entryIds: ids);
  final names = {for (final a in data.accounts) a.id: a.name};
  final blocks = <RecordExportBlock>[];
  void line(String text, [int level = 0]) =>
      blocks.add(RecordExportBlock(text, level: level));
  line('$appName 财务账本', 1);
  line('${dateKey(options.start)} 至 ${dateKey(options.end)} · 人民币 CNY');
  line('生成于 ${(generatedAt ?? DateTime.now()).toIso8601String()}');
  if (options.question.trim().isNotEmpty) line(options.question.trim());
  line('期间汇总', 2);
  line(
      '非投资收入 ${money(summary.incomeCents)}　实际消费 ${money(summary.consumptionCents)}');
  line(
      '净储蓄 ${money(summary.netSavingsCents)}　投资净损益 ${money(summary.investmentCents)}');
  line(
      '现金流入 ${money(summary.cashInCents)}　现金流出 ${money(summary.cashOutCents)}　净流量 ${money(summary.cashNetCents)}');
  String? day;
  var days = 0;
  for (final row in rows) {
    final date = dateKey(row.date);
    if (day != date) {
      day = date;
      days++;
      line(date, 2);
    }
    final entry = row.entry;
    if (row.allocated) {
      line('${row.category} · 月度分摊 ${money(row.consumptionCents)}');
      line('原付款日 ${dateKey(entry.date)}');
    } else {
      final label = entry.refundOf != null
          ? (entry.terminatePrepayment ? '预付终止' : '退款')
          : switch (entry.financeType) {
              FinanceType.prepayment => '预付',
              FinanceType.investmentReturn =>
                entry.valuationCents != null ? '投资估值' : '投资损益',
              _ => switch (entry.kind) {
                  EntryKind.expense => '支出',
                  EntryKind.income => '收入',
                  EntryKind.transfer => '转账',
                  EntryKind.adjustment => '余额校准',
                },
            };
      final amount = entry.valuationCents ?? entry.amountCents;
      line('$label · ${entry.category}  ${money(amount)}');
      if (entry.refundOf != null && row.consumptionCents != 0) {
        line('当期实际消费变动 ${money(row.consumptionCents)}');
      }
      if (entry.valuationCents != null) {
        line('本次估值损益 ${money(row.investmentCents)}');
      }
      if (entry.extraExpenseCents != 0)
        line('另付利息 ${money(entry.extraExpenseCents)}');
    }
    if (options.accountNames && row.legs.isNotEmpty) {
      line(row.legs.entries
          .map((e) => '${names[e.key] ?? e.key} ${money(e.value)}')
          .join('，'));
    }
    if (options.entryNotes && entry.note.isNotEmpty) line(entry.note);
  }
  if (rows.isEmpty) line('所选日期及筛选范围内没有财务记录。');
  return RecordExportDocument(
      options: options,
      blocks: blocks,
      photos: const [],
      dayCount: days,
      entryCount: rows.map((r) => r.entry.id).toSet().length,
      noteCount: 0,
      stateCount: 0,
      eventCount: 0,
      incomeCents: summary.incomeCents,
      expenseCents: summary.consumptionCents);
}
