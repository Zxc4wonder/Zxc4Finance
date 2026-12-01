import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../amount_typography.dart';
import '../controller.dart';
import '../finance.dart';
import '../finance_widgets.dart';
import '../financial_plan.dart';
import 'finance_tools.dart';

class FinancialAnalysis extends StatelessWidget {
  const FinancialAnalysis({
    super.key,
    required this.controller,
    required this.month,
    this.onEdit,
  });
  final LedgerController controller;
  final DateTime month;
  final ValueChanged<LedgerEntry>? onEdit;

  void _moneyDetail(
    BuildContext context,
    String title,
    List<MapEntry<String, int>> lines, {
    Color? Function(MapEntry<String, int>)? amountColor,
    ValueChanged<String>? onSelect,
    String? note,
  }) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
        children: [
          Text(title, style: Theme.of(sheet).textTheme.titleLarge),
          const SizedBox(height: 10),
          if (note != null)
            for (final paragraph in note.split('\n'))
              if (paragraph.isNotEmpty) Text(paragraph),
          for (final row in lines)
            FinanceAmountTile(
              title: Text(row.key),
              amount: Text(displayAmount(money(row.value)),
                  semanticsLabel: money(row.value),
                  style: amountStyle(TextStyle(color: amountColor?.call(row)))),
              onTap: onSelect == null
                  ? null
                  : () {
                      Navigator.pop(sheet);
                      onSelect(row.key);
                    },
            ),
        ],
      ),
    );
  }

  void _categoryEntries(BuildContext context, String category) {
    final first = DateTime(month.year, month.month);
    final last = DateTime(month.year, month.month + 1, 0);
    final today = dateOnly(DateTime.now());
    final rows =
        financeRows(controller.data, first, last.isBefore(today) ? last : today)
            .where(
              (row) => row.category == category && row.consumptionCents != 0,
            )
            .toList()
            .reversed
            .toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        itemCount: rows.length + 1,
        itemBuilder: (ctx, index) {
          if (index == 0)
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '${month.month} 月 · $category',
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
            );
          final row = rows[index - 1], e = row.entry;
          return FinanceAmountTile(
            title: Text(e.note.isEmpty ? category : e.note),
            amount: Text(displayAmount(money(row.consumptionCents)),
                semanticsLabel: money(row.consumptionCents),
                style: amountStyle(const TextStyle())),
            subtitle: Text(
              '${dateKey(row.date)}${row.allocated ? ' · 按月分摊' : e.refundOf != null ? ' · 退款冲减' : ''}',
            ),
            onTap: onEdit == null
                ? null
                : () {
                    Navigator.pop(sheet);
                    onEdit!(e);
                  },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = controller.data, today = dateOnly(DateTime.now());
    final current = financeMonth(data, month, asOf: today);
    final selectedMonth = DateTime(month.year, month.month);
    final thisMonth = DateTime(today.year, today.month);
    FinancialPlanSummary? comparisonFor(DateTime period) {
      final settings = data.financialPlans[period.year];
      if (settings == null || period.isAfter(thisMonth)) return null;
      if (settings.fixedMonthlySavingsCents == null &&
          (settings.annualTargetCents == null || period.year < today.year)) {
        return null;
      }
      return financialPlanSummary(data, settings, period, asOf: today);
    }

    final plan = comparisonFor(selectedMonth);
    final planned = plan?.plannedMonthlySavingsCents;
    final difference = plan?.monthSavingsDifferenceCents;
    final details = current.categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final positive = details.where((c) => c.value > 0).toList();
    final adjustments = details
        .where((c) => c.value < 0)
        .fold<int>(0, (sum, c) => sum + c.value);
    final months = [
      for (var i = 5; i >= 0; i--) DateTime(month.year, month.month - i),
    ].where((m) => m.year >= 1).toList();
    final points = <_SavingsPoint>[];
    for (final m in months) {
      final report = financeMonth(data, m, asOf: today);
      final recorded = report.hasSavingsRecords;
      final future = m.isAfter(thisMonth);
      final monthSettings = data.financialPlans[m.year];
      final monthPlan = m == selectedMonth ? plan : comparisonFor(m);
      final comparison = monthPlan?.plannedMonthlySavingsCents;
      points.add((
        month: m,
        actual: recorded
            ? (comparison != null
                ? monthPlan!.monthActualSavingsCents
                : report.netSavingsCents)
            : null,
        plan: comparison,
        future: future,
        planEstimate: comparison != null &&
            monthSettings?.fixedMonthlySavingsCents == null,
      ));
    }
    final hasActual = points.last.actual != null;
    final faint = Theme.of(context).colorScheme.onSurfaceVariant;
    final theme = Theme.of(context);
    final metric = Theme(
      data: theme.copyWith(
          textTheme: theme.textTheme.copyWith(
        displaySmall: theme.textTheme.displaySmall?.copyWith(fontSize: 36),
        titleSmall: theme.textTheme.bodySmall,
      )),
      child: FinanceMetric(
        caption: '实际净储蓄',
        amountTypography: true,
        value: hasActual ? money(current.netSavingsCents) : '—',
        valueColor: hasActual && current.netSavingsCents < 0
            ? financeExpense(context)
            : null,
      ),
    );
    final planText = planned == null
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('本月计划',
                  style: theme.textTheme.labelSmall?.copyWith(color: faint)),
              Text(displayAmount(money(planned)),
                  semanticsLabel: money(planned),
                  style: amountStyle(theme.textTheme.titleSmall!),
                  textAlign: TextAlign.end),
              if (hasActual && difference != null)
                Text.rich(
                    inlineAmounts(
                        switch (difference) {
                          < 0 => '少 ${money(difference.abs())}',
                          > 0 => '多 ${money(difference)}',
                          _ => '已达计划',
                        },
                        theme.textTheme.labelSmall!.copyWith(color: faint)),
                    textAlign: TextAlign.end),
            ],
          );
    final first = months.first;
    final range = first.year == selectedMonth.year
        ? '${first.month}—${selectedMonth.month}月'
        : '${first.year}.${first.month}—${selectedMonth.year}.${selectedMonth.month}';

    return FinancePanel(
      child: ListView(
        key: PageStorageKey('finance-analysis-${month.year}-${month.month}'),
        padding:
            const EdgeInsets.fromLTRB(20, 8, 20, RecorderLayout.bottomInset),
        children: [
          LayoutBuilder(builder: (context, box) {
            if (planText == null) return metric;
            if (box.maxWidth < 310 ||
                MediaQuery.textScalerOf(context).scale(14) > 20) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    metric,
                    const SizedBox(height: 6),
                    Align(alignment: Alignment.centerRight, child: planText)
                  ]);
            }
            return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(flex: 3, child: metric),
              const SizedBox(width: 10),
              Flexible(
                  flex: 2,
                  child:
                      Align(alignment: Alignment.bottomRight, child: planText)),
            ]);
          }),
          const SizedBox(height: 8),
          if (!hasActual)
            Text(selectedMonth.isAfter(thisMonth) ? '尚未到所选月份。' : '本月尚无实际储蓄记录。',
                style: theme.textTheme.bodySmall?.copyWith(color: faint))
          else
            Text.rich(inlineAmounts(
                '收入 ${money(current.incomeCents)}  −  实际消费 ${money(current.consumptionCents)}',
                theme.textTheme.bodySmall!.copyWith(color: faint),
                numbers: theme.textTheme.bodySmall!
                    .copyWith(color: theme.colorScheme.onSurface))),
          if (hasActual &&
              planned != null &&
              plan!.monthActualSavingsCents != current.netSavingsCents)
            Text.rich(inlineAmounts(
                '计划口径实际 ${money(plan.monthActualSavingsCents)}',
                theme.textTheme.bodySmall!.copyWith(color: faint))),
          const SizedBox(height: 16),
          const Divider(height: 1),
          _SectionHeading('月度储蓄趋势',
              trailing: Text(range,
                  style: theme.textTheme.bodySmall?.copyWith(color: faint))),
          if (points
              .every((point) => point.actual == null && point.plan == null))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(
                '记下收入或消费后，可在这里比较每月净储蓄。',
                style: TextStyle(color: faint),
              ),
            )
          else
            _SavingsBars(
              key: ValueKey(selectedMonth),
              points: points,
              selectedMonth: selectedMonth,
              onSelect: (point) {
                final r = financeMonth(data, point.month, asOf: today);
                _moneyDetail(
                  context,
                  '${point.month.year} 年 ${point.month.month} 月',
                  [
                    if (point.actual != null) ...[
                      MapEntry('收入', r.incomeCents),
                      MapEntry('实际消费', r.consumptionCents),
                      MapEntry('净储蓄', r.netSavingsCents),
                      if (point.actual != r.netSavingsCents)
                        MapEntry('计划口径实际', point.actual!),
                    ],
                    if (point.plan != null) MapEntry('储蓄计划', point.plan!),
                  ],
                  note: [
                    if (point.actual == null) '该月暂无实际储蓄记录。',
                    if (point.planEstimate) '计划额按现有年度目标推算。',
                    if (!point.future && point.month.isBefore(thisMonth))
                      point.plan == null
                          ? '未保存该月当时的计划额。'
                          : '历史对比按该年度现有方案重算，修改年度方案会影响此处。',
                  ].join('\n'),
                  amountColor: (row) => switch (row.key) {
                    '收入' => financeIncome(context),
                    '实际消费' when row.value > 0 => financeExpense(context),
                    _ => null,
                  },
                );
              },
            ),
          if (points.any((point) =>
              point.actual != null &&
              point.plan != null &&
              point.actual !=
                  financeMonth(data, point.month, asOf: today).netSavingsCents))
            Padding(
              padding: const EdgeInsets.only(top: RecorderLayout.gap),
              child: Text('有计划的月份按计划口径比较实际储蓄。',
                  style: TextStyle(color: faint, fontSize: 12)),
            ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          _SectionHeading(
            '消费结构',
            trailing: details.isNotEmpty
                ? IconButton(
                    tooltip: '查看分类金额',
                    icon: const Icon(Icons.chevron_right, size: 19),
                    onPressed: () => _moneyDetail(
                      context,
                      '消费分类',
                      details,
                      onSelect: (c) => _categoryEntries(context, c),
                    ),
                  )
                : null,
          ),
          if (positive.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text.rich(inlineAmounts(
                  adjustments < 0
                      ? '本月分类净额为退款，合计 ${money(adjustments)}。'
                      : details.isNotEmpty
                          ? '本月消费已全额冲减，净额为 ${money(0)}。'
                          : '这个月还没有已确认的消费。',
                  TextStyle(color: faint))),
            )
          else
            _ConsumptionBreakdown(
              categories: positive,
              onSelect: (category) => _categoryEntries(context, category),
              onSelectRemaining: (lines) => _moneyDetail(
                context,
                '其余消费分类',
                lines,
                onSelect: (category) => _categoryEntries(context, category),
              ),
            ),
          if (positive.isNotEmpty && adjustments < 0)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text.rich(inlineAmounts(
                    '净退款分类合计 ${money(adjustments)}。占比按正额分类计算。',
                    TextStyle(color: faint, fontSize: 12)))),
          const SizedBox(height: 12),
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: RecorderLayout.row,
            title: const Text('现金流与投资'),
            trailing: Tooltip(
              message: '查看资金变动明细',
              child: Icon(Icons.chevron_right,
                  size: RecorderLayout.icon, color: faint),
            ),
            onTap: () => _moneyDetail(
                context,
                '${month.month} 月资金变动',
                [
                  MapEntry('现金流入', current.cashInCents),
                  MapEntry('现金流出', current.cashOutCents),
                  MapEntry('净现金流', current.cashNetCents),
                  MapEntry('投资收益', current.investmentCents),
                  MapEntry('余额校准', current.adjustmentCents),
                ],
                amountColor: (line) => line.key == '投资收益'
                    ? financePerformance(context, line.value)
                    : null),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: RecorderLayout.row,
            title: const Text('资产增长预测'),
            trailing: Icon(Icons.chevron_right,
                size: RecorderLayout.icon, color: faint),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                  builder: (_) => FinanceToolsScreen(
                      controller: controller, initialTab: 2)),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title, {this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Row(children: [
            Expanded(
                child: Semantics(
                    header: true,
                    child: Text(title,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(
                                fontSize: 17, fontWeight: FontWeight.w600)))),
            if (trailing != null) trailing!,
          ]),
        ),
      );
}

