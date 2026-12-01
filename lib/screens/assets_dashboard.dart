import 'package:flutter/material.dart';

import '../amount_typography.dart';
import '../controller.dart';
import '../finance.dart';
import '../finance_widgets.dart';
import '../financial_plan.dart';
import 'accounts.dart';
import 'finance_tools.dart';
import 'financial_plan.dart';
import 'inventory_home.dart';

class AssetsDashboard extends StatelessWidget {
  const AssetsDashboard({
    super.key,
    required this.controller,
    required this.onAccounts,
    this.onEdit,
  });
  final LedgerController controller;
  final VoidCallback onAccounts;
  final ValueChanged<LedgerEntry>? onEdit;

  void _finance(BuildContext context, int tab) => Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              FinanceToolsScreen(controller: controller, initialTab: tab),
        ),
      );

  Future<void> _group(
    BuildContext context,
    AssetClass group,
    List<Account> accounts,
    Map<String, int> balances,
  ) async {
    final account = await showModalBottomSheet<Account>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        children: [
          Text(group.label, style: Theme.of(sheet).textTheme.titleLarge),
          const SizedBox(height: 12),
          for (final item in accounts)
            FinanceAmountTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.name),
              amount: Text(money(balances[item.id] ?? 0)),
              onTap: () => Navigator.pop(sheet, item),
            ),
        ],
      ),
    );
    if (account != null && context.mounted) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => _AccountActivity(
              controller: controller, accountId: account.id, onEdit: onEdit),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = controller.data, today = dateOnly(DateTime.now());
    final snapshots = assetHistory(data, today, months: 12);
    final current = snapshots.last;
    final plan = financialPlanSummary(
        data, data.financialPlans[today.year], today,
        asOf: today);
    final upcoming = data.accounts.where((a) {
      if (a.dueDate == null ||
          a.dueDate!.isAfter(DateTime(today.year, today.month, today.day + 30)))
        return false;
      final balance = current.balances[a.id] ?? 0,
          kind = assetClassAt(a, today);
      return (kind == AssetClass.liability && balance < 0) ||
          ((kind == AssetClass.receivable || kind == AssetClass.deposit) &&
              balance > 0);
    }).toList()
      ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
    final groups = <AssetClass, List<Account>>{};
    final pending = <Account>[];
    for (final a in data.accounts) {
      if (a.openingDate?.isAfter(today) == true) {
        pending.add(a);
        continue;
      }
      groups.putIfAbsent(assetClassAt(a, today), () => []).add(a);
    }
    final palette = financeTokens(context);
    final ink = palette.muted;
    const order = [
      AssetClass.cash,
      AssetClass.investment,
      AssetClass.housingFund,
      AssetClass.receivable,
      AssetClass.deposit,
      AssetClass.prepaid,
      AssetClass.restricted,
      AssetClass.liability,
      AssetClass.unclassified,
    ];
    void activity(Account account) => Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => _AccountActivity(
                controller: controller,
                accountId: account.id,
                onEdit: onEdit)));
    void history() => Navigator.push<void>(context,
        MaterialPageRoute(builder: (_) => _AssetSnapshots(controller)));
    Future<void> composition() async {
      final selected = await showModalBottomSheet<AssetClass>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheet) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
            children: [
              Text('净资产组成', style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text('净资产 = 已分类资产 − 已分类负债 + 待分类净额。走势按当前账本重算。',
                  style: Theme.of(sheet).textTheme.bodySmall),
              for (final group in order)
                if (groups[group] case final accounts?)
                  FinanceAmountTile(
                      title: Text(group.label),
                      leading: Icon(financeAssetIcon(group)),
                      amount: Text(money(accounts.fold<int>(
                          0,
                          (n, account) =>
                              n + (current.balances[account.id] ?? 0)))),
                      onTap: () => Navigator.pop(sheet, group)),
              if (groups.isEmpty) const ListTile(title: Text('尚无资产账户')),
            ]),
      );
      if (selected != null && context.mounted) {
        await _group(context, selected, groups[selected]!, current.balances);
      }
    }

    return FinancePanel(
      child: ListView(
        key: const PageStorageKey('finance-assets'),
        padding: const EdgeInsets.only(top: 4, bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _AssetOverview(
              snapshots: snapshots,
              hasOpenedAccounts: groups.isNotEmpty,
              hasPendingAccounts: pending.isNotEmpty,
              budget: plan.remainingSpendingCents,
              onComposition: composition,
              onHistory: history,
              onBudget: () => openFinancialPlan(context, controller, today),
              onCash: () {
                final accounts = groups[AssetClass.cash];
                if (accounts == null) {
                  onAccounts();
                  return;
                }
                _group(context, AssetClass.cash, accounts, current.balances);
              },
            ),
          ),
          FinancialPlanOverview(
              controller: controller, today: today, summary: plan),
          Material(
            color: palette.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InventoryHomeActions(
                        controller: controller, onAccounts: onAccounts),
                    if (data.accounts.isEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading:
                            const Icon(Icons.account_balance_wallet_outlined),
                        title: const Text('添加第一个账户'),
                        subtitle: const Text('输入当前余额，开始记录资产。'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: onAccounts,
                      ),
                    for (final group in order)
                      for (final account in groups[group] ?? const <Account>[])
                        _AccountRow(
                          account: account,
                          group: group,
                          balance: current.balances[account.id] ?? 0,
                          onActivity: () => activity(account),
                          onGroup: () => _group(
                              context, group, groups[group]!, current.balances),
                        ),
                    for (final account in pending)
                      FinanceAmountTile(
                        title: Text(account.name),
                        amount: const Text('—'),
                        subtitle: Text('${dateKey(account.openingDate!)} 开户'),
                        onTap: () => activity(account),
                      ),
                    if (groups.containsKey(AssetClass.unclassified))
                      Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => _group(
                                context,
                                AssetClass.unclassified,
                                groups[AssetClass.unclassified]!,
                                current.balances),
                            icon: const Icon(Icons.info_outline, size: 16),
                            label: const Text('待分类账户尚未计入可支配资产'),
                          )),
                    if (groups.isNotEmpty) ...[
                      const SizedBox(height: RecorderLayout.headingGap),
                      Wrap(
                        spacing: 18,
                        runSpacing: 6,
                        children: [
                          Text.rich(
                            inlineAmounts(
                                '${groups.containsKey(AssetClass.unclassified) ? '已分类资产' : '总资产'} ${money(current.assetCents)}',
                                TextStyle(color: ink, fontSize: 13)),
                          ),
                          Text.rich(
                            inlineAmounts(
                                '${groups.containsKey(AssetClass.unclassified) ? '已分类负债' : '总负债'} ${money(current.debtCents)}',
                                TextStyle(color: ink, fontSize: 13)),
                          ),
                          if (groups.containsKey(AssetClass.unclassified))
                            Text.rich(
                              inlineAmounts(
                                  '待分类净额 ${money(current.unclassifiedCents)}',
                                  TextStyle(color: ink, fontSize: 13)),
                            ),
                        ],
                      ),
                    ],
                    Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                            onPressed: onAccounts, child: const Text('管理'))),
                  ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (upcoming.isNotEmpty) ...[
                const FinanceSection('到期收付'),
                for (final a in upcoming)
                  FinanceAmountTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(a.name),
                      subtitle: Text(
                          [
                            if (a.counterparty.isNotEmpty) a.counterparty,
                            '${a.dueDate!.isBefore(today) ? '已逾期' : '到期'} ${dateKey(a.dueDate!)}'
                          ].join(' · '),
                          style: TextStyle(
                              color: a.dueDate!.isBefore(today)
                                  ? palette.warning
                                  : ink)),
                      amount: Text.rich(inlineAmounts(
                          '${assetClassAt(a, today) == AssetClass.liability ? '应还' : '待收'} ${money((current.balances[a.id] ?? 0).abs())}',
                          Theme.of(context).textTheme.bodyMedium!)),
                      onTap: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                              builder: (_) => _AccountActivity(
                                  controller: controller,
                                  accountId: a.id,
                                  onEdit: onEdit)))),
              ],
              const SizedBox(height: 13),
              Wrap(
                spacing: 12,
                children: [
                  if (data.goals.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => _finance(context, 1),
                      icon: const Icon(Icons.history, size: 17),
                      label: const Text('历史储蓄目标'),
                    ),
                  TextButton.icon(
                    onPressed: () => _finance(context, 2),
                    icon: const Icon(Icons.trending_up, size: 18),
                    label: const Text('资产增长预测'),
                  ),
                ],
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _AssetOverview extends StatefulWidget {
  const _AssetOverview(
      {required this.snapshots,
      required this.hasOpenedAccounts,
      required this.hasPendingAccounts,
      required this.budget,
      required this.onComposition,
      required this.onHistory,
      required this.onBudget,
      required this.onCash});
  final List<AssetPosition> snapshots;
  final bool hasOpenedAccounts, hasPendingAccounts;
  final int? budget;
  final VoidCallback onComposition, onHistory, onBudget, onCash;
  @override
  State<_AssetOverview> createState() => _AssetOverviewState();
}

class _AssetOverviewState extends State<_AssetOverview> {
  int months = 6;

  @override
  Widget build(BuildContext context) {
    final tones = financeTokens(context), text = Theme.of(context).textTheme;
    final snapshots = widget.snapshots;
    final current = snapshots.last;
    final points = snapshots.sublist(snapshots.length - months);
    final captionStyle = text.labelMedium?.copyWith(color: tones.muted);
    final largeStyle = amountStyle(
      text.displaySmall!.copyWith(fontSize: 52, height: 1.12, color: tones.ink),
      core: true,
    );
    final budget = widget.budget;
    Widget stat(String label, int? cents, VoidCallback tap,
            {String placeholder = '—', bool warning = false}) =>
        InkWell(
            onTap: tap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: captionStyle),
                    const SizedBox(height: 2),
                    if (cents == null)
                      Text(placeholder, style: text.titleMedium)
                    else
                      Text(displayAmount(money(cents), groupWrap: true),
                          semanticsLabel: money(cents),
                          style: amountStyle(text.titleMedium!.copyWith(
                              color: warning ? tones.warning : tones.ink))),
                  ]),
            ));
    return Material(
      color: Color.lerp(tones.background, tones.tint, .76),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      iconAlignment: IconAlignment.end,
                      style: TextButton.styleFrom(
                          padding: EdgeInsets.zero, foregroundColor: tones.ink),
                      onPressed: widget.onComposition,
                      icon: Icon(Icons.info_outline,
                          color: tones.muted, size: 14),
                      label: Text('净资产',
                          style: text.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    ))),
            if (widget.hasOpenedAccounts)
              PopupMenuButton<int>(
                tooltip: '选择趋势时间范围',
                initialValue: months,
                onSelected: (value) => setState(() => months = value),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 6, child: Text('近 6 个月')),
                  PopupMenuItem(value: 12, child: Text('近 12 个月')),
                ],
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(children: [
                      Text('近 $months 月', style: captionStyle),
                      Icon(Icons.expand_more, size: 14, color: tones.muted)
                    ])),
              ),
            IconButton(
                tooltip: '查看资产历史快照',
                onPressed: widget.onHistory,
                icon:
                    Icon(Icons.history_rounded, size: 17, color: tones.muted)),
          ]),
          Semantics(
              container: true,
              label: widget.hasOpenedAccounts
                  ? '净资产 ${money(current.netCents)}'
                  : '暂无账户余额',
              excludeSemantics: true,
              child: Text(
                widget.hasOpenedAccounts
                    ? displayAmount(money(current.netCents), groupWrap: true)
                    : '—',
                style: largeStyle,
              )),
          if (widget.hasOpenedAccounts && !current.covered)
            Text('账面余额 · 期初待核对', style: captionStyle),
          const SizedBox(height: 10),
          if (widget.hasOpenedAccounts)
            TrendArea(key: ValueKey(months), values: [
              for (final point in points) point.covered ? point.netCents : null
            ], labels: [
              for (final point in points) '${point.asOf.month}月'
            ], pointLabels: [
              for (final point in points) dateKey(point.asOf)
            ])
          else
            Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(
                    widget.hasPendingAccounts ? '账户开户后显示趋势。' : '添加账户后显示趋势。',
                    style: captionStyle)),
          const SizedBox(height: 9),
          const Divider(height: 1),
          IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                Expanded(
                    child: stat(
                        '可用现金',
                        widget.hasOpenedAccounts
                            ? current.spendableCents
                            : null,
                        widget.onCash)),
                VerticalDivider(
                    width: 22,
                    thickness: 1,
                    indent: 11,
                    endIndent: 11,
                    color: tones.line),
                Expanded(
                    child: stat(budget == null ? '本月消费预算' : '本月预计剩余预算', budget,
                        widget.onBudget,
                        placeholder: '尚未设置',
                        warning: budget != null && budget < 0)),
              ])),
        ]),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow(
      {required this.account,
      required this.group,
      required this.balance,
      required this.onActivity,
      required this.onGroup});
  final Account account;
  final AssetClass group;
  final int balance;
  final VoidCallback onActivity, onGroup;
  @override
  Widget build(BuildContext context) {
    final tones = financeTokens(context), text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onActivity,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Icon(financeAssetIcon(group),
              size: 17, color: financeAccent(context)),
          const SizedBox(width: 12),
          Expanded(
              child: OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.start,
                  spacing: 10,
                  children: [
                Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(account.name,
                          style: text.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w500)),
                      InkWell(
                          onTap: onGroup,
                          child: Text(
                              group == AssetClass.housingFund
                                  ? '受限资产 · 公积金'
                                  : group.label,
                              style: text.bodySmall?.copyWith(fontSize: 12))),
                    ]),
                Text(displayAmount(money(balance)),
                    textAlign: TextAlign.end,
                    style: amountStyle(
                        text.bodyMedium!.copyWith(color: tones.ink))),
              ])),
        ]),
      ),
    );
  }
}

