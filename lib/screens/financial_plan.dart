import 'package:flutter/material.dart';

import '../amount_typography.dart';
import '../controller.dart';
import '../finance.dart';
import '../finance_widgets.dart';
import '../financial_plan.dart';

const _amountFigures = [FontFeature.tabularFigures()];

String? _annualPercentage(int actual, int? target, AnnualTargetBasis basis) {
  if (target == null || target <= 0) return null;
  final percent = (actual < 0 ? 0 : actual) * 100 / target;
  return basis == AnnualTargetBasis.netAssets
      ? percent.toStringAsFixed(1)
      : percent.round().toString();
}

String _annualActualText(FinancialPlanSummary summary) =>
    switch (summary.netAssetEvidence) {
      NetAssetEvidence.missing => '暂无账户余额',
      null when summary.recordedMonths.isEmpty => '暂无收支记录',
      _ => money(summary.annualProgressCents),
    };

class FinancialPlanOverview extends StatelessWidget {
  const FinancialPlanOverview({
    super.key,
    required this.controller,
    required this.today,
    this.summary,
  });

  final LedgerController controller;
  final DateTime today;
  final FinancialPlanSummary? summary;

  @override
  Widget build(BuildContext context) {
    final data = controller.data;
    final settings = data.financialPlans[today.year];
    final summary = this.summary ??
        financialPlanSummary(
          data,
          settings,
          today,
          asOf: today,
        );
    final tone = financeTokens(context);
    final text = Theme.of(context).textTheme;
    final target = summary.annualTargetCents;
    final basis = summary.annualTargetBasis;
    final targetsAssets = basis == AnnualTargetBasis.netAssets;
    final actual = summary.annualProgressCents;
    final heading = targetsAssets ? '年底净资产目标' : '年度储蓄计划';
    final actualLabel = targetsAssets ? '当前净资产' : '已记录净储蓄';
    final canCompare = summary.canCompareAnnualTarget;
    final incomplete = summary.netAssetEvidence == NetAssetEvidence.incomplete;
    final actualText = _annualActualText(summary);
    final progress =
        canCompare ? _annualPercentage(actual, target, basis) : null;
    final remaining = summary.remainingSpendingCents;
    final budgetLabel = switch (remaining) {
      null => '本月消费预算尚未设置',
      < 0 => '预计超出本月预算 ${money(remaining.abs())}',
      _ => '本月预计剩余消费预算 ${money(remaining)}',
    };
    final targetLabel = target == null ? '未设年度目标' : '年度目标 ${money(target)}';
    void open() {
      openFinancialPlan(context, controller, today);
    }

    final actualStyle =
        text.bodySmall!.copyWith(color: tone.ink, fontWeight: FontWeight.w600);
    final targetStyle = text.bodySmall!
        .copyWith(color: tone.muted, fontWeight: FontWeight.w400);
    return Semantics(
      key: const ValueKey('financial-plan-overview'),
      button: true,
      excludeSemantics: true,
      label: '$heading，$actualLabel $actualText，$targetLabel'
          '${incomplete ? '，期初待核对' : ''}'
          '${progress == null ? '' : '，已完成 $progress%'}，$budgetLabel',
      hint: settings == null || settings.isEmpty ? '设置计划' : '打开计划明细',
      onTap: open,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: open,
          excludeFromSemantics: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 15, 22, 17),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OverflowBar(
                    spacing: 8,
                    overflowSpacing: 4,
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.start,
                    children: [
                      Text(heading,
                          style: text.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                            child: Text.rich(
                                TextSpan(children: [
                                  inlineAmounts(actualText, actualStyle),
                                  inlineAmounts(
                                      target == null
                                          ? ' · 未设年度目标'
                                          : ' / ${money(target)}',
                                      targetStyle),
                                ]),
                                style: text.bodySmall)),
                        Icon(Icons.chevron_right_rounded,
                            size: 17, color: tone.muted),
                      ]),
                    ],
                  ),
                  if (incomplete)
                    Text('已记录账面净资产 · 期初待核对',
                        style: text.bodySmall?.copyWith(color: tone.muted)),
                  if (canCompare && target != null && target > 0) ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                          child: _AnnualProgress(
                              actual: actual, target: target, basis: basis)),
                      const SizedBox(width: 8),
                      Text('$progress%',
                          style: amountStyle(
                              text.labelSmall!.copyWith(color: tone.muted))),
                    ]),
                  ],
                ]),
          ),
        ),
      ),
    );
  }
}

