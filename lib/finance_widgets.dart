import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'amount_typography.dart';
import 'domain.dart';
import 'appearance.dart';
export 'appearance.dart' show financeTokens, RecorderLayout;

const sectionInsets = EdgeInsets.symmetric(horizontal: RecorderLayout.edge);
Color financeAccent(BuildContext context) =>
    Theme.of(context).colorScheme.primary;
Color financeIncome(BuildContext context) => financeTokens(context).positive;
Color financeExpense(BuildContext context) => financeTokens(context).negative;
Color financeWarning(BuildContext context) => financeTokens(context).warning;
Color financePerformance(BuildContext context, int? amount) =>
    switch (amount ?? 0) {
      > 0 => financeIncome(context),
      < 0 => financeExpense(context),
      _ => financeTokens(context).neutral,
    };

Color financeKindColor(BuildContext context, EntryKind kind) => switch (kind) {
      EntryKind.income => financeIncome(context),
      EntryKind.expense => financeExpense(context),
      _ => Theme.of(context).colorScheme.onSurface,
    };

Color financeFlowColor(BuildContext context, LedgerEntry entry) {
  if (entry.financeType == FinanceType.investmentReturn &&
      entry.valuationCents == null) {
    return financePerformance(
        context,
        entry.kind == EntryKind.expense
            ? -entry.amountCents
            : entry.amountCents);
  }
  return financeTokens(context).neutral;
}

List<Color> financeChartTones(BuildContext context) =>
    financeTokens(context).categories;

Color financeAssetColor(BuildContext context, AssetClass group) {
  final colors = financeChartTones(context);
  return colors[group.index % colors.length];
}

IconData financeAssetIcon(AssetClass group) => switch (group) {
      AssetClass.cash => Icons.account_balance_wallet_outlined,
      AssetClass.investment => Icons.show_chart,
      AssetClass.housingFund => Icons.account_balance_outlined,
      AssetClass.receivable => Icons.payments_outlined,
      AssetClass.deposit => Icons.lock_outline,
      AssetClass.prepaid => Icons.calendar_month_outlined,
      AssetClass.restricted => Icons.savings_outlined,
      AssetClass.liability => Icons.credit_card_outlined,
      AssetClass.unclassified => Icons.category_outlined,
    };

String signedAmount(int cents, {bool symbol = false}) =>
    '${cents > 0 ? '+' : ''}${money(cents, symbol: symbol)}';

