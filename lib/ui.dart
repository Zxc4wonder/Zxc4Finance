import 'package:flutter/material.dart';
import 'domain.dart';

String shortDate(DateTime date) => '${date.year}年${date.month}月${date.day}日';
String monthLabel(DateTime date) => '${date.year}年${date.month}月';
String kindLabel(EntryKind kind) => switch (kind) {
      EntryKind.expense => '支出',
      EntryKind.income => '收入',
      EntryKind.transfer => '转账',
      EntryKind.adjustment => '余额校准',
    };
String accountName(LedgerData data, String? id) {
  for (final account in data.accounts) {
    if (account.id == id) return account.name;
  }
  return '未选择账户';
}

IconData categoryIcon(String category) => switch (category) {
      '餐饮' => Icons.restaurant_outlined,
      '交通' => Icons.directions_subway_outlined,
      '购物' || '日用' => Icons.shopping_bag_outlined,
      '居住' || '住房' || '预付费用' => Icons.home_outlined,
      '娱乐' => Icons.movie_outlined,
      '健康' => Icons.favorite_border,
      '学习' => Icons.menu_book_outlined,
      '工资' || '奖金' => Icons.payments_outlined,
      '理财' || '投资收益' || '期末估值' || '申购投资' || '赎回投资' => Icons.show_chart,
      '退款' => Icons.undo_outlined,
      '按月分摊' => Icons.calendar_month_outlined,
      '转账' => Icons.swap_horiz,
      '余额校准' => Icons.tune,
      _ => Icons.category_outlined,
    };

void showError(BuildContext context, Object error) {
  final message = error
      .toString()
      .replaceFirst(RegExp(r'^(FormatException|StateError|Bad state):\s*'), '');
  final messenger = ScaffoldMessenger.of(context);
  messenger.clearSnackBars();
  messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 6)));
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> confirm(BuildContext context,
        {required String title,
        required String message,
        String action = '确认'}) async =>
    await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              scrollable: true,
              title: Text(title),
              content: Text(message),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action)),
              ],
            )) ??
    false;

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title, description;
  final String? action;
  final VoidCallback? onAction;
  const EmptyState(
      {super.key,
      required this.icon,
      required this.title,
      required this.description,
      this.action,
      this.onAction});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: theme.colorScheme.primary),
            const SizedBox(height: 18),
            Text(title,
                style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            Text(description,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            if (action != null) ...[
              const SizedBox(height: 24),
              FilledButton.tonal(onPressed: onAction, child: Text(action!))
            ],
          ],
        ));
  }
}

class AmountText extends StatelessWidget {
  final int cents;
  final TextStyle? style;
  final Color? color;
  final bool symbol;
  const AmountText(this.cents,
      {super.key, this.style, this.color, this.symbol = true});
  @override
  Widget build(BuildContext context) => Text(money(cents, symbol: symbol),
      style: (style ?? Theme.of(context).textTheme.titleMedium)?.copyWith(
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ));
}

class MonthSelector extends StatelessWidget {
  final DateTime month;
  final ValueChanged<DateTime> onChanged;
  const MonthSelector(
      {super.key, required this.month, required this.onChanged});
  @override
  Widget build(BuildContext context) =>
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(
            tooltip: '上个月',
            onPressed: month.year == 1 && month.month == 1
                ? null
                : () => onChanged(DateTime(month.year, month.month - 1)),
            icon: const Icon(Icons.chevron_left)),
        TextButton(
            onPressed: () async {
              final date = await showDatePicker(
                  context: context,
                  initialDate: month,
                  firstDate: DateTime(1),
                  lastDate: DateTime(9999, 12, 31),
                  initialDatePickerMode: DatePickerMode.year,
                  helpText: '选择月份中的任意一天');
              if (date != null) onChanged(DateTime(date.year, date.month));
            },
            child: Text(monthLabel(month),
                style: Theme.of(context).textTheme.titleMedium)),
        IconButton(
            tooltip: '下个月',
            onPressed: month.year == 9999 && month.month == 12
                ? null
                : () => onChanged(DateTime(month.year, month.month + 1)),
            icon: const Icon(Icons.chevron_right)),
      ]);
}

class SummaryRow extends StatelessWidget {
  final MonthReport report;
  const SummaryRow({super.key, required this.report});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          for (final item in [
            ('支出', report.expenseCents),
            ('收入', report.incomeCents),
            ('结余', report.balanceCents)
          ])
            Expanded(
                child: Column(children: [
              Text(item.$1,
                  style: theme.textTheme.labelLarge
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: 6),
              FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: AmountText(item.$2,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)))),
            ])),
        ]));
  }
}

String noteTimeText(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
String noteDateTimeText(DateTime date) =>
    '${shortDate(date)} ${noteTimeText(date)}';
String noteOffsetText(int minutes) =>
    'UTC${minutes < 0 ? '-' : '+'}${(minutes.abs() ~/ 60).toString().padLeft(2, '0')}:${(minutes.abs() % 60).toString().padLeft(2, '0')}';
