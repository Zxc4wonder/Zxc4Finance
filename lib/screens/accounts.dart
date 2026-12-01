import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller.dart';
import '../finance.dart';
import '../finance_widgets.dart';
import '../ui.dart';

class AccountsScreen extends StatelessWidget {
  final LedgerController controller;
  const AccountsScreen({super.key, required this.controller});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final data = controller.data, theme = Theme.of(context);
        final position = assetPosition(data, DateTime.now());
        return Scaffold(
            appBar: AppBar(title: const Text('账户资产')),
            body: ListView(padding: RecorderLayout.formPage, children: [
              FinanceMetric(
                  caption: '净资产',
                  value: money(position.netCents),
                  foot: Text('${data.accounts.length} 个账户',
                      style: TextStyle(color: financeTokens(context).muted))),
              if (data.accounts.isEmpty)
                const EmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: '添加你的第一个账户',
                    description: '输入账户名称和当前余额即可，\n不需要银行卡号，也不连接银行。'),
              for (final account in data.accounts)
                FinanceAmountTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                    leading: Icon(financeAssetIcon(account.assetClass),
                        color: financeAssetColor(context, account.assetClass)),
                    title: Text(account.name),
                    subtitle: Text(account.assetClass.label),
                    amount: AmountText(position.balances[account.id] ?? 0),
                    onTap: controller.saving
                        ? null
                        : () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                                builder: (_) => AccountEditor(
                                    controller: controller,
                                    account: account)))),
              const SizedBox(height: 20),
              FilledButton.icon(
                  onPressed: controller.saving
                      ? null
                      : () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) =>
                                  AccountEditor(controller: controller))),
                  icon: const Icon(Icons.add),
                  label: const Text('添加账户')),
              const SizedBox(height: 12),
              ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('账户余额说明'),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  childrenPadding: const EdgeInsets.only(bottom: 12),
                  children: [
                    Text('收支更新余额，账户间转账只改变资金所在账户。点选账户可编辑或校准余额；投资账户可在盘点时更新市值。',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: financeTokens(context).muted)),
                  ]),
              const SizedBox(height: 24),
            ]));
      });
}

class AccountEditor extends StatefulWidget {
  final LedgerController controller;
  final Account? account;
  final AssetClass? initialClass;
  const AccountEditor(
      {super.key, required this.controller, this.account, this.initialClass});
  @override
  State<AccountEditor> createState() => _AccountEditorState();
}

class _AccountEditorState extends State<AccountEditor> {
  final form = GlobalKey<FormState>();
  late final TextEditingController name, balance;
  bool busy = false;
  final counterparty = TextEditingController();
  DateTime? dueDate, verifiedOpening;
  late final int originalBalance;
  late final String originalBalanceText;
  late AssetClass classification;
  late DateTime effectiveDate;
  @override
  void initState() {
    super.initState();
    effectiveDate = dateOnly(DateTime.now());
    counterparty.text = widget.account?.counterparty ?? '';
    dueDate = widget.account?.dueDate;
    verifiedOpening = widget.account?.openingDate;
    classification =
        widget.account?.assetClass ?? widget.initialClass ?? AssetClass.cash;
    name = TextEditingController(text: widget.account?.name ?? '');
    originalBalance = widget.account == null
        ? 0
        : assetPosition(widget.controller.data, DateTime.now())
                .balances[widget.account!.id] ??
            0;
    originalBalanceText =
        money(originalBalance, symbol: false).replaceAll(',', '');
    balance = TextEditingController(text: originalBalanceText);
  }