class FinanceMonthButton extends StatelessWidget {
  const FinanceMonthButton({
    super.key,
    required this.month,
    required this.onChanged,
  });
  final DateTime month;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = '${month.year} 年 ${month.month} 月';
    final compact = MediaQuery.sizeOf(context).width <
        300 * MediaQuery.textScalerOf(context).scale(13) / 13;
    return TextButton(
      onPressed: () async {
        var year = month.year;
        final picked = await showDialog<DateTime>(
          context: context,
          builder: (dialog) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              titlePadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: '上一年',
                    onPressed: year == 1 ? null : () => update(() => year--),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    '$year 年',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  IconButton(
                    tooltip: '下一年',
                    onPressed: year == 9999 ? null : () => update(() => year++),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var row = 0; row < 4; row++)
                      Row(
                        children: [
                          for (var n = row * 3 + 1; n <= row * 3 + 3; n++)
                            Expanded(
                              child: TextButton(
                                style: n == month.month && year == month.year
                                    ? TextButton.styleFrom(
                                        backgroundColor: Theme.of(context)
                                            .colorScheme
                                            .secondaryContainer,
                                      )
                                    : null,
                                onPressed: () =>
                                    Navigator.pop(dialog, DateTime(year, n)),
                                child: Text('$n 月'),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(
                    dialog,
                    DateTime(DateTime.now().year, DateTime.now().month),
                  ),
                  child: const Text('本月'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('取消'),
                ),
              ],
            ),
          ),
        );
        if (picked != null) onChanged(picked);
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            compact ? '${month.year}.${month.month}' : label,
            semanticsLabel: label,
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.expand_more,
            size: 17,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class FinanceSection extends StatelessWidget {
  const FinanceSection(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(
            top: RecorderLayout.sectionGap, bottom: RecorderLayout.headingGap),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

class FinanceMetric extends StatelessWidget {
  const FinanceMetric({
    super.key,
    required this.caption,
    required this.value,
    this.foot,
    this.valueColor,
    this.prefix,
    this.amountTypography = false,
  });
  final String caption, value;
  final Widget? foot;
  final Color? valueColor;
  final String? prefix;
  final bool amountTypography;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.displaySmall!.copyWith(
      color: valueColor ?? theme.colorScheme.onSurface,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SizedBox(
      width: double.infinity,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(caption,
            style: theme.textTheme.titleSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: RecorderLayout.gap),
        if (amountTypography)
          Text(
            displayAmount('${prefix ?? ''}$value', groupWrap: true),
            semanticsLabel: '${prefix ?? ''}$value',
            style: amountStyle(style, core: true),
          )
        else
          LayoutBuilder(builder: (context, constraints) {
            final full = '${prefix ?? ''}$value';
            final width = TextPainter.computeWidth(
              text: TextSpan(text: full, style: style),
              maxLines: 1,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            );
            final parts = width > constraints.maxWidth
                ? RegExp(r'^([-+¥]*)([0-9,]+)(\.[0-9]+)?$').firstMatch(value)
                : null;
            final secondary =
                style.copyWith(fontSize: theme.textTheme.titleLarge!.fontSize);
            final Widget number;
            if (parts == null) {
              number = Text(value, style: style);
            } else {
              final groups = parts[2]!.split(',');
              number = Text.rich(
                  TextSpan(children: [
                    if (parts[1]!.isNotEmpty)
                      TextSpan(text: parts[1], style: secondary),
                    for (var i = 0; i < groups.length; i++) ...[
                      if (i > 0)
                        const TextSpan(text: ',\u200b', semanticsLabel: ','),
                      TextSpan(text: groups[i]),
                    ],
                    if (parts[3] != null)
                      TextSpan(text: parts[3], style: secondary),
                  ]),
                  style: style);
            }
            return Semantics(
              label: full,
              excludeSemantics: true,
              child: prefix == null
                  ? number
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(prefix!, style: parts == null ? style : secondary),
                        Flexible(child: number),
                      ],
                    ),
            );
          }),
        if (foot != null) ...[
          const SizedBox(height: RecorderLayout.headingGap),
          foot!
        ],
      ]),
    );
  }
}

class FinancePanel extends StatelessWidget {
  const FinancePanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: RecorderLayout.pageWidth),
          child: child,
        ),
      );
}

double fractionOf(int amount, int total) =>
    total <= 0 ? 0 : (amount / total).clamp(0, 1).toDouble();

class TrendArea extends StatefulWidget {
  const TrendArea({
    super.key,
    required this.values,
    required this.labels,
    required this.pointLabels,
  })  : assert(values.length == labels.length),
        assert(values.length == pointLabels.length),
        assert(values.length >= 2);

  // Null marks a month outside ledger coverage. A recorded zero is a point.
  final List<int?> values;
  final List<String> labels;
  final List<String> pointLabels;

  @override
  State<TrendArea> createState() => _TrendAreaState();
}

class _TrendAreaState extends State<TrendArea> {
  String? selectedPoint;

  void select(int index) =>
      setState(() => selectedPoint = widget.pointLabels[index]);

