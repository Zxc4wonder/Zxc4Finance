import 'package:flutter/material.dart';
import '../appearance.dart' show RecorderLayout;
import '../controller.dart';
import '../finance.dart';
import '../ui.dart';
import 'accounts.dart';

enum _Action {
  refund('退款／预付终止', null, null),
  advance('代垫待收', AssetClass.cash, AssetClass.receivable),
  collect('收回垫款', AssetClass.receivable, AssetClass.cash),
  deposit('支付押金', AssetClass.cash, AssetClass.deposit),
  release('退回押金', AssetClass.deposit, AssetClass.cash),
  credit('借款到账', AssetClass.liability, AssetClass.cash),
  repay('偿还借款', AssetClass.cash, AssetClass.liability),
  restricted('缴存公积金', AssetClass.cash, AssetClass.housingFund),
  withdraw('提取公积金', AssetClass.housingFund, AssetClass.cash),
  invest('申购投资', AssetClass.cash, AssetClass.investment),
  redeem('赎回投资', AssetClass.investment, AssetClass.cash),
  dividend('收到投资收益', null, null),
  fee('投资费用', null, null),
  valuation('期末估值', AssetClass.investment, null),
  prepay('预付费用', AssetClass.cash, AssetClass.prepaid),
  movement('资产转移', null, null);

  const _Action(this.label, this.from, this.to);
  final String label;
  final AssetClass? from, to;
  bool get transfersFunds => to != null || this == movement;
}

_Action _entryAction(LedgerData data, LedgerEntry? entry) {
  if (entry == null) return _Action.advance;
  if (entry.refundOf != null) return _Action.refund;
  if (entry.financeType == FinanceType.prepayment) return _Action.prepay;
  if (entry.valuationCents != null) return _Action.valuation;
  if (entry.financeType == FinanceType.investmentReturn) {
    return entry.kind == EntryKind.expense ? _Action.fee : _Action.dividend;
  }
  // Imported movement categories are user data, not stable operation IDs.
  if (entry.extraExpenseCents != 0) return _Action.repay;
  final transfers =
      _Action.values.where((a) => a.to != null && a != _Action.prepay);
  final named = transfers.where((a) => a.label == entry.category).firstOrNull;
  if (named != null) return named;
  AssetClass? classification(String? id) {
    final account = data.accounts.where((a) => a.id == id).firstOrNull;
    return account == null ? null : assetClassAt(account, entry.date);
  }

  final from = classification(entry.accountId),
      to = classification(entry.toAccountId);
  return transfers.where((a) => a.from == from && a.to == to).firstOrNull ??
      _Action.movement;
}

String movementLabel(LedgerData data, LedgerEntry entry) =>
    _entryAction(data, entry).label;

String _decimal(int value) =>
    '${value < 0 ? '-' : ''}${value.abs() ~/ 100}.${(value.abs() % 100).toString().padLeft(2, '0')}';
Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(children: [
      Expanded(child: Text(label)),
      const SizedBox(width: 12),
      Flexible(child: Text(value, textAlign: TextAlign.end))
    ]));
InputDecoration _field(String label) => InputDecoration(labelText: label);

class FinanceToolsScreen extends StatelessWidget {
  const FinanceToolsScreen(
      {super.key, required this.controller, this.entry, this.initialTab = 0});
  final LedgerController controller;
  final LedgerEntry? entry;
  final int initialTab;
  @override
  Widget build(BuildContext context) {
    if (entry != null)
      return Scaffold(
          appBar: AppBar(title: const Text('财务交易')),
          body: _OperationForm(controller: controller, entry: entry));
    if (initialTab == 1) {
      return Scaffold(
        appBar: AppBar(title: const Text('历史储蓄目标')),
        body: _LegacySavingsGoals(controller),
      );
    }
    return DefaultTabController(
        initialIndex: initialTab == 2 ? 1 : 0,
        length: 2,
        child: Scaffold(
          appBar: AppBar(
              title: const Text('财务工具'),
              bottom: const TabBar(tabs: [Tab(text: '记账'), Tab(text: '增长预测')])),
          body: TabBarView(children: [
            _OperationForm(controller: controller),
            _Forecast(controller)
          ]),
        ));
  }
}

class _OperationForm extends StatefulWidget {
  const _OperationForm({required this.controller, this.entry});
  final LedgerController controller;
  final LedgerEntry? entry;
  @override
  State<_OperationForm> createState() => _OperationState();
}