class _AccountActivity extends StatefulWidget {
  const _AccountActivity(
      {required this.controller, required this.accountId, this.onEdit});
  final LedgerController controller;
  final String accountId;
  final ValueChanged<LedgerEntry>? onEdit;
  @override
  State<_AccountActivity> createState() => _AccountActivityState();
}

class _AccountActivityState extends State<_AccountActivity> {
  LedgerData? _source;
  DateTime? _through;
  List<FinanceRow> _rows = const [];

  List<FinanceRow> _activity(LedgerData data, DateTime day) {
    if (identical(data, _source) && _through == day) return _rows;
    _source = data;
    _through = day;
    _rows = financeRows(data, DateTime(1), day)
        .where((r) => r.legs.containsKey(widget.accountId))
        .toList()
        .reversed
        .toList();
    return _rows;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final data = widget.controller.data, today = dateOnly(DateTime.now());
        final account =
            data.accounts.where((a) => a.id == widget.accountId).firstOrNull;
        if (account == null)
          return Scaffold(
              appBar: AppBar(title: const Text('账户')),
              body: const Center(child: Text('账户已移除')));
        final position = assetPosition(data, today),
            rows = _activity(data, today);
        final ink = Theme.of(context).colorScheme.onSurfaceVariant;
        return Scaffold(
          appBar: AppBar(title: Text(account.name), actions: [
            IconButton(
                tooltip: '编辑与校准账户',
                icon: const Icon(Icons.edit_outlined),
                onPressed: widget.controller.saving
                    ? null
                    : () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                            builder: (_) => AccountEditor(
                                controller: widget.controller,
                                account: account)))),
          ]),
          body: SafeArea(
              child: FinancePanel(
                  child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 5, 20, 30),
            itemCount: rows.length + 2,
            itemBuilder: (context, index) {
              if (index == 0)
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FinanceMetric(
                          caption: '当前余额（CNY）',
                          value: money(position.balances[account.id] ?? 0,
                              symbol: false),
                          foot: Text(
                              '${assetClassAt(account, today).label} · 截至 ${dateKey(today)}',
                              style: TextStyle(color: ink))),
                      if (account.counterparty.isNotEmpty ||
                          account.dueDate != null)
                        Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                                [
                                  if (account.counterparty.isNotEmpty)
                                    '对方 ${account.counterparty}',
                                  if (account.dueDate != null)
                                    '到期日 ${dateKey(account.dueDate!)}',
                                ].join(' · '),
                                style: TextStyle(color: ink))),
                      FinanceSection('账户流水',
                          trailing: Text('${rows.length} 条',
                              style: TextStyle(color: ink))),
                      if (rows.isEmpty)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text('尚无影响这个账户的账单。',
                                style: TextStyle(color: ink))),
                      const Divider(height: 1),
                    ]);
              if (index == rows.length + 1)
                return FinanceAmountTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('期初余额'),
                    subtitle: Text(account.openingDate == null
                        ? '原账本未记录期初日期'
                        : dateKey(account.openingDate!)),
                    amount: Text(money(account.openingBalanceCents)));
              final row = rows[index - 1], e = row.entry;
              final type = row.allocated
                  ? '按月分摊'
                  : e.refundOf != null
                      ? '退款'
                      : e.valuationCents != null
                          ? '期末估值'
                          : e.category;
              return FinanceAmountTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(e.note.isEmpty ? type : e.note),
                  subtitle: Text('${dateKey(row.date)} · $type'),
                  amount: Text(
                      signedAmount(row.legs[account.id] ?? 0, symbol: true),
                      style: TextStyle(
                          color: e.financeType == FinanceType.investmentReturn
                              ? financePerformance(context, row.investmentCents)
                              : financeTokens(context).neutral,
                          fontFeatures: const [FontFeature.tabularFigures()])),
                  onTap:
                      widget.onEdit == null ? null : () => widget.onEdit!(e));
            },
          ))),
        );
      });
}