  @override
  Widget build(BuildContext context) {
    final colors = financeTokens(context);
    final labelStyle = Theme.of(context).textTheme.labelSmall!.copyWith(
      color: colors.muted,
      fontSize: 11,
      fontWeight: FontWeight.w400,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final selection = widget.pointLabels.indexOf(selectedPoint ?? '');
    final last = widget.values.length - 1;
    final active = selection < 0 ? last : selection;
    String amountAt(int index) =>
        widget.values[index] == null ? '缺少可比数据' : money(widget.values[index]!);
    String describe(int index) =>
        '${widget.pointLabels[index]} ${amountAt(index)}';
    final numbers = widget.values.nonNulls.toList();
    if (numbers.isEmpty) {
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text('暂无可比的资产记录', style: labelStyle));
    }
    final lo = numbers.reduce(math.min), hi = numbers.reduce(math.max);
    // Start with two intervals; round the step up to a readable currency tick.
    final span = hi == lo ? math.max(2, hi.abs() ~/ 5) : hi - lo;
    final rawStep = math.max(1.0, span / 2);
    final magnitude =
        math.pow(10, (math.log(rawStep) / math.ln10).floor()).toDouble();
    final factor = [1, 2, 5, 10]
        .firstWhere((n) => n * magnitude >= rawStep, orElse: () => 10);
    final step = math.max(1, (factor * magnitude).round());
    final low = (lo / step).floor() * step - (hi == lo ? step : 0);
    final high = (hi / step).ceil() * step + (hi == lo ? step : 0);
    final ticks = [for (var tick = low; tick <= high; tick += step) tick];
    String tickLabel(int cents) {
      // Keep adjacent guide labels distinct, including sub-yuan changes.
      final (unit, suffix) = switch (step) {
        >= 1000000000 => (10000000000, '亿'),
        >= 100000 => (1000000, '万'),
        _ => (100, ''),
      };
      final digits = step >= unit
          ? 0
          : step * 10 >= unit
              ? 1
              : 2;
      final formatted = (cents / unit).toStringAsFixed(digits);
      final label = digits == 0
          ? formatted
          : formatted
              .replaceFirst(RegExp(r'0+$'), '')
              .replaceFirst(RegExp(r'\.$'), '');
      return '$label$suffix';
    }

    final guides = [for (final tick in ticks) tickLabel(tick)];
    final scaler = MediaQuery.textScalerOf(context);
    final labelsHeight = scaler.scale(11) * 1.5;
    return Semantics(
      label:
          '按当前账本重算的净资产趋势，${widget.pointLabels.first} 至 ${widget.pointLabels.last}',
      value: describe(active),
      increasedValue: active < last ? describe(active + 1) : null,
      decreasedValue: active > 0 ? describe(active - 1) : null,
      onIncrease: active < last ? () => select(active + 1) : null,
      onDecrease: active > 0 ? () => select(active - 1) : null,
      child: ExcludeSemantics(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LayoutBuilder(builder: (context, box) {
            double measure(String label) => TextPainter.computeWidth(
                text: TextSpan(text: label, style: labelStyle),
                maxLines: 1,
                textDirection: TextDirection.ltr,
                textScaler: scaler);
            final labels = [
              for (var i = 0; i < widget.labels.length; i++)
                '${widget.labels[i]}${widget.values[i] == null ? '缺' : ''}'
            ];
            final gap = labels.map(measure).reduce(math.max);
            final guideInset = math.min(
                box.maxWidth / 3, guides.map(measure).reduce(math.max) + 8);
            final endInset = math.min(box.maxWidth / 4, gap / 2 + 1);
            final width = math.max(1.0, box.maxWidth - guideInset - endInset);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) => select(
                  ((details.localPosition.dx - guideInset) / width * last)
                      .round()
                      .clamp(0, last)),
              child: SizedBox(
                height: 83 + labelsHeight * 2,
                width: double.infinity,
                child: CustomPaint(
                    painter: _AssetLinePainter(
                  values: widget.values,
                  labels: labels,
                  ticks: ticks,
                  guides: guides,
                  color: financeAccent(context),
                  rule: colors.line,
                  paper: colors.tint,
                  labelsHeight: labelsHeight,
                  left: guideInset,
                  right: endInset,
                  labelStride: math.max(1, ((gap + 3) * last / width).ceil()),
                  selection: active,
                  labelStyle: labelStyle,
                  scaler: scaler,
                )),
              ),
            );
          }),
          if (selection >= 0)
            OverflowBar(alignment: MainAxisAlignment.spaceBetween, children: [
              Text(widget.pointLabels[active], style: labelStyle),
              Text(amountAt(active), style: labelStyle),
            ]),
        ]),
      ),
    );
  }
}