class _OperationState extends State<_OperationForm> {
  final amount = TextEditingController(),
      extra = TextEditingController(),
      memo = TextEditingController(),
      months = TextEditingController(text: '3'),
      category = TextEditingController(text: '居住');
  late DateTime day, service;
  late _Action action;
  late final _Action originalAction;
  int? originalClosingCents;
  String? from, to, refundOf;
  bool terminate = false;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    day = e?.date ?? dateOnly(DateTime.now());
    service = e?.firstServiceMonth ?? DateTime(day.year, day.month);
    originalAction = _entryAction(widget.controller.data, e);
    action = originalAction;
    if (e != null) {
      if (e.valuationCents != null) {
        originalClosingCents =
            assetPosition(widget.controller.data, day).balances[e.accountId]!;
      }
      amount.text = _decimal(originalClosingCents ?? e.amountCents);
      if (e.extraExpenseCents > 0) extra.text = _decimal(e.extraExpenseCents);
      memo.text = e.note;
      if (e.financeType == FinanceType.prepayment) {
        months.text = e.prepaymentMonths.toString();
        category.text = e.category;
      }
      refundOf = e.refundOf;
      terminate = e.terminatePrepayment;
      from = e.accountId;
      to = e.toAccountId;
    }
    _defaults();
  }

  @override
  void dispose() {
    for (final c in [amount, extra, memo, months, category]) {
      c.dispose();
    }
    super.dispose();
  }

  List<Account> _eligible(AssetClass? type, String? prior) =>
      widget.controller.data.accounts
          .where((a) =>
              a.id == prior ||
              (type == null || assetClassAt(a, day) == type) &&
                  (a.openingDate == null || !a.openingDate!.isAfter(day)))
          .toList();
  void _defaults() {
    from ??= _eligible(action.from, null).firstOrNull?.id;
    if (action == _Action.refund) {
      if (!refundSources.any((e) => e.id == refundOf))
        refundOf = refundSources.firstOrNull?.id;
    }
    to ??=
        _eligible(action.to, null).where((a) => a.id != from).firstOrNull?.id;
  }

  List<LedgerEntry> get refundSources => widget.controller.data.entries
      .where((e) =>
          e.id != widget.entry?.id &&
          !e.date.isAfter(day) &&
          (e.financeType == FinanceType.prepayment ||
              e.kind == EntryKind.expense &&
                  e.financeType == FinanceType.standard))
      .toList()
    ..sort((a, b) => b.date.compareTo(a.date));
  Future<void> _date(bool first) async {
    final value = await showDatePicker(
        context: context,
        initialDate: first ? service : day,
        firstDate: first ? DateTime(day.year, day.month) : DateTime(1),
        lastDate: first
            ? DateTime(9999, 12, 31)
            : day.isAfter(dateOnly(DateTime.now()))
                ? day
                : dateOnly(DateTime.now()));
    if (value == null || !mounted) return;
    setState(() {
      if (first) {
        service = DateTime(value.year, value.month);
      } else {
        day = value;
        if (service.isBefore(DateTime(day.year, day.month)))
          service = DateTime(day.year, day.month);
        if (action == _Action.refund &&
            !refundSources.any((e) => e.id == refundOf)) {
          refundOf = refundSources.firstOrNull?.id;
          terminate = false;
        }
        if (widget.entry == null) {
          from = null;
          to = null;
          _defaults();
        }
      }
    });
  }

  Widget _account(String label, bool source) {
    final type = source ? action.from : action.to, value = source ? from : to;
    final options =
        _eligible(type, value).where((a) => source || a.id != from).toList();
    if (options.isEmpty)
      return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${type?.label ?? '资金'}账户'),
          subtitle: Text(action == _Action.prepay && !source
              ? '保存时将建立专用预付账户'
              : '需要先添加对应类别的账户'),
          trailing: TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      await Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) => AccountEditor(
                                  controller: widget.controller,
                                  initialClass: type)));
                      if (mounted) setState(_defaults);
                    },
              child: const Text('添加')));
    return DropdownButtonFormField<String>(
        key: ValueKey('${action.name}/$label/$value'),
        initialValue: options.any((a) => a.id == value) ? value : null,
        isExpanded: true,
        decoration: _field(label),
        items: [
          for (final a in options)
            DropdownMenuItem(value: a.id, child: Text(a.name))
        ],
        onChanged: busy
            ? null
            : (id) => setState(() {
                  if (source) {
                    from = id;
                    if (to == id) to = null;
                    _defaults();
                  } else {
                    to = id;
                  }
                }));
  }

  Future<void> save() async {
    if (busy) return;
    try {
      final cents = parseMoney(amount.text);
      if (cents == null ||
          cents < 0 ||
          cents == 0 &&
              action != _Action.valuation &&
              !(action == _Action.refund && terminate))
        throw const FormatException('请输入有效金额，最多两位小数。');
      if (from == null) throw const FormatException('请选择账户。');
      if (action == _Action.refund && refundOf == null)
        throw const FormatException('请选择要退款的原交易。');
      if (action.transfersFunds && to == null && action != _Action.prepay)
        throw const FormatException('请选择目标账户。');
      if (action.transfersFunds && from == to)
        throw const FormatException('请选择两个不同账户。');
      final count = int.tryParse(months.text.trim()) ?? 0;
      if (action == _Action.prepay &&
          (count < 1 || count > 120 || category.text.trim().isEmpty))
        throw const FormatException('请填写消费分类和 1 至 120 个受益月。');
      final interest = action == _Action.repay && extra.text.trim().isNotEmpty
          ? parseMoney(extra.text)
          : 0;
      if (interest == null || interest < 0)
        throw const FormatException('利息金额无效。');
      setState(() => busy = true);
      await widget.controller.update((data) {
        final prior = widget.entry;
        if (prior != null &&
            !identical(
                data.entries.where((e) => e.id == prior.id).firstOrNull, prior))
          throw StateError('交易已变化，请重新打开。');
        // A memo edit must retain the saved observation, even if a later
        // correction changed its effective gain or current closing balance.
        if (action == _Action.valuation &&
            prior != null &&
            cents == originalClosingCents &&
            prior.accountId == from &&
            prior.date == day) {
          return data.copyWith(entries: [
            for (final e in data.entries)
              e.id == prior.id ? prior.copyWith(note: memo.text.trim()) : e
          ]);
        }
        final base = prior == null
            ? data
            : data.copyWith(
                entries: data.entries.where((e) => e.id != prior.id).toList());
        final accounts = [...base.accounts];
        var destination = to;
        if (action == _Action.prepay && destination == null) {
          destination = newId();
          accounts.add(Account(
              id: destination,
              name: '预付费用',
              openingBalanceCents: 0,
              openingDate: day,
              classHistory: [AccountPolicy(day, AssetClass.prepaid)]));
        }
        final type = action == _Action.refund
            ? FinanceType.standard
            : action == _Action.prepay
                ? FinanceType.prepayment
                : action.transfersFunds
                    ? FinanceType.movement
                    : FinanceType.investmentReturn;
        final kind = action.transfersFunds
            ? EntryKind.transfer
            : action == _Action.valuation
                ? EntryKind.adjustment
                : action == _Action.fee
                    ? EntryKind.expense
                    : EntryKind.income;
        final needsBalance = [
          _Action.valuation,
          _Action.collect,
          _Action.release
        ].contains(action);
        final available =
            needsBalance ? (assetPosition(base, day).balances[from] ?? 0) : 0;
        if ((action == _Action.collect || action == _Action.release) &&
            cents > available) throw StateError('本次收回超过该账户的未结余额。');
        final e = LedgerEntry(
            id: prior?.id ?? newId(),
            kind: kind,
            financeType: type,
            refundOf: action == _Action.refund ? refundOf : null,
            terminatePrepayment: action == _Action.refund && terminate,
            amountCents:
                action == _Action.valuation ? cents - available : cents,
            valuationCents: action == _Action.valuation
                ? closingValuationAnchor(base, from!, day, cents)
                : null,
            accountId: from!,
            toAccountId: !action.transfersFunds ? null : destination,
            category: action == _Action.prepay
                ? category.text.trim()
                : prior != null && originalAction == action
                    ? prior.category
                    : action.label,
            note: memo.text.trim(),
            date: day,
            extraExpenseCents: interest,
            prepaymentMonths: action == _Action.prepay ? count : 0,
            firstServiceMonth: action == _Action.prepay ? service : null,
            recurringKey: prior?.recurringKey);
        return base.copyWith(accounts: accounts, entries: [...base.entries, e]);
      });
      if (mounted) {
        showMessage(context, '已保存交易');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove() async {
    final original = widget.entry!;
    if (!await confirm(context,
        title: '删除这笔交易？',
        message: '账户余额、月度消费和相关历史将随之重新计算。',
        action: '删除')) return;
    if (!mounted) return;
    setState(() => busy = true);
    try {
      await widget.controller.update((d) => deleteLedgerEntry(d, original.id));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cents = parseMoney(amount.text), periods = int.tryParse(months.text);
    var schedule = action == _Action.prepay &&
            cents != null &&
            cents > 0 &&
            periods != null &&
            periods >= 1 &&
            periods <= 120
        ? allocationPeriods(LedgerEntry(
                id: 'preview',
                kind: EntryKind.transfer,
                financeType: FinanceType.prepayment,
                accountId: '',
                toAccountId: '',
                category: '',
                amountCents: cents,
                date: day,
                firstServiceMonth: service,
                prepaymentMonths: periods))
            .toList()
        : <AllocationPeriod>[];
    final original = widget.entry;
    final hasRefunds = original != null &&
        widget.controller.data.entries.any((r) => r.refundOf == original.id);
    if (hasRefunds &&
        schedule.isNotEmpty &&
        original.amountCents == cents &&
        original.firstServiceMonth == service &&
        original.prepaymentMonths == periods &&
        original.date == day) {
      schedule = [
        for (final row in financeRows(
            widget.controller.data, day, schedule.last.date,
            entryIds: {original.id}))
          if (row.allocated) AllocationPeriod(row.date, row.consumptionCents)
      ];
    }
    return ListView(padding: RecorderLayout.formPage, children: [
      DropdownButtonFormField<_Action>(
          initialValue: action,
          decoration: _field('业务类型'),
          isExpanded: true,
          items: [
            for (final a in _Action.values)
              if (a != _Action.movement || a == originalAction)
                DropdownMenuItem(value: a, child: Text(a.label))
          ],
          onChanged: busy
              ? null
              : (a) => setState(() {
                    action = a!;
                    from = null;
                    to = null;
                    refundOf = null;
                    terminate = false;
                    _defaults();
                  })),
      const SizedBox(height: 16),
      _account(
          action == _Action.valuation
              ? '估值账户'
              : !action.transfersFunds
                  ? '收付账户'
                  : '转出账户',
          true),
      if (action.transfersFunds) ...[
        const SizedBox(height: 16),
        _account('转入账户', false)
      ],
      const SizedBox(height: 16),
      TextField(
          controller: amount,
          enabled: !busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _field(action == _Action.valuation
              ? '当日期末总市值（元）'
              : action == _Action.repay
                  ? '偿还本金（元）'
                  : '金额（元）'),
          onChanged: (_) => setState(() {})),
      if (action == _Action.refund) ...[
        const SizedBox(height: 16),
        if (refundSources.isEmpty)
          const Text('截至所选日期，没有可关联的消费或预付交易。')
        else
          DropdownButtonFormField<String>(
            key: ValueKey('refund/${dateKey(day)}/$refundOf'),
            initialValue: refundOf,
            isExpanded: true,
            decoration: _field('原消费或预付交易'),
            items: [
              for (final e in refundSources)
                DropdownMenuItem(
                    value: e.id,
                    child: Text(
                        '${dateKey(e.date)} · ${e.category} · ${money(e.amountCents)}',
                        overflow: TextOverflow.ellipsis))
            ],
            onChanged: busy
                ? null
                : (v) => setState(() {
                      refundOf = v;
                      terminate = false;
                    }),
          ),
        if (refundSources
                .where((e) => e.id == refundOf)
                .firstOrNull
                ?.financeType ==
            FinanceType.prepayment) ...[
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('提前终止剩余分摊'),
              value: terminate,
              onChanged:
                  busy ? null : (value) => setState(() => terminate = value)),
          Text(terminate
              ? '退款先冲未摊余额；未退的剩余预付在本日转为费用，后续月份不再摊销。未收到退款时可填 0 元。'
              : '先退未摊余额；超出部分在退款日冲减消费。原受益月已确认金额保留。'),
        ] else
          const Text('退款在收款日冲减原分类的消费。'),
      ],
      if (action == _Action.repay) ...[
        const SizedBox(height: 12),
        TextField(
            controller: extra,
            enabled: !busy,
            decoration: _field('同笔支付的利息（元，选填）'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true))
      ],
      ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('发生日'),
          trailing: Text(dateKey(day)),
          onTap: busy ? null : () => _date(false)),
      if (action == _Action.prepay) ...[
        TextField(
            controller: category,
            enabled: !busy,
            maxLength: 80,
            decoration: _field('消费分类')),
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('首个受益月'),
            trailing: Text(dateKey(service).substring(0, 7)),
            onTap: busy ? null : () => _date(true)),
        TextField(
            controller: months,
            enabled: !busy,
            decoration: _field('分摊月数'),
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {})),
        if (hasRefunds) const Text('此交易已有关联退款。分摊额按剩余预付资金确定。'),
        if (schedule.isNotEmpty)
          ExpansionTile(
              key: ValueKey(schedule.length),
              tilePadding: EdgeInsets.zero,
              title: Text('每月确认消费 · 共 ${schedule.length} 期'),
              initiallyExpanded: schedule.length <= 3,
              children: [
                for (final row in schedule)
                  _row(dateKey(row.date), money(row.cents))
              ]),
      ],
      if (action == _Action.valuation) const Text('以当日收付完成后的账户总市值计算投资损益。'),
      const SizedBox(height: 12),
      TextField(
          controller: memo,
          enabled: !busy,
          maxLength: 200,
          decoration: _field('备注（选填）')),
      const SizedBox(height: 16),
      FilledButton(
          onPressed: busy ? null : save, child: Text(busy ? '正在保存…' : '保存交易')),
      if (widget.entry != null)
        TextButton(onPressed: busy ? null : remove, child: const Text('删除交易')),
    ]);
  }
}