  @override
  void dispose() {
    counterparty.dispose();
    name.dispose();
    balance.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    final unchanged = balance.text.trim() == originalBalanceText;
    final cents =
        unchanged ? originalBalance : parseMoney(balance.text.trim())!;
    final cleanName = name.text.trim();
    if (widget.controller.data.accounts.any((a) =>
        a.id != widget.account?.id &&
        a.name.toLowerCase() == cleanName.toLowerCase())) {
      showError(context, '已经有同名账户，请换一个名称。');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.controller.update((data) {
        final existing = widget.account;
        if (existing == null)
          return data.copyWith(accounts: [
            ...data.accounts,
            Account(
                id: newId(),
                name: cleanName,
                openingBalanceCents: cents,
                openingDate: effectiveDate,
                counterparty: counterparty.text.trim(),
                dueDate: dueDate,
                classHistory: [AccountPolicy(effectiveDate, classification)])
          ]);
        final current =
            data.accounts.where((a) => a.id == existing.id).firstOrNull;
        if (current == null) throw StateError('该账户已删除，请返回后重试。');
        final today = dateOnly(DateTime.now());
        final currentBalance =
            assetPosition(data, today).balances[existing.id] ?? 0;
        if (!unchanged && currentBalance != originalBalance)
          throw StateError('账户余额已变化，请重新打开后核对校准金额。');
        final delta = unchanged ? 0 : cents - currentBalance;
        final afterMark = delta != 0 &&
            data.entries.any((e) =>
                e.accountId == existing.id &&
                e.valuationCents != null &&
                dateKey(e.date) == dateKey(today));
        final history = [...current.classHistory];
        if (classification != assetClassAt(current, effectiveDate)) {
          history.removeWhere(
              (p) => dateKey(p.effectiveFrom) == dateKey(effectiveDate));
          history.add(AccountPolicy(effectiveDate, classification));
          history.sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
        }
        return data.copyWith(
            accounts: data.accounts
                .map((a) => a.id == existing.id
                    ? a.copyWith(
                        name: cleanName,
                        openingDate: verifiedOpening,
                        classHistory: history,
                        counterparty: counterparty.text.trim(),
                        dueDate: dueDate)
                    : a)
                .toList(),
            entries: [
              ...data.entries,
              if (delta != 0)
                LedgerEntry(
                    id: newId(),
                    kind: EntryKind.adjustment,
                    postValuationAdjustment: afterMark,
                    amountCents: delta,
                    accountId: existing.id,
                    toAccountId: null,
                    category: '余额校准',
                    note: '手动校准余额',
                    date: dateOnly(DateTime.now()),
                    recurringKey: null)
            ]);
      });
      if (mounted) {
        showMessage(context, widget.account == null ? '账户已添加' : '账户已保存');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> delete() async {
    final account = widget.account!;
    final data = widget.controller.data;
    if (data.goals.any((goal) => goal.accountId == account.id) ||
        data.entries.any(
            (e) => e.accountId == account.id || e.toAccountId == account.id) ||
        data.rules.any(
            (r) => r.accountId == account.id || r.toAccountId == account.id)) {
      showError(context, '这个账户被账目、规则或目标使用，不能删除。');
      return;
    }
    if (!await confirm(context,
        title: '删除账户？',
        message: '将删除「${account.name}」及其初始余额。',
        action: '删除')) return;
    if (!mounted) return;
    setState(() => busy = true);
    try {
      await widget.controller.update((d) => d.copyWith(
          accounts: d.accounts.where((a) => a.id != account.id).toList()));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(
          title: Text(widget.account == null ? '添加账户' : '管理账户'),
          actions: [
            if (widget.account != null)
              IconButton(
                  tooltip: '删除账户',
                  onPressed: busy ? null : delete,
                  icon: const Icon(Icons.delete_outline))
          ]),
      body: Form(
          key: form,
          child: ListView(padding: RecorderLayout.formPage, children: [
            TextFormField(
                controller: name,
                enabled: !busy,
                maxLength: 40,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                    labelText: '账户名称', hintText: '如：招商银行、微信钱包、基金账户'),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? '请输入账户名称' : null),
            const SizedBox(height: 20),
            DropdownButtonFormField<AssetClass>(
              initialValue: classification,
              decoration: const InputDecoration(labelText: '账户分类'),
              items: [
                for (final value in AssetClass.values)
                  DropdownMenuItem(value: value, child: Text(value.label))
              ],
              onChanged:
                  busy ? null : (v) => setState(() => classification = v!),
            ),
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(widget.account == null ? '期初生效日' : '分类生效日'),
                subtitle: Text(dateKey(effectiveDate)),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: busy
                    ? null
                    : () async {
                        final value = await showDatePicker(
                            context: context,
                            initialDate: effectiveDate,
                            firstDate: DateTime(1),
                            lastDate: dateOnly(DateTime.now()));
                        if (value != null && mounted)
                          setState(() => effectiveDate = value);
                      }),
            if (widget.account != null)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('期初生效日'),
                  subtitle: Text(verifiedOpening == null
                      ? '旧账日期未知，可按原始凭据确认'
                      : dateKey(verifiedOpening!)),
                  trailing: const Icon(Icons.calendar_today_outlined),
                  onTap: busy
                      ? null
                      : () async {
                          final oldest = widget.controller.data.entries
                              .where((e) =>
                                  e.accountId == widget.account!.id ||
                                  e.toAccountId == widget.account!.id)
                              .map((e) => e.date)
                              .fold(
                                  dateOnly(DateTime.now()),
                                  (earliest, day) =>
                                      day.isBefore(earliest) ? day : earliest);
                          final initial = verifiedOpening ?? oldest;
                          final selected = await showDatePicker(
                              context: context,
                              initialDate:
                                  initial.isAfter(oldest) ? oldest : initial,
                              firstDate: DateTime(1),
                              lastDate: oldest,
                              helpText: '确认期初金额实际生效的日期');
                          if (selected != null && mounted)
                            setState(() => verifiedOpening = selected);
                        }),
            if ([
              AssetClass.liability,
              AssetClass.receivable,
              AssetClass.deposit
            ].contains(classification)) ...[
              TextFormField(
                  controller: counterparty,
                  enabled: !busy,
                  maxLength: 80,
                  decoration: const InputDecoration(labelText: '往来对方（选填）')),
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('预计到期日'),
                  subtitle: Text(dueDate == null ? '未设置' : dateKey(dueDate!)),
                  trailing: dueDate == null
                      ? const Icon(Icons.calendar_today_outlined)
                      : IconButton(
                          tooltip: '清除到期日',
                          icon: const Icon(Icons.close),
                          onPressed: busy
                              ? null
                              : () => setState(() => dueDate = null)),
                  onTap: busy
                      ? null
                      : () async {
                          final value = await showDatePicker(
                              context: context,
                              initialDate: dueDate ?? dateOnly(DateTime.now()),
                              firstDate: DateTime(1),
                              lastDate: DateTime(9999, 12, 31));
                          if (value != null && mounted)
                            setState(() => dueDate = value);
                        }),
            ],
            if (classification == AssetClass.liability)
              const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('欠款填负数，溢缴金额填正数。')),
            TextFormField(
                controller: balance,
                enabled: !busy,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]'))
                ],
                decoration: InputDecoration(
                    labelText: widget.account == null ? '初始余额' : '当前余额',
                    prefixText: '¥ '),
                validator: (v) => v?.trim() != originalBalanceText &&
                        parseMoney(v ?? '') == null
                    ? '请输入有效金额，最多两位小数'
                    : null),
            const SizedBox(height: 16),
            Text(
                widget.account == null
                    ? '初始余额应作为记账起点。若准备补录历史账目，请填写尚未包含这些账目的余额，避免重复计算。'
                    : '修改金额会生成一笔「余额校准」，不会计入消费或收入报表。',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 28),
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? '正在保存…' : '保存账户')),
          ])));
}
