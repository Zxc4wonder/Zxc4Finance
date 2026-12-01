import 'package:flutter/material.dart';

import '../controller.dart';
import '../domain.dart';
import '../finance_widgets.dart' show financeKindColor, RecorderLayout;
import '../ui.dart';
import 'accounts.dart';

String _frequency(RecurringRule rule) => switch (rule.unit) {
      RepeatUnit.daily => '每天',
      RepeatUnit.weekly =>
        '每周${['一', '二', '三', '四', '五', '六', '日'][rule.startDate.weekday - 1]}',
      RepeatUnit.monthly => '每月 ${rule.startDate.day} 日',
    };

class RecurringScreen extends StatelessWidget {
  const RecurringScreen({super.key, required this.controller});

  final LedgerController controller;

  Future<void> _edit(BuildContext context, [RecurringRule? rule]) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _RuleEditor(controller: controller, rule: rule),
        ),
      );

  Future<void> _toggle(
    BuildContext context,
    RecurringRule rule,
    bool enabled,
  ) async {
    try {
      final today = dateOnly(DateTime.now());
      await controller.update(
        (data) => data.copyWith(
          rules: data.rules
              .map(
                (item) => item.id == rule.id
                    ? item.copyWith(enabled: enabled, processedThrough: today)
                    : item,
              )
              .toList(),
        ),
      );
      if (context.mounted) {
        showMessage(context, enabled ? '已启用，从明天起按计划记账。' : '已暂停，历史账单保留。');
      }
    } catch (error) {
      if (context.mounted) showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final theme = Theme.of(context);
          final data = controller.data;
          final busy = controller.saving ||
              controller.loading ||
              controller.error != null;
          return Scaffold(
            appBar: AppBar(title: const Text('固定收支')),
            floatingActionButton: data.accounts.isEmpty
                ? null
                : FloatingActionButton.extended(
                    onPressed: busy ? null : () => _edit(context),
                    icon: const Icon(Icons.add),
                    label: const Text('添加规则'),
                  ),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(RecorderLayout.edge,
                  RecorderLayout.headingGap, RecorderLayout.edge, 112),
              children: [
                Text('让规律的收支自动入账', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  '房租、订阅、基金定投都可以按天、周或月记录。打开应用时自动补记到期账目；超过 30 笔时先确认。不会真实扣款。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                if (data.accounts.isEmpty)
                  EmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: '先添加一个账户',
                    description: '先录入账户，再设置自动收入、支出或转账。',
                    action: '添加账户',
                    onAction: busy
                        ? null
                        : () => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    AccountEditor(controller: controller))),
                  )
                else if (data.rules.isEmpty)
                  const EmptyState(
                    icon: Icons.event_repeat_outlined,
                    title: '把固定的收支交给日历',
                    description: '添加第一条规则。基金定投可选「转账」，在自己的账户之间移动资金，不计入消费。',
                  )
                else ...[
                  for (var i = 0; i < data.rules.length; i++) ...[
                    if (i > 0) const Divider(height: 28),
                    _RuleRow(
                      rule: data.rules[i],
                      data: data,
                      busy: busy,
                      onEdit: () => _edit(context, data.rules[i]),
                      onToggle: (enabled) =>
                          _toggle(context, data.rules[i], enabled),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text(
                    '修改或恢复规则后，从明天开始按新规则记录；暂停期间不补记，历史账单保持不变。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      );
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({
    required this.rule,
    required this.data,
    required this.busy,
    required this.onEdit,
    required this.onToggle,
  });

  final RecurringRule rule;
  final LedgerData data;
  final bool busy;
  final VoidCallback onEdit;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final expired = rule.endDate != null &&
        rule.endDate!.isBefore(dateOnly(DateTime.now()));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: InkWell(
            onTap: busy ? null : onEdit,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(rule.name, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AmountText(rule.amountCents,
                          color: financeKindColor(context, rule.kind)),
                      Text(
                        '${_frequency(rule)} · ${kindLabel(rule.kind)}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    rule.kind == EntryKind.transfer
                        ? '${accountName(data, rule.accountId)} → ${accountName(data, rule.toAccountId)}'
                        : '${accountName(data, rule.accountId)} · ${rule.category}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    expired
                        ? '已到结束日期'
                        : rule.enabled
                            ? '已启用 · 点按编辑'
                            : '已暂停 · 点按编辑',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Semantics(
          label: '${rule.name}，${rule.enabled ? '暂停' : '启用'}规则',
          child: Switch(value: rule.enabled, onChanged: busy ? null : onToggle),
        ),
      ],
    );
  }
}

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({required this.controller, this.rule});

  final LedgerController controller;
  final RecurringRule? rule;

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _amount;
  late EntryKind _kind;
  late RepeatUnit _unit;
  late DateTime _start;
  DateTime? _end;
  String? _account;
  String? _destination;
  late String _category;
  late bool _enabled;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final accounts = widget.controller.data.accounts;
    _name = TextEditingController(text: rule?.name ?? '');
    _amount = TextEditingController(
      text: rule == null
          ? ''
          : '${rule.amountCents ~/ 100}.${(rule.amountCents % 100).toString().padLeft(2, '0')}',
    );
    _kind = rule?.kind ?? EntryKind.expense;
    _unit = rule?.unit ?? RepeatUnit.monthly;
    _start = rule?.startDate ?? dateOnly(DateTime.now());
    _end = rule?.endDate;
    _account = rule?.accountId ?? (accounts.isEmpty ? null : accounts.first.id);
    _destination = rule?.toAccountId;
    _category = rule?.category ?? expenseCategories.first;
    _enabled = rule?.enabled ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _chooseDate({required bool end}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: end ? (_end ?? _start) : _start,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      helpText: end ? '选择结束日期（含当天）' : '选择首次记账日期',
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (end) {
        _end = picked;
      } else {
        _start = picked;
      }
    });
  }

  Future<void> _save() async {
    if (_saving || !(_form.currentState?.validate() ?? false)) return;
    if (_end != null && _end!.isBefore(_start)) {
      setState(() => _error = '结束日期不能早于首次记账日期。');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final today = dateOnly(DateTime.now());
      final rule = RecurringRule(
        id: widget.rule?.id ?? newId(),
        name: _name.text.trim(),
        kind: _kind,
        amountCents: parseMoney(_amount.text)!,
        accountId: _account!,
        toAccountId: _kind == EntryKind.transfer ? _destination : null,
        category: _kind == EntryKind.transfer ? '转账' : _category,
        unit: _unit,
        startDate: _start,
        endDate: _end,
        enabled: _enabled,
        processedThrough: widget.rule == null ? null : today,
      );
      if (widget.rule == null) {
        final pending = pendingRecurring(
          widget.controller.data.copyWith(rules: [rule]),
          today,
        );
        if (pending.isNotEmpty) {
          final total = pending.fold<int>(
            0,
            (sum, entry) => sum + entry.amountCents,
          );
          final accepted = await confirm(
            context,
            title: '保存并记入 ${pending.length} 笔账单？',
            message:
                '${shortDate(pending.first.date)}至${shortDate(pending.last.date)}，'
                '${kindLabel(rule.kind)}合计 ${money(total)}。\n\n'
                '${rule.kind == EntryKind.transfer ? '将调整转出和转入账户的余额，净资产不变。' : '这些账单会同步调整所选账户的余额。'}'
                '请确认起始余额没有重复包含这些账单。',
            action: '保存并记账',
          );
          if (!mounted || !accepted) return;
        }
      }
      await widget.controller.update((data) {
        if (widget.rule != null) {
          if (!data.rules.any((item) => item.id == rule.id))
            throw StateError('规则已被删除，请返回列表重试。');
          return data.copyWith(
            rules: data.rules
                .map((item) => item.id == rule.id ? rule : item)
                .toList(),
          );
        }
        // Apply only the new rule. Unrelated overdue rules keep their own
        // catch-up confirmation instead of being silently posted here.
        final applied = applyRecurring(data.copyWith(rules: [rule]), today);
        return data.copyWith(
          entries: applied.entries,
          rules: [...data.rules, ...applied.rules],
        );
      });
      if (!mounted) return;
      Navigator.pop(context);
      showMessage(context, widget.rule == null ? '固定收支已保存。' : '规则已更新，从明天起生效。');
    } catch (error) {
      if (mounted)
        setState(
          () => _error = error.toString().replaceFirst(
                RegExp(r'^(FormatException|Bad state):\s*'),
                '',
              ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (_saving) return;
    final accepted = await confirm(
      context,
      title: '删除「${widget.rule!.name}」？',
      message: '停止以后按此规则记账。已经生成的历史账单和账户余额保持不变。',
      action: '删除规则',
    );
    if (!mounted || !accepted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.update(
        (data) => data.copyWith(
          rules:
              data.rules.where((item) => item.id != widget.rule!.id).toList(),
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accounts = widget.controller.data.accounts;
    final categories =
        _kind == EntryKind.income ? incomeCategories : expenseCategories;
    final categoryOptions = {
      _category,
      ...categories,
    }.where((item) => item.isNotEmpty).toList();
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.rule == null ? '添加固定收支' : '编辑固定收支'),
          actions: [
            if (widget.rule != null)
              IconButton(
                tooltip: '删除规则',
                onPressed: _saving ? null : _delete,
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        body: Form(
          key: _form,
          child: ListView(
            padding: RecorderLayout.formPage,
            children: [
              if (widget.rule != null) ...[
                Text(
                  '修改或恢复规则后，从明天起生效；今天及之前不补记，已生成的账单不变。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
              ],
              TextFormField(
                controller: _name,
                enabled: !_saving,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: '名称',
                  hintText: '如房租、基金定投',
                ),
                textInputAction: TextInputAction.next,
                validator: (value) =>
                    value == null || value.trim().isEmpty ? '请输入规则名称' : null,
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<EntryKind>(
                  segments: const [
                    ButtonSegment(value: EntryKind.expense, label: Text('支出')),
                    ButtonSegment(value: EntryKind.income, label: Text('收入')),
                    ButtonSegment(value: EntryKind.transfer, label: Text('转账')),
                  ],
                  selected: {_kind},
                  showSelectedIcon: false,
                  onSelectionChanged: _saving
                      ? null
                      : (selected) => setState(() {
                            _kind = selected.single;
                            _category = _kind == EntryKind.income
                                ? incomeCategories.first
                                : expenseCategories.first;
                          }),
                ),
              ),
              if (_kind == EntryKind.transfer) ...[
                const SizedBox(height: 10),
                Text(
                  '基金定投可从银行卡转入投资账户，不计入消费。投资市值需手动校准。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              TextFormField(
                controller: _amount,
                style: TextStyle(color: financeKindColor(context, _kind)),
                enabled: !_saving,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '每次金额',
                  prefixText: '¥ ',
                  hintText: '0.00',
                ),
                validator: (value) {
                  final amount = parseMoney(value ?? '');
                  return amount == null || amount <= 0
                      ? '请输入大于 0 的金额，最多两位小数'
                      : null;
                },
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                initialValue: _account,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _kind == EntryKind.income ? '入账账户' : '来源账户',
                ),
                items: [
                  for (final account in accounts)
                    DropdownMenuItem(
                      value: account.id,
                      child: Text(
                        account.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() {
                          _account = value;
                          if (_destination == value) _destination = null;
                        }),
                validator: (value) => value == null ? '请选择账户' : null,
              ),
              if (_kind == EntryKind.transfer) ...[
                const SizedBox(height: 20),
                DropdownButtonFormField<String>(
                  key: ValueKey('destination-$_account'),
                  initialValue: _destination,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '转入账户'),
                  items: [
                    for (final account in accounts.where(
                      (item) => item.id != _account,
                    ))
                      DropdownMenuItem(
                        value: account.id,
                        child: Text(
                          account.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _destination = value),
                  validator: (value) =>
                      value == null || value == _account ? '请选择另一个转入账户' : null,
                ),
                if (accounts.length < 2)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '转账需要至少两个账户，请先到账户与资产中添加。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
              ] else ...[
                const SizedBox(height: 20),
                DropdownButtonFormField<String>(
                  key: ValueKey('category-$_kind'),
                  initialValue: _category,
                  decoration: const InputDecoration(labelText: '分类'),
                  items: [
                    for (final category in categoryOptions)
                      DropdownMenuItem(value: category, child: Text(category)),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _category = value!),
                  validator: (value) => value == null ? '请选择分类' : null,
                ),
              ],
              const SizedBox(height: 28),
              Text('记账计划', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<RepeatUnit>(
                  segments: const [
                    ButtonSegment(value: RepeatUnit.daily, label: Text('每天')),
                    ButtonSegment(value: RepeatUnit.weekly, label: Text('每周')),
                    ButtonSegment(value: RepeatUnit.monthly, label: Text('每月')),
                  ],
                  selected: {_unit},
                  showSelectedIcon: false,
                  onSelectionChanged: _saving
                      ? null
                      : (value) => setState(() => _unit = value.single),
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('首次记账日期'),
                subtitle: Text(shortDate(_start)),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: _saving ? null : () => _chooseDate(end: false),
              ),
              Text(
                switch (_unit) {
                  RepeatUnit.daily => '从首次记账日期开始，每天一笔。',
                  RepeatUnit.weekly => '每周${[
                      '一',
                      '二',
                      '三',
                      '四',
                      '五',
                      '六',
                      '日'
                    ][_start.weekday - 1]}记账。',
                  RepeatUnit.monthly =>
                    '每月 ${_start.day} 日记账；当月没有这一天时，使用该月最后一天。',
                },
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('结束日期'),
                subtitle: Text(
                  _end == null ? '不设结束日期' : '${shortDate(_end!)}（含当天）',
                ),
                trailing: _end == null
                    ? const Icon(Icons.calendar_today_outlined)
                    : IconButton(
                        tooltip: '清除结束日期',
                        onPressed:
                            _saving ? null : () => setState(() => _end = null),
                        icon: const Icon(Icons.close),
                      ),
                onTap: _saving ? null : () => _chooseDate(end: true),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用规则'),
                subtitle: const Text('暂停期间不补记'),
                value: _enabled,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _enabled = value),
              ),
              const SizedBox(height: 20),
              if (_error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(_saving ? '保存中…' : '保存规则'),
              ),
              const SizedBox(height: 12),
              Text(
                '只在本机记账，不连接银行，不会真实扣款。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