class _LegacySavingsGoals extends StatelessWidget {
  const _LegacySavingsGoals(this.controller);
  final LedgerController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final data = controller.data;
          final accounts = {
            for (final account in data.accounts) account.id: account,
          };
          return ListView(
            padding: RecorderLayout.formPage,
            children: [
              Text(
                '旧版目标和预留金额保留供查阅。新的储蓄计划和消费额度按账本计算。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: RecorderLayout.headingGap),
              if (data.goals.isEmpty) const Text('没有旧版储蓄目标。'),
              for (final goal in data.goals)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(goal.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(accounts[goal.accountId]?.name ?? ''),
                      Text(
                        '旧版预留 ${money(goal.reservedCents)} / ${money(goal.targetCents)}',
                      ),
                      if (goal.dueDate != null)
                        Text('目标日期 ${dateKey(goal.dueDate!)}'),
                    ],
                  ),
                ),
            ],
          );
        },
      );
}

class _Forecast extends StatefulWidget {
  const _Forecast(this.controller);
  final LedgerController controller;
  @override
  State<_Forecast> createState() => _ForecastState();
}

class _ForecastState extends State<_Forecast> {
  final savings = TextEditingController(),
      rate = TextEditingController(text: '0'),
      share = TextEditingController(text: '0');
  int months = 12;
  int? history;
  @override
  void initState() {
    super.initState();
    history = recentSavings(widget.controller.data, DateTime.now());
    savings.text = history == null ? '' : _decimal(history!);
  }

