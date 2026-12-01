import 'package:flutter/material.dart';

import '../controller.dart';
import '../finance.dart';
import '../finance_widgets.dart';
import '../inventory.dart';

String _date(DateTime day) => dateKey(day);
String _signed(int value) => value > 0 ? '+${money(value)}' : money(value);

/// The draft and the saved report use the same sign and type for each voucher.
class InventoryEntryTitle extends StatelessWidget {
  const InventoryEntryTitle(
      {super.key, required this.entry, required this.label});
  final LedgerEntry entry;
  final String label;
  @override
  Widget build(BuildContext context) {
    final amount = entry.valuationCents != null
        ? money(entry.valuationCents!)
        : switch (entry.kind) {
            EntryKind.transfer => money(entry.amountCents),
            EntryKind.expense => signedAmount(-entry.amountCents, symbol: true),
            _ => signedAmount(entry.amountCents, symbol: true),
          };
    return Text.rich(TextSpan(children: [
      TextSpan(text: '$label　'),
      TextSpan(
          text: amount,
          style: TextStyle(
              color: financeTokens(context).neutral,
              fontFeatures: const [FontFeature.tabularFigures()])),
    ]));
  }
}

class _AmountLine extends StatelessWidget {
  const _AmountLine(this.label, this.amount, {this.signed = false, this.color});
  final Color? color;
  final String label;
  final int? amount;
  final bool signed;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: RecorderLayout.row),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
              width: double.infinity,
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: RecorderLayout.gap,
                overflowSpacing: RecorderLayout.gap,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodyMedium),
                  Text(
                      amount == null
                          ? '—'
                          : signed
                              ? _signed(amount!)
                              : money(amount!),
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: color,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      )),
                ],
              )),
        ),
      );
}

/// The final preview and the frozen receipt render the same metrics.
class InventorySummary extends StatelessWidget {
  const InventorySummary(
      {super.key,
      required this.metrics,
      required this.goals,
      required this.date,
      this.partial = false,
      this.hasUnclassified = false,
      this.previousDate});
  final InventoryMetrics metrics;
  final List<InventoryGoal> goals;
  final bool partial, hasUnclassified;
  final DateTime date;
  final DateTime? previousDate;

  @override
  Widget build(BuildContext context) {
    final m = metrics;
    final muted = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FinanceMetric(
          caption: m.netCents < 0 ? '盘点日净资产（CNY）' : '盘点日净资产',
          prefix: m.netCents < 0 ? null : '¥',
          value: money(m.netCents, symbol: false),
          foot: Text('截至 ${_date(date)}${partial ? ' · 含未核对账户账面值' : ''}',
              style: muted)),
      const SizedBox(height: RecorderLayout.headingGap),
      _AmountLine(hasUnclassified ? '已分类资产' : '总资产', m.assetCents),
      _AmountLine(hasUnclassified ? '已分类负债' : '总负债', m.debtCents),
      if (hasUnclassified || m.unclassifiedCents != 0)
        _AmountLine('待分类账户净额', m.unclassifiedCents),
      _AmountLine('可支配资产', m.spendableCents),
      if (!m.covered) Text('部分账户缺少历史期初，盘点日账面比较资料不全。', style: muted),
      const FinanceSection('期间变化'),
      if (previousDate == null)
        Text('这是此日期前的首次盘点，将作为以后比较的起点。', style: muted)
      else
        Text(
            '${_date(DateTime(previousDate!.year, previousDate!.month, previousDate!.day + 1))} 至 ${_date(date)}',
            style: muted),
      _AmountLine('实际净资产增长', m.growthCents, signed: true),
      if (previousDate != null && m.growthCents == null)
        Text('缺少两次可比的完整盘点，暂不能确认实际增长。', style: muted),
      _AmountLine('实际储蓄', m.netSavingsCents, signed: true),
      _AmountLine('投资收益', m.investmentCents,
          signed: true, color: financePerformance(context, m.investmentCents)),
      _AmountLine('现金净流量', m.cashNetCents, signed: true),
      if (m.incomeCents != null && m.consumptionCents != null ||
          m.cashInCents != null && m.cashOutCents != null)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('查看计算明细'),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          children: [
            if (m.incomeCents != null && m.consumptionCents != null)
              Text.rich(TextSpan(style: muted, children: [
                const TextSpan(text: '实际储蓄 = 非投资收入 '),
                TextSpan(
                    text: money(m.incomeCents!),
                    style: TextStyle(
                        color: m.incomeCents! > 0
                            ? financeIncome(context)
                            : financeTokens(context).neutral)),
                const TextSpan(text: ' − 按月摊销后的消费 '),
                TextSpan(
                    text: money(m.consumptionCents!),
                    style: TextStyle(
                        color: m.consumptionCents! > 0
                            ? financeExpense(context)
                            : financeTokens(context).neutral)),
              ])),
            if (m.cashInCents != null && m.cashOutCents != null)
              Text(
                  '现金净流量 = 流入 ${money(m.cashInCents!)} − 流出 ${money(m.cashOutCents!)}',
                  style: muted),
          ],
        ),
      if (goals.isNotEmpty) ...[
        const FinanceSection('历史预留目标（只读）'),
        for (final goal in goals)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(goal.name,
                      style: Theme.of(context).textTheme.titleSmall),
                  Text(
                      '已预留 ${money(goal.reservedCents)} / ${money(goal.targetCents)}'),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                      value: goal.progress.clamp(0, 1).toDouble(),
                      semanticsLabel: goal.name),
                  if (!goal.fundingKnown)
                    Text('该日期缺少目标账户的可用余额记录。', style: muted)
                  else if (goal.accountShortfallCents > 0)
                    Text('该账户余额低于预留总额 ${money(goal.accountShortfallCents)}',
                        style: muted),
                ]),
          ),
      ],
    ]);
  }
}

