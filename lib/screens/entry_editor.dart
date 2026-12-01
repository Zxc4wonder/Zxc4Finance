import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller.dart';
import '../domain.dart';
import '../finance_widgets.dart' show financeKindColor, RecorderLayout;
import '../ui.dart';
import 'finance_tools.dart';

class EntryEditor extends StatefulWidget {
  final LedgerController controller;
  final LedgerEntry? entry;
  const EntryEditor({super.key, required this.controller, this.entry});
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor> {
  final form = GlobalKey<FormState>();
  late final TextEditingController amount, note;
  late EntryKind kind;
  late String accountId, category;
  String? toAccountId;
  late DateTime date;
  bool busy = false, deciding = false, leaving = false;
  late final List<Object?> originalForm;
  List<Object?> get formValues => [
        amount.text,
        note.text,
        kind,
        accountId,
        toAccountId,
        category,
        dateKey(date)
      ];
  bool get dirty => !listEquals(originalForm, formValues);
  void changed() => setState(() {});
  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    final accounts = widget.controller.data.accounts;
    kind = e?.kind ?? EntryKind.expense;
    accountId = e?.accountId ?? accounts.first.id;
    toAccountId = e?.toAccountId ??
        (accounts.length > 1
            ? accounts.firstWhere((a) => a.id != accountId).id
            : null);
    category = e?.category ?? expenseCategories.first;
    date = e?.date ?? dateOnly(DateTime.now());
    amount = TextEditingController(
        text: e == null ? '' : (e.amountCents / 100).toStringAsFixed(2));
    note = TextEditingController(text: e?.note ?? '');
    originalForm = formValues;
    amount.addListener(changed);
    note.addListener(changed);
  }

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  void requireOriginal(LedgerData data) {
    if (widget.entry == null) return;
    final current =
        data.entries.where((e) => e.id == widget.entry!.id).firstOrNull;
    if (current == null ||
        jsonEncode(current.toJson()) != jsonEncode(widget.entry!.toJson())) {
      throw StateError('这笔账单已在其他页面更新或删除，未覆盖最新内容。当前输入仍保留，请复制需保留的内容后返回并重新打开。');
    }
  }

