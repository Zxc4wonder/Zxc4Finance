import 'package:flutter/material.dart';

import '../amount_typography.dart';
import '../controller.dart';
import '../finance.dart';
import '../finance_widgets.dart';
import '../ui.dart';
import 'finance_tools.dart';
import 'recurring.dart';

class LedgerScreen extends StatefulWidget {
  const LedgerScreen({
    super.key,
    required this.controller,
    required this.onAccounts,
    required this.onAdd,
    required this.onEdit,
    this.month,
    this.showLocalTools = true,
  });
  final LedgerController controller;
  final VoidCallback onAccounts, onAdd;
  final ValueChanged<LedgerEntry> onEdit;
  final DateTime? month;
  final bool showLocalTools;
  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerLine {
  const _LedgerLine(this.entry, this.date, this.allocated, this.consumption,
      this.category, this.affectedAccounts);
  final LedgerEntry entry;
  final DateTime date;
  final bool allocated;
  final int consumption;
  final String category;
  final Iterable<String> affectedAccounts;

  EntryKind get kind =>
      allocated || entry.refundOf != null ? EntryKind.expense : entry.kind;
}

class _LedgerScreenState extends State<LedgerScreen> {
  EntryKind? kind;
  String? account, category;
  LedgerData? _source;
  DateTime? _sourceMonth, _cutoff;
  List<_LedgerLine> _lines = const [];
  Map<String, String> _accounts = const {};

  List<_LedgerLine> _monthLines(LedgerData data, DateTime end) {
    final start = DateTime(month.year, month.month);
    if (identical(data, _source) && start == _sourceMonth && end == _cutoff)
      return _lines;
    _source = data;
    _sourceMonth = start;
    _cutoff = end;
    _accounts = {for (final a in data.accounts) a.id: a.name};
    final last = DateTime(month.year, month.month + 1, 0);
    final posted = financeRows(data, start, last.isBefore(end) ? last : end);
    _lines = [
      for (final r in posted)
        _LedgerLine(r.entry, r.date, r.allocated, r.consumptionCents,
            r.category, r.legs.keys),
      if (last.isAfter(end))
        for (final e in data.entries)
          if (e.date.year == month.year &&
              e.date.month == month.month &&
              e.date.isAfter(end))
            _LedgerLine(e, e.date, false, 0, e.category,
                [e.accountId, if (e.toAccountId != null) e.toAccountId!]),
    ]..sort((a, b) {
        final date = b.date.compareTo(a.date);
        if (date != 0) return date;
        final id = b.entry.id.compareTo(a.entry.id);
        return id != 0 ? id : (a.allocated ? 1 : 0) - (b.allocated ? 1 : 0);
      });
    return _lines;
  }