class InventoryHistoryScreen extends StatefulWidget {
  const InventoryHistoryScreen({super.key, required this.controller});
  final LedgerController controller;
  @override
  State<InventoryHistoryScreen> createState() => _InventoryHistoryState();
}

class _InventoryHistoryState extends State<InventoryHistoryScreen> {
  static const pageSize = 25;
  final records = <InventoryReport>[];
  bool busy = false, more = true;
  Object? error;
  @override
  void initState() {
    super.initState();
    fetch();
  }

  Future<void> fetch() async {
    if (busy || !more) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final rows = await widget.controller
          .inventoryHistory(limit: pageSize, offset: records.length);
      if (!mounted) return;
      setState(() {
        records.addAll(rows);
        more = rows.length == pageSize;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('盘点记录')),
        body: FinancePanel(
            child: ListView.builder(
          padding: RecorderLayout.page,
          itemCount: records.length + 1,
          itemBuilder: (context, index) {
            if (index == records.length) {
              if (busy)
                return const Center(
                    child: Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator()));
              if (error != null)
                return Column(children: [
                  Text('读取盘点记录失败。\n$error'),
                  TextButton(onPressed: fetch, child: const Text('重试'))
                ]);
              if (records.isEmpty)
                return const Padding(
                    padding: EdgeInsets.only(top: 24),
                    child: Text('还没有已完成的资产盘点。完成后可在这里查看当时的余额和差额处理。'));
              return more
                  ? TextButton(onPressed: fetch, child: const Text('加载更早的盘点'))
                  : const SizedBox.shrink();
            }
            final report = records[index];
            final count = report.rows.where((r) => r.reviewed).length;
            return ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: RecorderLayout.detailRow,
              title: Text(_date(report.date)),
              subtitle: Text(
                  '${report.complete ? '完整盘点' : '部分盘点'} · $count/${report.rows.length} 个账户\n净资产 ${money(report.metrics.netCents)}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                  builder: (_) => InventoryReportScreen(report: report))),
            );
          },
        )),
      );
}

class InventoryReportScreen extends StatelessWidget {
  const InventoryReportScreen({super.key, required this.report});
  final InventoryReport report;

  @override
  Widget build(BuildContext context) {
    final count = report.rows.where((r) => r.reviewed).length;
    final names = {for (final row in report.rows) row.accountId: row.name};
    final entries = {for (final entry in report.entries) entry.id: entry};
    final priorValues = {
      for (final entry in report.replacedEntries) entry.id: entry.valuationCents
    };
    final submitted = report.completedAt.toLocal();
    return Scaffold(
      appBar: AppBar(title: const Text('盘点详情')),
      body: FinancePanel(
          child: ListView(
        padding: RecorderLayout.page,
        children: [
          Row(children: [
            Icon(Icons.task_alt_outlined,
                color: financeAccent(context), size: 20),
            const SizedBox(width: 8),
            Expanded(
                child: Text(
                    '${report.complete ? '完整盘点' : '部分盘点'} · 已核对 $count/${report.rows.length} 个账户',
                    style: Theme.of(context).textTheme.titleSmall)),
          ]),
          const SizedBox(height: 4),
          Text(
              '已入账 · ${_date(submitted)} ${TimeOfDay.fromDateTime(submitted).format(context)}',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: financeTokens(context).muted)),
          const SizedBox(height: RecorderLayout.sectionGap),
          InventorySummary(
              metrics: report.metrics,
              goals: report.goals,
              date: report.date,
              partial: !report.complete,
              hasUnclassified: report.rows
                  .any((row) => row.assetClass == AssetClass.unclassified),
              previousDate: report.previousDate),
          const FinanceSection('账户核对明细'),
          for (final row in report.rows)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              minTileHeight: RecorderLayout.detailRow,
              childrenPadding:
                  const EdgeInsets.only(bottom: RecorderLayout.headingGap),
              title: Text(row.name),
              subtitle: Text(row.reviewed
                  ? '已核对 · ${money(row.actualCents!)}'
                  : '未盘点 · 沿用账面 ${money(row.projectedCents)}'),
              children: [
                if (row.differenceCents != null &&
                    row.differenceCents != 0) ...[
                  _AmountLine('核对前账面余额', row.bookCents),
                  _AmountLine('实际余额', row.actualCents),
                  _AmountLine('盘点差额', row.differenceCents, signed: true),
                ],
                Align(
                    alignment: Alignment.centerLeft,
                    child: Text(row.resolution)),
                if (row.assetClass == AssetClass.investment)
                  Align(
                      alignment: Alignment.centerLeft,
                      child: Text(row.valuationDate == null
                          ? '无历史估值记录'
                          : '最近估值 ${_date(row.valuationDate!)}${row.staleValuation ? ' · 估值已过期' : ''}')),
                for (final id in row.entryIds)
                  if (entries[id] case final e?)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: InventoryEntryTitle(
                          entry: e,
                          label:
                              e.valuationCents != null ? '期末估值' : e.category),
                      subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text([
                              _date(e.date),
                              if (priorValues[id] case final original?)
                                '同日原估值 ${money(original)}',
                              if (e.toAccountId != null)
                                '${names[e.accountId] ?? e.accountId} → ${names[e.toAccountId] ?? e.toAccountId}',
                              if (e.note.isNotEmpty) e.note,
                            ].join(' · ')),
                            if (report.valuationGains[id] case final gain?)
                              Text('该笔估值损益 ${_signed(gain)}',
                                  style: TextStyle(
                                      color:
                                          financePerformance(context, gain))),
                          ]),
                    ),
              ],
            ),
        ],
      )),
    );
  }
}