  Future<void> back() async {
    if (busy || deciding) return;
    if (!dirty) {
      setState(() => leaving = true);
      Navigator.pop(context);
      return;
    }
    setState(() => deciding = true);
    final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
                scrollable: true,
                title: const Text('保存这次修改？'),
                content: const Text('账单修改尚未保存。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('继续编辑')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, 'discard'),
                      child: const Text('放弃修改')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, 'save'),
                      child: const Text('保存并返回'))
                ]));
    if (!mounted) return;
    setState(() => deciding = false);
    if (action == 'save') await save();
    if (action == 'discard') {
      setState(() => leaving = true);
      Navigator.pop(context);
    }
  }

  Future<void> save() async {
    if (busy || deciding || !form.currentState!.validate()) return;
    final cents = parseMoney(amount.text.trim());
    if (cents == null ||
        (kind == EntryKind.adjustment ? cents == 0 : cents <= 0)) {
      showError(context,
          kind == EntryKind.adjustment ? '校准金额不能为零。' : '金额必须大于零，最多两位小数。');
      return;
    }
    if (kind == EntryKind.transfer &&
        (toAccountId == null || toAccountId == accountId)) {
      showError(context, '请选择另一个转入账户。');
      return;
    }
    setState(() => busy = true);
    try {
      final entry = LedgerEntry(
          id: widget.entry?.id ?? newId(),
          kind: kind,
          amountCents: cents,
          accountId: accountId,
          toAccountId: kind == EntryKind.transfer ? toAccountId : null,
          category: kind == EntryKind.transfer
              ? '转账'
              : kind == EntryKind.adjustment
                  ? '余额校准'
                  : category,
          note: note.text.trim(),
          date: date,
          postValuationAdjustment:
              widget.entry?.postValuationAdjustment ?? false,
          recurringKey: widget.entry?.recurringKey);
      await widget.controller.update((data) {
        requireOriginal(data);
        return data.copyWith(
            entries: widget.entry == null
                ? [...data.entries, entry]
                : data.entries
                    .map((e) => e.id == entry.id ? entry : e)
                    .toList());
      });
      if (mounted) {
        setState(() => leaving = true);
        showMessage(context, '账单已保存');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> delete() async {
    if (busy || deciding) return;
    if (!await confirm(context,
        title: '删除这笔账单？',
        message:
            '相关账户余额会随之恢复。${widget.entry!.recurringKey != null ? '这笔固定收支不会再次自动补记。' : ''}',
        action: '删除')) return;
    if (!mounted) return;
    setState(() => busy = true);
    try {
      await widget.controller.update((data) {
        requireOriginal(data);
        return deleteLedgerEntry(data, widget.entry!.id);
      });
      if (mounted) {
        setState(() => leaving = true);
        showMessage(context, '账单已删除');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void changeKind(EntryKind value) {
    setState(() {
      kind = value;
      if (value == EntryKind.expense && !expenseCategories.contains(category))
        category = expenseCategories.first;
      if (value == EntryKind.income && !incomeCategories.contains(category))
        category = incomeCategories.first;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.controller.data;
    final categories = <String>{
      ...(kind == EntryKind.income ? incomeCategories : expenseCategories),
      if (category.isNotEmpty) category,
    }.toList();
    return PopScope<void>(
        canPop: leaving || (!busy && !deciding && !dirty),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) back();
        },
        child: Scaffold(
            appBar: AppBar(
                leading: IconButton(
                    tooltip: '返回',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: busy || deciding ? null : back),
                title: Text(widget.entry == null ? '记一笔' : '编辑账单'),
                actions: [
                  if (widget.entry != null)
                    IconButton(
                        tooltip: '删除账单',
                        onPressed: busy ? null : delete,
                        icon: const Icon(Icons.delete_outline))
                ]),
            body: Form(
                key: form,
                child: ListView(padding: RecorderLayout.formPage, children: [
                  if (widget.entry == null && !dirty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.swap_calls_outlined),
                      title: const Text('资产交易与预付分摊'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy
                          ? null
                          : () => Navigator.pushReplacement<void, void>(
                              context,
                              MaterialPageRoute<void>(
                                  builder: (_) => FinanceToolsScreen(
                                      controller: widget.controller))),
                    ),
                  if (kind == EntryKind.adjustment)
                    const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.tune),
                        title: Text('余额校准'),
                        subtitle: Text('正数增加余额，负数减少余额；不计入收支报表。'))
                  else
                    SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SegmentedButton<EntryKind>(
                            segments: const [
                              ButtonSegment(
                                  value: EntryKind.expense,
                                  label: Text('支出'),
                                  icon: Icon(Icons.remove)),
                              ButtonSegment(
                                  value: EntryKind.income,
                                  label: Text('收入'),
                                  icon: Icon(Icons.add)),
                              ButtonSegment(
                                  value: EntryKind.transfer,
                                  label: Text('转账'),
                                  icon: Icon(Icons.swap_horiz))
                            ],
                            selected: {
                              kind
                            },
                            showSelectedIcon: false,
                            onSelectionChanged:
                                busy ? null : (v) => changeKind(v.first))),
                  const SizedBox(height: 28),
                  TextFormField(
                      controller: amount,
                      autofocus: widget.entry == null,
                      enabled: !busy,
                      keyboardType: TextInputType.numberWithOptions(
                          decimal: true, signed: kind == EntryKind.adjustment),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]'))
                      ],
                      style:
                          Theme.of(context).textTheme.headlineMedium?.copyWith(
                        color: financeKindColor(context, kind),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: const InputDecoration(
                          labelText: '金额', prefixText: '¥ '),
                      textInputAction: TextInputAction.next,
                      validator: (v) {
                        final cents = parseMoney(v ?? '');
                        return cents == null
                            ? '请输入有效金额，最多两位小数'
                            : kind == EntryKind.adjustment
                                ? cents == 0
                                    ? '校准金额不能为零'
                                    : null
                                : cents <= 0
                                    ? '金额必须大于零'
                                    : null;
                      }),
                  const SizedBox(height: 24),
                  DropdownButtonFormField<String>(
                      initialValue: accountId,
                      isExpanded: true,
                      decoration: InputDecoration(
                          labelText: kind == EntryKind.income
                              ? '收款账户'
                              : kind == EntryKind.transfer
                                  ? '转出账户'
                                  : '账户'),
                      items: data.accounts
                          .map((a) => DropdownMenuItem(
                              value: a.id,
                              child: Text(a.name,
                                  overflow: TextOverflow.ellipsis)))
                          .toList(),
                      onChanged:
                          busy ? null : (v) => setState(() => accountId = v!)),
                  if (kind == EntryKind.transfer) ...[
                    const SizedBox(height: 20),
                    DropdownButtonFormField<String>(
                        initialValue: toAccountId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '转入账户'),
                        items: data.accounts
                            .map((a) => DropdownMenuItem(
                                value: a.id,
                                child: Text(a.name,
                                    overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: busy
                            ? null
                            : (v) => setState(() => toAccountId = v),
                        validator: (v) =>
                            v == null || v == accountId ? '请选择不同的转入账户' : null),
                    const SizedBox(height: 12),
                    const Text('基金定投可记为转账：从银行卡转入基金账户，不计入消费。')
                  ],
                  if (kind == EntryKind.expense ||
                      kind == EntryKind.income) ...[
                    const SizedBox(height: 20),
                    DropdownButtonFormField<String>(
                        key: ValueKey(kind),
                        initialValue: categories.contains(category)
                            ? category
                            : categories.first,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '分类'),
                        items: categories
                            .map((c) =>
                                DropdownMenuItem(value: c, child: Text(c)))
                            .toList(),
                        onChanged:
                            busy ? null : (v) => setState(() => category = v!))
                  ],
                  const SizedBox(height: 20),
                  ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: const Icon(Icons.calendar_today_outlined),
                      title: const Text('日期'),
                      subtitle: Text(shortDate(date)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy
                          ? null
                          : () async {
                              final today = dateOnly(DateTime.now());
                              final chosen = await showDatePicker(
                                  context: context,
                                  initialDate: date,
                                  firstDate: DateTime(1),
                                  lastDate: date.isAfter(today) ? date : today);
                              if (chosen != null && mounted)
                                setState(() => date = chosen);
                            }),
                  const SizedBox(height: 12),
                  TextFormField(
                      controller: note,
                      enabled: !busy,
                      maxLength: 200,
                      minLines: 1,
                      maxLines: 3,
                      decoration: const InputDecoration(
                          labelText: '备注（选填）', hintText: '这笔钱用在了哪里？')),
                  if (widget.entry?.recurringKey != null)
                    const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: Text('由固定收支生成。编辑这一笔不会改变后续规则。')),
                  const SizedBox(height: 16),
                  FilledButton(
                      onPressed: busy ? null : save,
                      child: Text(busy ? '正在保存…' : '保存账单')),
                  const SizedBox(height: 24),
                ]))));
  }
}