class _ConsumptionBreakdown extends StatelessWidget {
  const _ConsumptionBreakdown({
    required this.categories,
    required this.onSelect,
    required this.onSelectRemaining,
  });

  final List<MapEntry<String, int>> categories;
  final ValueChanged<String> onSelect;
  final ValueChanged<List<MapEntry<String, int>>> onSelectRemaining;

  @override
  Widget build(BuildContext context) {
    final total = categories.fold<int>(0, (sum, row) => sum + row.value);
    final rest = categories.length > 4
        ? categories.sublist(3)
        : const <MapEntry<String, int>>[];
    final rows = [
      ...categories.take(rest.isEmpty ? categories.length : 3),
      if (rest.isNotEmpty)
        MapEntry('其余分类', rest.fold<int>(0, (sum, row) => sum + row.value)),
    ];
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = [
      scheme.primary,
      Color.lerp(scheme.primary, financeChartTones(context)[1], .78)!,
      Color.lerp(scheme.primary, financeChartTones(context)[2], .82)!,
      Color.lerp(scheme.surface, scheme.onSurfaceVariant, .57)!,
    ];
    final priceStyle = amountStyle(theme.textTheme.bodyMedium!);
    final legend = Column(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < rows.length; i++)
        InkWell(
            onTap: () => rest.isNotEmpty && i == rows.length - 1
                ? onSelectRemaining(rest)
                : onSelect(rows[i].key),
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(minHeight: RecorderLayout.control),
              child: LayoutBuilder(builder: (context, box) {
                final label = Row(children: [
                  _Swatch(colors[i]),
                  const SizedBox(width: 7),
                  Expanded(
                      child:
                          Text(rows[i].key, style: theme.textTheme.bodyMedium)),
                ]);
                final amount = displayAmount(money(rows[i].value));
                final figures = Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(amount, textAlign: TextAlign.end, style: priceStyle),
                      Text(_share(rows[i].value, total),
                          style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ])),
                    ]);
                final priceWidth = TextPainter.computeWidth(
                    text: TextSpan(text: amount, style: priceStyle),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context));
                if (priceWidth > box.maxWidth - 70) {
                  return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [label, figures]));
                }
                return Row(children: [
                  Expanded(child: label),
                  const SizedBox(width: 8),
                  figures
                ]);
              }),
            )),
    ]);
    final ring = ExcludeSemantics(
        child: CustomPaint(
      painter: _CompositionRing(rows, colors, theme.scaffoldBackgroundColor),
      child: const SizedBox.expand(),
    ));
    return LayoutBuilder(builder: (context, box) {
      final stacked =
          box.maxWidth < 245 || MediaQuery.textScalerOf(context).scale(14) > 20;
      if (stacked) {
        return Column(children: [
          SizedBox.square(dimension: 84, child: ring),
          legend,
        ]);
      }
      final size = (box.maxWidth * .30).clamp(72.0, 112.0);
      return Row(children: [
        SizedBox.square(dimension: size, child: ring),
        const SizedBox(width: 20),
        Expanded(child: legend),
      ]);
    });
  }

  String _share(int value, int total) {
    if (value == total) return '100%';
    final rounded = (100 * value / total).round();
    return switch (rounded) {
      0 => '<1%',
      100 => '>99%',
      _ => '$rounded%',
    };
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.color);
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox.square(
      dimension: 7,
      child: DecoratedBox(
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(2))));
}