class _AnnualProgress extends StatelessWidget {
  const _AnnualProgress({
    required this.actual,
    required this.target,
    required this.basis,
  });

  final int actual;
  final int target;
  final AnnualTargetBasis basis;

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
        value: fractionOf(actual, target),
        minHeight: 4,
        borderRadius: RecorderLayout.radius,
        backgroundColor: financeTokens(context).line,
        semanticsLabel:
            basis == AnnualTargetBasis.netAssets ? '年底净资产进度' : '年度储蓄进度',
      );
}

Future<void> openFinancialPlan(
  BuildContext context,
  LedgerController controller,
  DateTime month,
) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _PlanSheet(controller: controller, month: month),
    );

class _PlanSheet extends StatefulWidget {
  const _PlanSheet({required this.controller, required this.month});

  final LedgerController controller;
  final DateTime month;

  @override
  State<_PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<_PlanSheet> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _annual;
  late final TextEditingController _fixed;
  late final TextEditingController _income;
  late AnnualTargetBasis _annualTargetBasis;
  late bool _editing;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final settings = widget.controller.data.financialPlans[widget.month.year];
    _editing = settings == null || settings.isEmpty;
    _annualTargetBasis =
        settings?.annualTargetBasis ?? AnnualTargetBasis.netSavings;
    _annual = TextEditingController(text: _input(settings?.annualTargetCents));
    _fixed =
        TextEditingController(text: _input(settings?.fixedMonthlySavingsCents));
    _income = TextEditingController(
        text: _input(settings?.expectedMonthlyIncomeCents));
  }

  @override
  void dispose() {
    _annual.dispose();
    _fixed.dispose();
    _income.dispose();
    super.dispose();
  }

  String _input(int? cents) =>
      cents == null ? '' : money(cents, symbol: false).replaceAll(',', '');

  Future<void> _save() async {
    if (_saving || _form.currentState?.validate() != true) return;
    final settings = FinancialPlanSettings(
      year: widget.month.year,
      annualTargetBasis: _annualTargetBasis,
      annualTargetCents: parseMoney(_annual.text),
      fixedMonthlySavingsCents: parseMoney(_fixed.text),
      expectedMonthlyIncomeCents: parseMoney(_income.text),
    );
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.update((data) {
        final updated = Map<int, FinancialPlanSettings>.of(data.financialPlans);
        if (settings.isEmpty) {
          updated.remove(settings.year);
        } else {
          updated[settings.year] = settings;
        }
        return data.copyWith(financialPlans: updated);
      });
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '未能保存计划，请重试。';
        });
      }
    }
  }

  Widget _amountField(
    String label,
    TextEditingController controller, {
    TextInputAction inputAction = TextInputAction.next,
  }) =>
      TextFormField(
        controller: controller,
        enabled: !_saving,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textInputAction: inputAction,
        decoration: InputDecoration(labelText: label, prefixText: '¥ '),
        validator: (value) {
          if ((value ?? '').trim().isEmpty) return null;
          final cents = parseMoney(value!);
          return cents == null || cents < 0 ? '请输入非负金额，最多两位小数' : null;
        },
      );

  @override
  Widget build(BuildContext context) {
    final data = widget.controller.data;
    final month = widget.month;
    final summary = financialPlanSummary(
      data,
      data.financialPlans[month.year],
      month,
      asOf: month,
    );
    final text = Theme.of(context).textTheme;
    final tone = financeTokens(context);
    final targetsAssets = _annualTargetBasis == AnnualTargetBasis.netAssets;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: RecorderLayout.formPage,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child:
                            Text('${month.year} 年度计划', style: text.titleLarge),
                      ),
                    ),
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _editing = !_editing),
                      child: Text(_editing ? '查看明细' : '调整计划'),
                    ),
                  ],
                ),
                const SizedBox(height: RecorderLayout.headingGap),
                if (_editing) ...[
                  Semantics(
                    label: '年度目标口径',
                    child: SegmentedButton<AnnualTargetBasis>(
                      segments: const [
                        ButtonSegment(
                          value: AnnualTargetBasis.netSavings,
                          label: Text('今年净储蓄'),
                        ),
                        ButtonSegment(
                          value: AnnualTargetBasis.netAssets,
                          label: Text('年底净资产'),
                        ),
                      ],
                      selected: {_annualTargetBasis},
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: RecorderLayout.gap),
                        ),
                        textStyle: WidgetStateProperty.resolveWith(
                            (states) => text.labelLarge?.copyWith(
                                  fontWeight:
                                      states.contains(WidgetState.selected)
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                )),
                      ),
                      onSelectionChanged: _saving
                          ? null
                          : (selection) => setState(
                                () => _annualTargetBasis = selection.single,
                              ),
                    ),
                  ),
                  const SizedBox(height: RecorderLayout.headingGap),
                  _amountField(
                    targetsAssets ? '年底净资产目标（可选）' : '年度储蓄目标（可选）',
                    _annual,
                  ),
                  const SizedBox(height: RecorderLayout.headingGap),
                  _amountField('固定月储蓄额（可选）', _fixed),
                  const SizedBox(height: RecorderLayout.headingGap),
                  _amountField(
                    '预计月收入（可选）',
                    _income,
                    inputAction: TextInputAction.done,
                  ),
                  const SizedBox(height: RecorderLayout.gap),
                  Text(
                    targetsAssets
                        ? '净资产含公积金。月度消费预算按固定月储蓄额计算。'
                        : '留空固定月储蓄额时采用建议金额。预计月收入可按固定收入估算。',
                    style: text.bodySmall?.copyWith(color: tone.muted),
                  ),
                  if (_error case final message?)
                    Padding(
                      padding: const EdgeInsets.only(top: RecorderLayout.gap),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          style: TextStyle(color: tone.negative),
                        ),
                      ),
                    ),
                  const SizedBox(height: RecorderLayout.headingGap),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton(
                      onPressed:
                          _saving || widget.controller.saving ? null : _save,
                      child: Text(_saving ? '正在保存…' : '保存计划'),
                    ),
                  ),
                ] else
                  _PlanSummary(
                    summary: summary,
                    data: data,
                    month: month,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlanSummary extends StatelessWidget {
  const _PlanSummary({
    required this.summary,
    required this.data,
    required this.month,
  });

  final FinancialPlanSummary summary;
  final LedgerData data;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final tone = financeTokens(context);
    final text = Theme.of(context).textTheme;
    final target = summary.annualTargetCents;
    final basis = summary.annualTargetBasis;
    final targetsAssets = basis == AnnualTargetBasis.netAssets;
    final actual = summary.annualProgressCents;
    final canCompare = summary.canCompareAnnualTarget;
    final incomplete = summary.netAssetEvidence == NetAssetEvidence.incomplete;
    final hasMonth = summary.recordedMonths.contains(month.month);
    final percent =
        canCompare ? _annualPercentage(actual, target, basis) : null;
    final annualRemaining = summary.annualRemainingCents;
    final remaining = summary.remainingSpendingCents;
    final expected = summary.expectedMonthlyIncomeCents;
    final planned = summary.plannedMonthlySavingsCents;
    final difference = summary.monthSavingsDifferenceCents;
    final secondary = text.bodySmall
        ?.copyWith(color: tone.muted, fontFeatures: _amountFigures);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
            incomplete
                ? '已记录账面净资产 · 期初待核对'
                : targetsAssets
                    ? '当前净资产（含公积金）'
                    : '年度已记录净储蓄',
            style: secondary),
        const SizedBox(height: RecorderLayout.gap / 2),
        Text.rich(
          TextSpan(
            text: _annualActualText(summary),
            style: text.headlineMedium?.copyWith(fontFeatures: _amountFigures),
            children: [
              if (target != null)
                TextSpan(
                  text: ' / ${money(target)}',
                  style: text.bodyLarge?.copyWith(color: tone.muted),
                ),
            ],
          ),
        ),
        const SizedBox(height: RecorderLayout.gap),
        if (canCompare && target != null && target > 0) ...[
          _AnnualProgress(actual: actual, target: target, basis: basis),
          const SizedBox(height: RecorderLayout.gap),
        ],
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: RecorderLayout.gap,
          runSpacing: RecorderLayout.gap / 2,
          children: [
            Text(
              target == null
                  ? '未设年度目标'
                  : switch (summary.netAssetEvidence) {
                      NetAssetEvidence.missing => '建立账户后核对目标进度',
                      NetAssetEvidence.incomplete => '核对期初后可确定目标差额',
                      _ when !canCompare => '待有收支记录后核对进度',
                      _ => '距年度目标 ${money(annualRemaining!)}',
                    },
              style: secondary,
            ),
            if (percent != null) Text('已完成 $percent%', style: secondary),
            if (!targetsAssets &&
                summary.recordedMonths.length < summary.elapsedMonths)
              Text(
                  '截至 ${summary.elapsedMonths} 月，${summary.recordedMonths.length} 个月有收支记录',
                  style: secondary),
          ],
        ),
        const SizedBox(height: RecorderLayout.sectionGap),
        FinanceMetric(
          caption: '本月预计剩余消费预算',
          value: remaining == null ? '—' : money(remaining),
          valueColor: (remaining ?? 0) < 0 ? tone.warning : tone.ink,
        ),
        const SizedBox(height: RecorderLayout.gap),
        if (remaining == null || expected == null)
          Text('设置预计收入后可估算', style: secondary)
        else ...[
          if (remaining < 0)
            Text('预计超出本月预算', style: secondary?.copyWith(color: tone.warning)),
          const SizedBox(height: RecorderLayout.gap),
          _BudgetBreakdown(
            expected: expected,
            planned: planned ?? 0,
            used: summary.usedSpendingCents,
          ),
        ],
        const SizedBox(height: RecorderLayout.headingGap),
        Wrap(
          spacing: RecorderLayout.headingGap,
          runSpacing: RecorderLayout.gap / 2,
          children: [
            if (remaining == null && planned != null)
              Text('本月储蓄计划 ${money(planned)}', style: secondary),
            Text(
                hasMonth
                    ? '本月实际净储蓄 ${money(summary.monthActualSavingsCents)}'
                    : '本月暂无收支记录',
                style: secondary),
            if (hasMonth && difference != null)
              Text(
                difference < 0 ? '距月计划还差 ${money(-difference)}' : '已达本月储蓄计划',
                style: secondary,
              ),
          ],
        ),
        const SizedBox(height: RecorderLayout.headingGap),
        ExpansionTile(
          title: const Text('查看计算口径'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          textColor: tone.ink,
          collapsedTextColor: tone.muted,
          iconColor: tone.muted,
          collapsedIconColor: tone.muted,
          children: [
            _PlanCalculation(summary: summary, data: data, month: month)
          ],
        ),
      ],
    );
  }
}