  @override
  void dispose() {
    savings.dispose();
    rate.dispose();
    share.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.controller.data, today = dateOnly(DateTime.now());
    final start = assetPosition(data, today),
        monthly = parseMoney(savings.text),
        annual = double.tryParse(rate.text),
        allocation = double.tryParse(share.text);
    final valid = monthly != null &&
        annual != null &&
        annual.isFinite &&
        annual >= -100 &&
        annual <= 100 &&
        allocation != null &&
        allocation.isFinite &&
        allocation >= 0 &&
        allocation <= 100;
    final result = valid
        ? forecastAssets(data, today,
            monthlySavings: monthly,
            months: months,
            annualPercent: annual,
            investedFraction: allocation / 100)
        : null;
    return ListView(padding: RecorderLayout.formPage, children: [
      _row('起点 · ${dateKey(today)}', money(start.netCents)),
      Text(
          history == null ? '最近六个完整月份的基准不足，请填写预计月净储蓄。' : '月净储蓄预填最近六个完整月份的平均值。'),
      const SizedBox(height: 20),
      for (final field in [
        (savings, '预计月净储蓄（元）'),
        (rate, '投资年收益率（−100% 至 100%）'),
        (share, '每月储蓄投入投资的比例（%）')
      ])
        Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: TextField(
                controller: field.$1,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                decoration: _field(field.$2),
                onChanged: (_) => setState(() {}))),
      DropdownButtonFormField<int>(
          initialValue: months,
          decoration: _field('预测期限'),
          items: [
            for (final n in [3, 6, 12, 24, 36, 60])
              DropdownMenuItem(value: n, child: Text('$n 个月'))
          ],
          onChanged: (v) => setState(() => months = v!)),
      const Divider(height: 30),
      _row('情景预测 · 期末净资产', result == null ? '待填写' : money(result)),
      const Text(
          '投资余额按等价月收益率计息，预计储蓄于月末投入。出现资金缺口时先动用现金及指定投资份额，剩余缺口继续从投资余额弥补；不足部分反映为净资产减少。'),
    ]);
  }
}