class _CompositionRing extends CustomPainter {
  const _CompositionRing(this.rows, this.colors, this.background);
  final List<MapEntry<String, int>> rows;
  final List<Color> colors;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1;
    final thickness = radius * .31;
    final rect =
        Rect.fromCircle(center: center, radius: radius - thickness / 2);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness;
    final sum = rows.fold<int>(0, (total, row) => total + row.value);
    var angle = -math.pi / 2;
    for (var i = 0; i < rows.length; i++) {
      final sweep = 2 * math.pi * rows[i].value / sum;
      canvas.drawArc(rect, angle, sweep, false, brush..color = colors[i]);
      angle += sweep;
    }
    if (rows.length > 1) {
      angle = -math.pi / 2;
      final divider = Paint()
        ..color = background
        ..strokeWidth = 1.2;
      for (var i = 0; i < rows.length; i++) {
        // Keep very small categories visible at their true angular size.
        final previous = rows[(i + rows.length - 1) % rows.length];
        final shorterFraction = math.min(rows[i].value, previous.value) / sum;
        if (math.pi * rect.width * shorterFraction > 3) {
          final unit = Offset(math.cos(angle), math.sin(angle));
          canvas.drawLine(center + unit * (radius - thickness),
              center + unit * radius, divider);
        }
        angle += 2 * math.pi * rows[i].value / sum;
      }
    }
  }

  @override
  bool shouldRepaint(_CompositionRing old) =>
      old.rows != rows || old.colors != colors || old.background != background;
}