class _BudgetBreakdown extends StatelessWidget {
  const _BudgetBreakdown({
    required this.expected,
    required this.planned,
    required this.used,
  });

  final int expected;
  final int planned;
  final int used;

  @override
  Widget build(BuildContext context) {
    final tone = financeTokens(context);
    final text = Theme.of(context).textTheme;
    final plannedPart = planned.clamp(0, expected).toInt();
    final usedPart = used.clamp(0, expected - plannedPart).toInt();
    final parts = [
      (
        label: '本月储蓄计划',
        amount: planned,
        proportion: plannedPart,
        color: tone.scheme.primary,
      ),
      (
        label: '已用消费额度',
        amount: used,
        proportion: usedPart,
        color: tone.muted,
      ),
      (
        label: '预计剩余',
        amount: null,
        proportion: expected - plannedPart - usedPart,
        color: tone.line,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '预计收入 ${money(expected)}',
          style: text.bodySmall
              ?.copyWith(color: tone.muted, fontFeatures: _amountFigures),
        ),
        const SizedBox(height: RecorderLayout.gap),
        if (expected > 0 && used >= 0)
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: RecorderLayout.radius,
              child: SizedBox(
                height: RecorderLayout.gap,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final part in parts)
                      if (part.proportion > 0)
                        Expanded(
                          flex: part.proportion,
                          child: ColoredBox(color: part.color),
                        ),
                  ],
                ),
              ),
            ),
          )
        else if (used < 0)
          Text('已用额度含本月退款抵减',
              style: text.bodySmall?.copyWith(color: tone.muted)),
        const SizedBox(height: RecorderLayout.gap),
        Wrap(
          spacing: RecorderLayout.headingGap,
          runSpacing: RecorderLayout.gap,
          children: [
            for (final part in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 6),
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: part.color,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(part.label,
                          style: text.bodySmall?.copyWith(color: tone.muted)),
                      if (part.amount case final amount?)
                        Text(
                          money(amount),
                          style: text.bodyMedium?.copyWith(
                            fontFeatures: _amountFigures,
                            color: tone.ink,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _PlanCalculation extends StatelessWidget {
  const _PlanCalculation({
    required this.summary,
    required this.data,
    required this.month,
  });

  final FinancialPlanSummary summary;
  final LedgerData data;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final finance = financeMonth(data, month, asOf: month);
    final spending = summary.expectedMonthlyIncomeCents;
    final planned = summary.plannedMonthlySavingsCents;
    final difference = summary.monthSavingsDifferenceCents;
    final tone = financeTokens(context);
    final text = Theme.of(context).textTheme;
    final secondary = text.bodySmall?.copyWith(color: tone.muted);
    final hasMonth = summary.recordedMonths.contains(month.month);
    final bookSavings = finance.netSavingsCents;
    final restrictedIncomeDifference =
        bookSavings - summary.monthActualSavingsCents;
    final facts = <(String, int?)>[
      ('本月预计收入', spending),
      ('预计可用于消费', spending == null ? null : spending - (planned ?? 0)),
      ('全账本净储蓄', hasMonth ? bookSavings : null),
      if (restrictedIncomeDifference != 0)
        ('非现金类已分类账户收入', restrictedIncomeDifference),
      ('本月实际净储蓄', hasMonth ? summary.monthActualSavingsCents : null),
      if (hasMonth && difference != null) ('实际与计划差额', difference),
      ('账本实际消费', finance.consumptionCents),
      ('可支配现金', summary.liquidCashCents),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: RecorderLayout.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '预计剩余消费预算 = 预计收入 − 计划储蓄 − 已用消费额度。'
            '未设储蓄计划时按零计算。',
            style: secondary,
          ),
          const SizedBox(height: RecorderLayout.gap),
          for (final (label, amount) in facts)
            Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: RecorderLayout.gap / 2),
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: RecorderLayout.gap,
                overflowAlignment: OverflowBarAlignment.start,
                children: [
                  Text(label),
                  Text(
                    amount == null ? '—' : money(amount),
                    style: const TextStyle(fontFeatures: _amountFigures),
                  ),
                ],
              ),
            ),
          Text('计划口径采用现金及历史待分类账户的收入减实际消费；直接计入公积金等受限账户的收入只计入全账本。',
              style: secondary),
          if (summary.recordedMonths.length < summary.elapsedMonths)
            Text('缺少收支记录的月份没有实绩可核对，年度建议按现有记录估算。', style: secondary),
          for (final item in summary.budgetDifferences)
            Text(
                '${dateKey(item.date)} · ${item.entry.note.trim().isEmpty ? item.entry.category : item.entry.note} · ${switch (item.kind) {
                  BudgetDifferenceKind.prepayment => '预付占用',
                  BudgetDifferenceKind.allocation => '分摊已于付款月计入',
                  BudgetDifferenceKind.refund => '退款释放',
                  BudgetDifferenceKind.terminationWriteOff => '终止核销仅计账本消费',
                  BudgetDifferenceKind.recognizedRefund => '退款已冲减账本消费',
                  BudgetDifferenceKind.principal => '还款本金',
                }} ${money(item.cents)}',
                style: secondary),
          if (summary.budgetDifferences.isNotEmpty)
            Text(
                '账本实际消费 ${money(finance.consumptionCents)} ＋ 上述调整 ＝ 已用消费额度 ${money(summary.usedSpendingCents)}。',
                style: secondary),
        ],
      ),
    );
  }
}