  int? day;
  bool searchOpen = false;
  final search = TextEditingController();
  DateTime localMonth = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime get month => widget.month ?? localMonth;
  @override
  void didUpdateWidget(LedgerScreen old) {
    super.didUpdateWidget(old);
    if (old.month?.year != widget.month?.year ||
        old.month?.month != widget.month?.month) day = null;
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> filters() async {
    var k = kind, d = day;
    var selectedAccount = account, selectedCategory = category;
    final categories = {
      for (final line in _lines) ...[line.category, line.entry.category],
      if (category != null) category!
    }.toList()
      ..sort();
    final accounts = {
      ..._accounts,
      if (account != null && !_accounts.containsKey(account)) account!: '已移除账户'
    };
    final apply = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (ctx, change) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('筛选账单', style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 14),
              Wrap(
                spacing: 7,
                runSpacing: 4,
                children: [
                  for (final v in <EntryKind?>[
                    null,
                    EntryKind.expense,
                    EntryKind.income,
                    EntryKind.transfer,
                    EntryKind.adjustment,
                  ])
                    ChoiceChip(
                      label: Text(v == null ? '全部' : kindLabel(v)),
                      selected: k == v,
                      onSelected: (_) => change(() => k = v),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                  key: const ValueKey('ledger-filter-account'),
                  initialValue: selectedAccount,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '账户'),
                  hint: const Text('全部账户'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全部账户')),
                    for (final a in accounts.entries)
                      DropdownMenuItem(
                          value: a.key,
                          child: Text(a.value, overflow: TextOverflow.ellipsis))
                  ],
                  onChanged: (v) => change(() => selectedAccount = v)),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                  key: const ValueKey('ledger-filter-category'),
                  initialValue: selectedCategory,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '分类'),
                  hint: const Text('全部分类'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全部分类')),
                    for (final label in categories)
                      DropdownMenuItem(
                          value: label,
                          child: Text(label, overflow: TextOverflow.ellipsis))
                  ],
                  onChanged: (v) => change(() => selectedCategory = v)),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today_outlined),
                title: const Text('日期'),
                subtitle: Text(d == null ? '整月' : '${month.month}月$d日'),
                onTap: () async {
                  final date = await showDatePicker(
                    context: sheet,
                    initialDate: DateTime(month.year, month.month, d ?? 1),
                    firstDate: DateTime(month.year, month.month),
                    lastDate: DateTime(month.year, month.month + 1, 0),
                  );
                  if (date != null && ctx.mounted) change(() => d = date.day);
                },
              ),
              Row(
                children: [
                  TextButton(
                    onPressed: () => change(() {
                      k = null;
                      d = null;
                      selectedAccount = null;
                      selectedCategory = null;
                    }),
                    child: const Text('重置筛选'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(sheet, true),
                    child: const Text('查看账单'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && apply == true)
      setState(() {
        kind = k;
        day = d;
        account = selectedAccount;
        category = selectedCategory;
      });
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.controller.data, today = dateOnly(DateTime.now());
    final report = financeMonth(data, month, asOf: today);
    final query = search.text.trim().toLowerCase();
    final items = _monthLines(data, today).where((line) {
      final e = line.entry;
      if (day != null && day != line.date.day) return false;
      if (kind != null &&
          line.kind != kind &&
          !(kind == EntryKind.expense && line.consumption > 0)) return false;
      if (account != null && !line.affectedAccounts.contains(account))
        return false;
      if (category != null &&
          category != line.category &&
          category != e.category) return false;
      if (query.isEmpty) return true;
      final amount =
          line.allocated ? line.consumption : e.valuationCents ?? e.amountCents;
      return [
        e.note,
        e.category,
        line.category,
        kindLabel(line.kind),
        if (line.allocated) '按月分摊',
        if (e.refundOf != null) '退款',
        if (e.extraExpenseCents > 0) '借款利息',
        _accounts[e.accountId] ?? '',
        _accounts[e.toAccountId] ?? '',
        money(amount),
        money(amount, symbol: false).replaceAll(',', '')
      ].join(' ').toLowerCase().contains(query);
    }).toList();
    final filtered =
        day != null || kind != null || account != null || category != null;
    final colors = Theme.of(context).colorScheme;
    final prefix = month.year == today.year && month.month == today.month
        ? '本月'
        : '${month.month}月';
    return ColoredBox(
      color: colors.surface,
      child: FinancePanel(
          child: CustomScrollView(
        key: PageStorageKey('finance-ledger-${month.year}-${month.month}'),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.month == null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: FinanceMonthButton(
                        month: month,
                        onChanged: (v) => setState(() {
                          localMonth = v;
                          day = null;
                        }),
                      ),
                    ),
                  _LedgerOverview(
                    incomeLabel: '${prefix}收入',
                    expense: money(report.consumptionCents),
                    income: money(report.incomeCents),
                  ),
                  const SizedBox(height: 17),
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              filtered || query.isNotEmpty ? '筛选结果' : '全部流水',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '搜索账单',
                          isSelected: searchOpen,
                          onPressed: () => setState(() {
                            searchOpen = !searchOpen;
                            if (!searchOpen) search.clear();
                          }),
                          icon: const Icon(Icons.search, size: 21),
                        ),
                        IconButton(
                          tooltip: '筛选账单',
                          isSelected: filtered,
                          onPressed: filters,
                          icon: Icon(
                            Icons.tune,
                            size: 20,
                            color: filtered ? financeAccent(context) : null,
                          ),
                        ),
                        if (widget.showLocalTools)
                          PopupMenuButton<String>(
                            tooltip: '账本工具',
                            icon: const Icon(Icons.more_horiz),
                            onSelected: (value) {
                              Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                    builder: (_) => value == 'recurring'
                                        ? RecurringScreen(
                                            controller: widget.controller)
                                        : FinanceToolsScreen(
                                            controller: widget.controller)),
                              );
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                  value: 'recurring', child: Text('固定收支')),
                              PopupMenuItem(
                                  value: 'finance', child: Text('资金业务与分摊')),
                            ],
                          ),
                      ],
                    ),
                  ),
                  if (searchOpen)
                    Padding(
                      padding: const EdgeInsets.only(top: 5, bottom: 8),
                      child: TextField(
                        autofocus: true,
                        controller: search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: '搜索备注、分类、账户或金额',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: IconButton(
                            tooltip: '清除搜索',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(search.clear),
                          ),
                        ),
                      ),
                    ),
                  if (filtered)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: InputChip(
                        label: Text(
                          [
                            if (kind != null) kindLabel(kind!),
                            if (account != null) _accounts[account] ?? '已移除账户',
                            if (category != null) category!,
                            if (day != null) '${month.month}月$day日',
                          ].join(' · '),
                        ),
                        onDeleted: () => setState(() {
                          kind = null;
                          day = null;
                          category = null;
                          account = null;
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (items.isEmpty)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: query.isNotEmpty || filtered ? '没有符合条件的账单' : '这个月还没有账单',
                description: query.isNotEmpty || filtered
                    ? '调整搜索词或筛选条件。'
                    : data.accounts.isEmpty
                        ? '添加账户后，即可记录第一笔收支。'
                        : '记下第一笔收入或支出。',
                action: query.isNotEmpty || filtered
                    ? '清除筛选'
                    : data.accounts.isEmpty
                        ? '添加账户'
                        : '记一笔',
                onAction: query.isNotEmpty || filtered
                    ? () => setState(() {
                          kind = null;
                          day = null;
                          category = null;
                          account = null;
                          search.clear();
                        })
                    : data.accounts.isEmpty
                        ? widget.onAccounts
                        : widget.onAdd,
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
            sliver: SliverList.builder(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final line = items[index];
                return _LedgerRow(
                  line: line,
                  accounts: _accounts,
                  movement: line.entry.financeType == FinanceType.movement
                      ? movementLabel(data, line.entry)
                      : null,
                  firstOfDay:
                      index == 0 || items[index - 1].date.day != line.date.day,
                  last: index == items.length - 1,
                  today: today,
                  interestOnly:
                      (kind == EntryKind.expense || category == '借款利息') &&
                          line.entry.extraExpenseCents > 0,
                  onTap: () => widget.onEdit(line.entry),
                );
              },
            ),
          ),
          const SliverToBoxAdapter(
              child: SizedBox(height: RecorderLayout.bottomInset)),
        ],
      )),
    );
  }
}