class _AssetSnapshots extends StatefulWidget {
  const _AssetSnapshots(this.controller);
  final LedgerController controller;
  @override
  State<_AssetSnapshots> createState() => _AssetSnapshotsState();
}

class _AssetSnapshotsState extends State<_AssetSnapshots> {
  int limit = 120;
  late Future<List<Map<String, Object?>>> contents;
  @override
  void initState() {
    super.initState();
    contents = widget.controller.store.snapshotHistory(limit: limit);
  }

  void load({bool more = false}) => setState(() {
        if (more) limit = (limit + 120).clamp(1, 10000);
        contents = widget.controller.store.snapshotHistory(limit: limit);
      });
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('资产历史快照')),
      body: SafeArea(
          child: FutureBuilder<List<Map<String, Object?>>>(
              future: contents,
              builder: (context, state) {
                if (state.hasError)
                  return Center(
                      child: Padding(
                          padding: const EdgeInsets.all(18),
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            const Text('暂时无法读取资产快照。'),
                            TextButton(
                                onPressed: () => load(),
                                child: const Text('重试')),
                          ])));
                if (!state.hasData)
                  return const Center(child: CircularProgressIndicator());
                final rows = state.requireData;
                if (rows.isEmpty)
                  return const Center(
                      child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('还没有已保存的资产快照。')));
                return FinancePanel(
                    child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                  itemCount: rows.length + 1,
                  itemBuilder: (context, i) {
                    if (i == rows.length)
                      return rows.length == limit && limit < 10000
                          ? TextButton(
                              onPressed: () => load(more: true),
                              child: const Text('查看更多'))
                          : const SizedBox.shrink();
                    final row = rows[i],
                        assets = row['assets'] as int,
                        debts = row['debts'] as int,
                        unclassified = row['unclassified'] as int;
                    final net = assets - debts + unclassified;
                    return ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.fromLTRB(0, 0, 0, 14),
                      title: Text(
                          '${row['as_of']}  ·  ${row['series'] == 'observation' ? '当时观测' : '当前修订'}'),
                      subtitle: Text('净资产 ${money(net)}'),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final item in [
                          MapEntry('已分类资产', assets),
                          MapEntry('已分类负债', debts),
                          MapEntry('待分类净额', unclassified),
                          MapEntry('可支配资产', row['spendable'] as int)
                        ])
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(children: [
                                Expanded(child: Text(item.key)),
                                Text(money(item.value))
                              ])),
                        const SizedBox(height: 7),
                        Text(
                            '账本修订 ${row['revision']} · 统计口径 v${row['policy_version']}',
                            style: Theme.of(context).textTheme.labelSmall),
                      ],
                    );
                  },
                ));
              })));
}