typedef _SavingsPoint = ({
  DateTime month,
  int? actual,
  int? plan,
  bool future,
  bool planEstimate,
});

class _SavingsBars extends StatefulWidget {
  const _SavingsBars({
    super.key,
    required this.points,
    required this.selectedMonth,
    required this.onSelect,
  });
  final List<_SavingsPoint> points;
  final DateTime selectedMonth;
  final ValueChanged<_SavingsPoint> onSelect;

  @override
  State<_SavingsBars> createState() => _SavingsBarsState();
}

class _SavingsBarsState extends State<_SavingsBars> {
  late DateTime selected = widget.selectedMonth;

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    final theme = Theme.of(context), colors = theme.colorScheme;
    final background = theme.scaffoldBackgroundColor;
    final muted = colors.onSurfaceVariant;
    final actualColor = Color.lerp(background, colors.primary,
        theme.brightness == Brightness.light ? .80 : .74)!;
    final negativeColor = financeExpense(context);
    final labelStyle = theme.textTheme.labelSmall!.copyWith(
        color: muted, fontFeatures: const [FontFeature.tabularFigures()]);
    final values = [
      for (final p in points) ...[
        if (p.actual != null) p.actual!,
        if (p.plan != null) p.plan!
      ]
    ];
    final high = values.fold<int>(0, math.max),
        low = values.fold<int>(0, math.min);
    final step = _tickStep(high - low);
    final bottom = -((-low + step - 1) ~/ step) * step;
    final top = ((high + step - 1) ~/ step) * step;
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final sample = TextPainter(
        text: TextSpan(text: '0', style: labelStyle),
        textDirection: direction,
        textScaler: scaler)
      ..layout();
    final labelHeight = sample.height;
    sample.dispose();
    final inset = math.max(6.0, labelHeight / 2);
    const height = 105.0;
    final plotHeight = height + 2 * inset;
    double plotY(int value) =>
        inset +
        (top == bottom ? height / 2 : (top - value) * height / (top - bottom));
    final ticks = {top, bottom, 0}.toList();
    final axisWidth = ticks.fold<double>(
        0,
        (width, value) => math.max(
            width,
            TextPainter.computeWidth(
                text: TextSpan(text: _axisAmount(value), style: labelStyle),
                textDirection: direction,
                textScaler: scaler)));
    final reading = points.firstWhere((p) => p.month == selected);
    final hasPlan = points.any((p) => p.plan != null);
    final fixedPlan =
        hasPlan && points.every((p) => p.plan == points.first.plan);
    final readingValue = reading.actual == null
        ? (reading.future ? '未到该月' : '缺少记录')
        : '实际 ${signedAmount(reading.actual!, symbol: true)}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 14, runSpacing: 4, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          _Swatch(actualColor),
          const SizedBox(width: 5),
          Text('实际储蓄', style: labelStyle),
        ]),
        if (hasPlan)
          Row(mainAxisSize: MainAxisSize.min, children: [
            CustomPaint(
                size: const Size(16, 6), painter: _PlanLine([3.0], muted)),
            const SizedBox(width: 5),
            Text.rich(inlineAmounts(
                fixedPlan ? '计划 ${money(points.first.plan!)}' : '储蓄计划',
                labelStyle)),
          ]),
      ]),
      const SizedBox(height: 4),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(
            child: SizedBox(
                width: axisWidth.ceilToDouble() + 6,
                height: plotHeight,
                child: Stack(children: [
                  for (final value in ticks)
                    if (value == 0 ||
                        (plotY(value) - plotY(0)).abs() >= labelHeight)
                      PositionedDirectional(
                          top: plotY(value) - labelHeight / 2,
                          end: 6,
                          child: Text(_axisAmount(value), style: labelStyle)),
                ]))),
        Expanded(
            child: Stack(children: [
          for (final value in ticks)
            Positioned(
                top: plotY(value),
                left: 0,
                right: 0,
                height: 1,
                child: ColoredBox(
                    color: value == 0
                        ? Color.lerp(background, muted, .55)!
                        : colors.outlineVariant)),
          if (hasPlan)
            Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: plotHeight,
                child: CustomPaint(
                    painter: _PlanLine([
                  for (final p in points) p.plan == null ? null : plotY(p.plan!)
                ], muted))),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final point in points)
              Expanded(
                  child: _monthCell(
                point,
                plotHeight,
                plotY,
                point.actual != null && point.actual! < 0
                    ? negativeColor
                    : point.month == selected
                        ? colors.primary
                        : actualColor,
                background,
                labelStyle,
              )),
          ]),
        ])),
      ]),
      InkWell(
        onTap: reading.future && reading.plan == null
            ? null
            : () => widget.onSelect(reading),
        child: ConstrainedBox(
            constraints:
                const BoxConstraints(minHeight: RecorderLayout.control),
            child: Row(children: [
              Text(
                  '${reading.month.year}.${reading.month.month.toString().padLeft(2, '0')}',
                  style: labelStyle),
              const SizedBox(width: 8),
              Expanded(
                  child: Text.rich(inlineAmounts(
                      readingValue,
                      theme.textTheme.bodySmall!.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface)))),
              if (!reading.future || reading.plan != null)
                Icon(Icons.chevron_right, size: 17, color: muted),
            ])),
      ),
    ]);
  }

  Widget _monthCell(
      _SavingsPoint point,
      double plotHeight,
      double Function(int) plotY,
      Color color,
      Color background,
      TextStyle style) {
    final actual = point.actual;
    final live = !point.future || point.plan != null;
    final label = '${point.month.year} 年 ${point.month.month} 月，'
        '${actual == null ? (point.future ? '未到该月' : '暂无实际') : '实际 ${signedAmount(actual, symbol: true)}'}'
        '${point.plan == null ? '' : '，计划 ${money(point.plan!)}'}';
    void open() {
      setState(() => selected = point.month);
      widget.onSelect(point);
    }

    final zero = plotY(0);
    final y = actual != null ? plotY(actual) : zero;
    return Semantics(
        label: label,
        selected: selected == point.month,
        button: live,
        onTap: live ? open : null,
        excludeSemantics: true,
        child: InkWell(
            onTap: live ? open : null,
            child: Column(children: [
              SizedBox(
                  width: 14,
                  height: plotHeight,
                  child: Stack(alignment: Alignment.topCenter, children: [
                    if (actual == 0)
                      Positioned(
                          top: zero - 3.5,
                          width: 7,
                          height: 7,
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: background,
                                  border:
                                      Border.all(color: color, width: 1.7))))
                    else if (actual != null)
                      Positioned(
                          top: actual > 0 ? math.min(y, zero - 1) : zero,
                          width: 14,
                          height: math.max(1, (y - zero).abs()),
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                                  color: color,
                                  borderRadius: const BorderRadius.all(
                                      Radius.circular(1.3))))),
                  ])),
              Text(
                  '${point.month.month}月${actual == null && !point.future ? '·缺' : ''}',
                  textAlign: TextAlign.center,
                  style: style.copyWith(
                      fontWeight:
                          selected == point.month ? FontWeight.w600 : null)),
            ])));
  }

  int _tickStep(int extent) {
    final rough = (extent + 2) ~/ 3;
    var unit = 1;
    while (unit * 10 < rough) {
      unit *= 10;
    }
    return [unit, unit * 2, unit * 5, unit * 10]
        .firstWhere((tick) => tick >= rough);
  }

  String _axisAmount(int amount) {
    final absolute = amount.abs();
    final (unit, suffix) = switch (absolute) {
      >= 10000000000 => (10000000000, '亿'),
      >= 1000000 => (1000000, '万'),
      >= 100000 => (100000, '千'),
      _ => (100, ''),
    };
    final short = (absolute / unit).toStringAsFixed(absolute % unit == 0
        ? 0
        : unit == 100
            ? 2
            : 1);
    return '${amount < 0 ? '−' : ''}$short$suffix';
  }
}

/// Monthly plan amounts can change or be absent. A step ends at the month
/// boundary; missing months leave a visible break in the reference line.
class _PlanLine extends CustomPainter {
  const _PlanLine(this.levels, this.color);
  final List<double?> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()
      ..color = color
      ..strokeWidth = 1.3;
    final width = size.width / levels.length;
    for (var i = 0; i < levels.length; i++) {
      final y = levels[i];
      if (y == null) continue;
      final x = i * width;
      if (i > 0 && levels[i - 1] != null && levels[i - 1] != y) {
        final previous = levels[i - 1]!;
        for (var top = math.min(previous, y);
            top < math.max(previous, y);
            top += 7) {
          canvas.drawLine(Offset(x, top),
              Offset(x, math.min(top + 4, math.max(previous, y))), brush);
        }
      }
      for (var left = x; left < x + width; left += 7) {
        canvas.drawLine(
            Offset(left, y), Offset(math.min(left + 4, x + width), y), brush);
      }
    }
  }

  @override
  bool shouldRepaint(_PlanLine old) =>
      old.levels != levels || old.color != color;
}
