import 'package:flutter/material.dart';
import '../domain.dart';
import '../finance_widgets.dart';
import '../inventory.dart';
import '../ui.dart';

/// Each explanation produces one draft entry. A transfer affects both accounts.
class InventoryExplanation extends StatefulWidget {
  const InventoryExplanation({
    super.key,
    required this.row,
    required this.accounts,
    required this.date,
    required this.firstDay,
    this.transferFirst = false,
  });
  final InventoryRow row;
  final List<InventoryRow> accounts;
  final DateTime date, firstDay;
  final bool transferFirst;

  @override
  State<InventoryExplanation> createState() => _ExplanationState();
}

class _ExplanationState extends State<InventoryExplanation> {
  late EntryKind kind;
  late bool outgoing;
  late DateTime date;
  late final TextEditingController amount;
  final memo = TextEditingController();
  final form = GlobalKey<FormState>();
  String? other;
  String category = '';
  @override
  void initState() {
    super.initState();
    date = widget.date;
    final gap = widget.row.gapCents ?? 0;
    kind = widget.transferFirst
        ? EntryKind.transfer
        : gap < 0
            ? EntryKind.expense
            : EntryKind.income;
    outgoing = gap < 0;
    amount = TextEditingController(
        text: gap == 0
            ? ''
            : money(gap.abs(), symbol: false).replaceAll(',', ''));
    category =
        (kind == EntryKind.expense ? expenseCategories : incomeCategories)
            .first;
  }

  @override
  void dispose() {
    amount.dispose();
    memo.dispose();
    super.dispose();
  }

  void select(EntryKind next) {
    setState(() {
      kind = next;
      final gap = widget.row.gapCents ?? 0;
      if (kind == EntryKind.expense || kind == EntryKind.income)
        category =
            (kind == EntryKind.expense ? expenseCategories : incomeCategories)
                .first;
      if (gap != 0)
        amount.text =
            money(kind == EntryKind.adjustment ? gap : gap.abs(), symbol: false)
                .replaceAll(',', '');
    });
  }

  void save() {
    if (!form.currentState!.validate()) return;
    final transfer = kind == EntryKind.transfer;
    final own = widget.row.accountId;
    Navigator.pop(
        context,
        LedgerEntry(
          id: newId(),
          date: date,
          kind: kind,
          accountId: transfer && !outgoing ? other! : own,
          toAccountId: transfer ? (outgoing ? other : own) : null,
          amountCents: parseMoney(amount.text)!,
          category: kind == EntryKind.adjustment
              ? '余额校准'
              : transfer
                  ? '转账'
                  : category,
          note: memo.text.trim(),
        ));
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row,
        others = widget.accounts.where((a) => a.accountId != row.accountId);
    return Scaffold(
        appBar: AppBar(title: const Text('解释差额')),
        body: SafeArea(
            child: FinancePanel(
                child: Form(
                    key: form,
                    child: ListView(
                      padding: RecorderLayout.page,
                      children: [
                        Text(row.name,
                            style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 4),
                        Text(
                            '待解释 ${signedAmount(row.gapCents ?? 0, symbol: true)}'),
                        const SizedBox(height: RecorderLayout.headingGap),
                        Wrap(
                            spacing: RecorderLayout.gap,
                            runSpacing: RecorderLayout.gap,
                            children: [
                              for (final k in [
                                EntryKind.expense,
                                EntryKind.income,
                                EntryKind.transfer,
                                EntryKind.adjustment
                              ])
                                ChoiceChip(
                                    label: Text(kindLabel(k)),
                                    selected: kind == k,
                                    onSelected: (_) => select(k)),
                            ]),
                        const SizedBox(height: RecorderLayout.headingGap),
                        if (kind == EntryKind.transfer) ...[
                          SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment(
                                    value: true, label: Text('从本账户转出')),
                                ButtonSegment(
                                    value: false, label: Text('转入本账户'))
                              ],
                              selected: {
                                outgoing
                              },
                              onSelectionChanged: (s) =>
                                  setState(() => outgoing = s.first)),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                              key: const ValueKey('inventory-transfer-account'),
                              initialValue: other,
                              isExpanded: true,
                              decoration: InputDecoration(
                                  labelText: outgoing ? '转入账户' : '转出账户'),
                              items: [
                                for (final a in others)
                                  DropdownMenuItem(
                                      value: a.accountId,
                                      child: Text(a.name,
                                          overflow: TextOverflow.ellipsis))
                              ],
                              onChanged: (v) => setState(() => other = v),
                              validator: (v) =>
                                  v == null ? '请选择另一个参与转账的账户。' : null),
                          const SizedBox(height: 8),
                          const Text('这笔转账会同时更新两个账户的待解释差额。'),
                        ] else if (kind == EntryKind.adjustment)
                          const Text('正值调增，负值调减。校准单独列示，不计入收入、消费或投资收益。')
                        else
                          DropdownButtonFormField<String>(
                              key: ValueKey(kind),
                              initialValue: category,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: '分类'),
                              items: [
                                for (final c in kind == EntryKind.expense
                                    ? expenseCategories
                                    : incomeCategories)
                                  DropdownMenuItem(value: c, child: Text(c))
                              ],
                              onChanged: (v) => setState(() => category = v!)),
                        const SizedBox(height: RecorderLayout.headingGap),
                        TextFormField(
                            controller: amount,
                            decoration:
                                const InputDecoration(labelText: '解释金额（元）'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true, signed: true),
                            validator: (v) {
                              final n = parseMoney(v ?? '');
                              return n == null ||
                                      n == 0 ||
                                      (kind != EntryKind.adjustment && n < 0)
                                  ? '请输入有效的非零金额，最多两位小数。'
                                  : null;
                            }),
                        const SizedBox(height: 12),
                        ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('发生日'),
                            subtitle: Text(dateKey(date)),
                            trailing: const Icon(Icons.calendar_month_outlined),
                            onTap: () async {
                              final picked = await showDatePicker(
                                  context: context,
                                  initialDate: date,
                                  firstDate: widget.firstDay,
                                  lastDate: widget.date);
                              if (picked != null && mounted)
                                setState(() => date = picked);
                            }),
                        TextFormField(
                            controller: memo,
                            decoration:
                                const InputDecoration(labelText: '备注（选填）'),
                            maxLength: 200),
                        const SizedBox(height: RecorderLayout.sectionGap),
                        FilledButton(
                            onPressed: save, child: const Text('添加到盘点草稿')),
                      ],
                    )))));
  }
}