String _weekday(DateTime date, DateTime today) => dateOnly(date) == today
    ? '今天'
    : ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][date.weekday - 1];

class _LedgerOverview extends StatelessWidget {
  const _LedgerOverview(
      {required this.incomeLabel, required this.expense, required this.income});
  final String incomeLabel, expense, income;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caption = theme.textTheme.bodySmall!
        .copyWith(fontSize: 12, color: theme.colorScheme.onSurfaceVariant);
    final primary = amountStyle(
      theme.textTheme.headlineMedium!.copyWith(fontSize: 32, height: 1.15),
      core: true,
    );
    final secondary = amountStyle(primary.copyWith(fontSize: 20), core: true);
    Widget metric(String label, String value, TextStyle style) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: caption),
            const SizedBox(height: 5),
            Text(displayAmount(value, groupWrap: true),
                semanticsLabel: value, style: style),
          ],
        );
    final consumption = metric('实际消费', expense, primary);
    final earnings = metric(incomeLabel, income, secondary);
    return LayoutBuilder(builder: (context, constraints) {
      double widthOf(String value, TextStyle style) => TextPainter.computeWidth(
            text: TextSpan(text: displayAmount(value), style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          );
      final available = constraints.maxWidth - 28;
      if (widthOf(expense, primary) > available * .59 ||
          widthOf(income, secondary) > available * .41) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          consumption,
          const SizedBox(height: 12),
          earnings,
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(flex: 59, child: consumption),
        const SizedBox(width: 12),
        Container(height: 40, width: 1, color: theme.dividerColor),
        const SizedBox(width: 15),
        Expanded(flex: 41, child: earnings),
      ]);
    });
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    required this.line,
    required this.accounts,
    required this.movement,
    required this.interestOnly,
    required this.firstOfDay,
    required this.last,
    required this.today,
    required this.onTap,
  });
  final _LedgerLine line;
  final String? movement;
  final Map<String, String> accounts;
  final bool interestOnly, firstOfDay, last;
  final DateTime today;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final e = line.entry, ink = Theme.of(context).colorScheme.onSurfaceVariant;
    final category = e.refundOf != null
        ? '退款'
        : interestOnly
            ? '借款利息'
            : line.allocated
                ? '按月分摊'
                : switch (e.financeType) {
                    FinanceType.prepayment => '预付费用',
                    FinanceType.investmentReturn => e.valuationCents != null
                        ? '期末估值'
                        : e.kind == EntryKind.expense
                            ? '投资费用'
                            : '投资收益',
                    FinanceType.movement => e.category,
                    FinanceType.standard => e.kind == EntryKind.transfer ||
                            e.kind == EntryKind.adjustment
                        ? kindLabel(e.kind)
                        : e.category,
                  };
    final title = e.note.trim().isNotEmpty ? e.note : category;
    final names = line.allocated
        ? (accounts[e.toAccountId] ?? '')
        : e.kind == EntryKind.transfer
            ? '${accounts[e.accountId] ?? ''} → ${accounts[e.toAccountId] ?? ''}'
            : (accounts[e.accountId] ?? '');
    final metadata = [
      if (e.recurringKey != null) '固定收支',
      if (movement != null && movement != title && movement != category)
        movement!,
      if (title != category) category,
      if (names.isNotEmpty) names,
      if (e.extraExpenseCents != 0 && !interestOnly)
        '利息 ${money(e.extraExpenseCents)}',
      if (e.date.isAfter(today)) '未来日期',
    ].join(' · ');
    final cents = e.kind == EntryKind.expense ? -e.amountCents : e.amountCents;
    final transfer = e.kind == EntryKind.transfer;
    final rawAmount = line.allocated || interestOnly
        ? signedAmount(interestOnly ? -e.extraExpenseCents : -line.consumption)
        : e.valuationCents != null
            ? money(e.valuationCents!, symbol: false)
            : transfer
                ? money(cents, symbol: false)
                : signedAmount(cents);
    final theme = Theme.of(context);
    final tokens = financeTokens(context);
    final rowAmountStyle = amountStyle(theme.textTheme.bodyLarge!.copyWith(
      fontSize: 15,
      color: financeFlowColor(context, e),
    ));
    final amount = displayAmount(rawAmount);
    final caption =
        theme.textTheme.bodySmall!.copyWith(color: ink, fontSize: 12);
    final description = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium!
                .copyWith(fontSize: 15, fontWeight: FontWeight.w500)),
        if (metadata.isNotEmpty) ...[
          const SizedBox(height: 3),
          Row(children: [
            Icon(categoryIcon(movement ?? category),
                size: 13, color: tokens.scheme.primary),
            const SizedBox(width: 4),
            Expanded(
                child: Text(metadata,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: caption)),
          ]),
        ],
      ],
    );
    final amountText =
        Text(amount, textAlign: TextAlign.end, style: rowAmountStyle);
    final showTransfer = transfer && !line.allocated && !interestOnly;
    final value = showTransfer
        ? Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
                Icon(Icons.swap_horiz,
                    size: 15, color: ink, semanticLabel: '转账金额'),
                amountText,
              ])
        : amountText;
    final figure = e.valuationCents != null
        ? Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('市值', style: caption),
            value,
          ])
        : value;
    final weekday = _weekday(line.date, today);
    final scale = MediaQuery.textScalerOf(context);
    final gutter = scale.scale(21) + 17;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Stack(children: [
          Positioned(
              left: gutter,
              top: 0,
              bottom: last ? null : 0,
              height: last ? 19 : null,
              child: ColoredBox(
                  color: tokens.line, child: const SizedBox(width: 1))),
          if (firstOfDay)
            Positioned(
                left: gutter - 2,
                top: 16,
                child: DecoratedBox(
                    decoration:
                        BoxDecoration(color: ink, shape: BoxShape.circle),
                    child: const SizedBox.square(dimension: 5))),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: firstOfDay ? 58 : 50),
            child: Padding(
              padding: EdgeInsets.only(top: firstOfDay ? 8 : 4, bottom: 6),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: gutter,
                    child: firstOfDay
                        ? Semantics(
                            header: true,
                            label:
                                '${line.date.month} 月 ${line.date.day} 日 · $weekday',
                            excludeSemantics: true,
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(line.date.day.toString().padLeft(2, '0'),
                                      style: theme.textTheme.titleMedium!
                                          .copyWith(
                                              fontSize: 17,
                                              height: 1.2,
                                              fontWeight: FontWeight.w600,
                                              fontFeatures: const [
                                            FontFeature.tabularFigures()
                                          ])),
                                  Text(weekday,
                                      style: caption.copyWith(fontSize: 11)),
                                ]),
                          )
                        : null),
                const SizedBox(width: 12),
                Expanded(child: LayoutBuilder(builder: (context, box) {
                  final amountWidth = TextPainter.computeWidth(
                    text: TextSpan(text: amount, style: rowAmountStyle),
                    maxLines: 1,
                    textDirection: Directionality.of(context),
                    textScaler: scale,
                  );
                  if (amountWidth + (showTransfer ? 29 : 10) >
                      box.maxWidth * .52) {
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          description,
                          Align(
                              alignment: Alignment.centerRight, child: figure),
                        ]);
                  }
                  return Row(children: [
                    Expanded(child: description),
                    const SizedBox(width: 10),
                    figure,
                  ]);
                })),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