class _AssetLinePainter extends CustomPainter {
  const _AssetLinePainter(
      {required this.values,
      required this.labels,
      required this.ticks,
      required this.guides,
      required this.color,
      required this.rule,
      required this.paper,
      required this.labelsHeight,
      required this.left,
      required this.right,
      required this.labelStride,
      required this.selection,
      required this.labelStyle,
      required this.scaler});
  final List<int?> values;
  final List<int> ticks;
  final List<String> labels, guides;
  final Color color, rule, paper;
  final double labelsHeight, left, right;
  final int selection, labelStride;
  final TextStyle labelStyle;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    final top = labelsHeight / 2;
    final bottom = size.height - labelsHeight - 8;
    double x(int i) =>
        left + (size.width - left - right) * i / (values.length - 1);
    double y(int cents) =>
        bottom -
        (bottom - top) * (cents - ticks.first) / (ticks.last - ticks.first);
    void label(String text, Offset anchor, {bool centered = false}) {
      final painter = TextPainter(
          text: TextSpan(text: text, style: labelStyle),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1)
        ..layout();
      final dx = centered
          ? (anchor.dx - painter.width / 2)
              .clamp(0.0, math.max(0, size.width - painter.width))
              .toDouble()
          : anchor.dx;
      painter.paint(canvas, Offset(dx, anchor.dy - painter.height / 2));
      painter.dispose();
    }

    final guide = Paint()
      ..color = rule
      ..strokeWidth = 1;
    final line = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < ticks.length; i++) {
      final value = ticks[i], yy = y(value);
      label(guides[i], Offset(0, yy));
      if (value == 0) {
        canvas.drawLine(
            Offset(left, yy), Offset(size.width - right, yy), guide);
      } else {
        for (double xx = left; xx < size.width - right; xx += 5) {
          canvas.drawLine(Offset(xx, yy),
              Offset(math.min(xx + 2, size.width - right), yy), guide);
        }
      }
    }
    Offset? previous;
    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      final point = value == null ? null : Offset(x(i), y(value));
      if (previous != null && point != null)
        canvas.drawLine(previous, point, line);
      previous = point;
      if (point != null) canvas.drawCircle(point, 2.6, Paint()..color = color);
      if (i % labelStride == 0 ||
          (i == values.length - 1 && labelStride == 1)) {
        label(labels[i], Offset(x(i), size.height - labelsHeight / 2),
            centered: true);
      }
    }
    if (values[selection] case final value?) {
      final point = Offset(x(selection), y(value));
      canvas.drawCircle(point, 4.7, Paint()..color = paper);
      canvas.drawCircle(point, 3.6, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_AssetLinePainter old) =>
      !listEquals(values, old.values) ||
      !listEquals(labels, old.labels) ||
      color != old.color ||
      rule != old.rule ||
      paper != old.paper ||
      selection != old.selection ||
      labelStyle != old.labelStyle ||
      scaler != old.scaler ||
      left != old.left ||
      right != old.right ||
      labelStride != old.labelStride;
}

/// Keeps a complete monetary value and its label readable when either is wide.
class FinanceAmountTile extends StatelessWidget {
  const FinanceAmountTile({
    super.key,
    required this.title,
    required this.amount,
    this.leading,
    this.subtitle,
    this.onTap,
    this.contentPadding = EdgeInsets.zero,
  });
  final Widget title, amount;
  final Widget? leading, subtitle;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: contentPadding,
        minTileHeight:
            subtitle == null ? RecorderLayout.row : RecorderLayout.detailRow,
        minLeadingWidth: RecorderLayout.icon,
        horizontalTitleGap: RecorderLayout.headingGap,
        leading: leading,
        title: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          spacing: 12,
          overflowAlignment: OverflowBarAlignment.start,
          overflowSpacing: 4,
          children: [
            title,
            amount,
          ],
        ),
        subtitle: subtitle,
        onTap: onTap,
      );
}
