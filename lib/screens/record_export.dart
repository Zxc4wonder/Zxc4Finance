import 'package:flutter/material.dart';

import '../appearance.dart' show RecorderLayout;
import '../controller.dart';
import '../finance.dart';
import '../finance_codec.dart';
import '../finance_export.dart';
import '../record_export.dart';
import '../record_export_files.dart';
import '../ui.dart';

/// Output actions are injected in widget tests; production always uses the
/// same document and native save/share implementations.
class RecordExportActions {
  const RecordExportActions();
  Future<RecordExportFile> generate(
          RecordExportDocument document, RecordExportFormat format) =>
      generateRecordExportFile(document, format);
  Future<bool> save(RecordExportFile file) => saveRecordExportFile(file);
  Future<void> share(RecordExportFile file) => shareRecordExportFile(file);
}

class RecordExportScreen extends StatefulWidget {
  const RecordExportScreen({
    super.key,
    required this.controller,
    this.initialStart,
    this.initialEnd,
    this.actions = const RecordExportActions(),
  });
  final LedgerController controller;
  final DateTime? initialStart, initialEnd;
  final RecordExportActions actions;

  @override
  State<RecordExportScreen> createState() => _RecordExportScreenState();
}

class _RecordExportScreenState extends State<RecordExportScreen> {
  late final LedgerData data;
  late RecordExportOptions options;
  final question = TextEditingController();
  final generatedAt = DateTime.now();
  RecordExportFormat format = RecordExportFormat.markdown;
  RecordExportDocument? document;
  RecordExportFile? file;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    // Freeze the source once. Later saves or recurrence catch-up cannot mix
    // revisions between preview, PDF and Markdown.
    data = readFinanceFields(financeFields(widget.controller.data));
    final today = dateOnly(DateTime.now());
    options = RecordExportOptions(
      scope: RecordExportScope.ledger,
      start: widget.initialStart ?? DateTime(today.year, today.month),
      end: widget.initialEnd ?? today,
    );
  }

  @override
  void dispose() {
    question.dispose();
    super.dispose();
  }

  Future<void> chooseDates() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      initialDateRange: DateTimeRange(start: options.start, end: options.end),
      helpText: '选择导出日期（包含首尾日期）',
    );
    if (range != null && mounted) {
      setState(
          () => options = options.copyWith(start: range.start, end: range.end));
    }
  }

  Future<void> chooseRecords() async {
    final selected = await Navigator.push<RecordExportOptions>(
      context,
      MaterialPageRoute(
        builder: (_) => _RecordSelectionScreen(data: data, options: options),
      ),
    );
    if (selected != null && mounted) setState(() => options = selected);
  }

  void preview() {
    try {
      FocusScope.of(context).unfocus();
      final next = buildFinanceDocument(
        data,
        options.copyWith(question: question.text.trim()),
        generatedAt: generatedAt,
      );
      setState(() {
        document = next;
        file = null;
      });
    } catch (error) {
      showError(context, error);
    }
  }

  Future<void> output({required bool share}) async {
    final current = document;
    if (busy || current == null) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    setState(() => busy = true);
    try {
      file ??= await widget.actions.generate(current, format);
      if (!mounted) return;
      if (share) {
        await widget.actions.share(file!);
        if (mounted) showMessage(context, '系统分享面板已打开，请自行选择接收方。');
      } else {
        final saved = await widget.actions.save(file!);
        if (mounted) {
          showMessage(
              context, saved ? '资料已保存。完整恢复仍请使用完整备份。' : '已取消保存，导出选择仍保留。');
        }
      }
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String get formatLabel => switch (format) {
        RecordExportFormat.pdf => 'PDF',
        RecordExportFormat.markdown => 'Markdown',
        RecordExportFormat.both => 'PDF + Markdown',
      };

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !busy && document == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !busy && document != null) {
            setState(() => document = null);
          }
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(document == null ? '导出财务账本' : '检查导出内容'),
            leading: BackButton(
              onPressed: busy
                  ? null
                  : () {
                      if (document != null) {
                        setState(() => document = null);
                      } else {
                        Navigator.maybePop(context);
                      }
                    },
            ),
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (busy) const LinearProgressIndicator(),
                Expanded(
                    child: document == null ? configuration() : previewBody()),
              ],
            ),
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  20, 8, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
              child: document == null
                  ? SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: preview,
                        child: const Text('预览完整内容'),
                      ),
                    )
                  : Row(children: [
                      Expanded(
                          child: OutlinedButton.icon(
                        onPressed: busy ? null : () => output(share: true),
                        icon: const Icon(Icons.share_outlined),
                        label: const Text('分享'),
                      )),
                      const SizedBox(width: 12),
                      Expanded(
                          child: FilledButton.icon(
                        onPressed: busy ? null : () => output(share: false),
                        icon: const Icon(Icons.save_alt),
                        label: Text(busy ? '正在生成…' : '保存文件'),
                      )),
                    ]),
            ),
          ),
        ),
      );

  Widget configuration() {
    return ListView(
      padding: RecorderLayout.formPage,
      children: [
        OutlinedButton.icon(
          onPressed: chooseDates,
          icon: const Icon(Icons.date_range_outlined),
          label: Text('${dateKey(options.start)} 至 ${dateKey(options.end)}'),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<RecordExportFormat>(
          initialValue: format,
          decoration: const InputDecoration(labelText: '文件格式'),
          items: const [
            DropdownMenuItem(
                value: RecordExportFormat.markdown,
                child: Text('Markdown · 纯文本')),
            DropdownMenuItem(
                value: RecordExportFormat.pdf, child: Text('PDF · 阅读和打印')),
            DropdownMenuItem(
                value: RecordExportFormat.both,
                child: Text('PDF + Markdown · ZIP 文件包')),
          ],
          isExpanded: true,
          onChanged: (value) {
            if (value != null) setState(() => format = value);
          },
        ),
        const SizedBox(height: 20),
        TextField(
          controller: question,
          minLines: 1,
          maxLines: 4,
          maxLength: 2000,
          decoration:
              const InputDecoration(labelText: '附注（选填）', hintText: '随本次导出保存'),
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('导出字段'),
          children: [
            SwitchListTile.adaptive(
                title: const Text('账户名称'),
                value: options.accountNames,
                onChanged: (v) => setState(
                    () => options = options.copyWith(accountNames: v))),
            SwitchListTile.adaptive(
                title: const Text('账单备注'),
                value: options.entryNotes,
                onChanged: (v) =>
                    setState(() => options = options.copyWith(entryNotes: v))),
          ],
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('逐条选择记录'),
          subtitle: const Text('选择本次导出的原始交易与关联分摊'),
          trailing: const Icon(Icons.chevron_right),
          onTap: chooseRecords,
        ),
        const SizedBox(height: 16),
        Text('金额按打开本页时的账本计算。恢复账本请使用完整财务备份。',
            style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }

  Widget previewBody() {
    final current = document!;
    return ListView.builder(
      key: const ValueKey('record-export-preview'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      itemCount: current.blocks.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Text(
                '$formatLabel · 按日期升序排列\n此处检查完整内容，PDF 会自动分页。${format != RecordExportFormat.markdown ? '缺少字形的字符会以 Unicode 编号标示，Markdown 保留原文。' : ''}',
                style: Theme.of(context).textTheme.bodySmall),
          );
        }
        final block = current.blocks[index - 1];
        final textTheme = Theme.of(context).textTheme;
        return Padding(
          padding: EdgeInsets.only(top: block.level > 0 ? 20 : 6, bottom: 4),
          child: Text(block.text,
              style: switch (block.level) {
                1 => textTheme.headlineSmall,
                2 => textTheme.titleLarge,
                3 => textTheme.titleMedium,
                4 => textTheme.titleSmall,
                _ => textTheme.bodyMedium,
              }),
        );
      },
    );
  }
}

class _RecordSelectionScreen extends StatefulWidget {
  const _RecordSelectionScreen({required this.data, required this.options});
  final LedgerData data;
  final RecordExportOptions options;

  @override
  State<_RecordSelectionScreen> createState() => _RecordSelectionState();
}

class _RecordSelectionState extends State<_RecordSelectionScreen> {
  late final excluded = {...widget.options.excludedEntries};
  late final entries = financeExportEntries(widget.data, widget.options);

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('选择财务记录'), actions: [
        TextButton(
            onPressed: () => Navigator.pop(
                context, widget.options.copyWith(excludedEntries: excluded)),
            child: const Text('完成')),
      ]),
      body: SafeArea(
          child: Column(children: [
        Row(children: [
          TextButton(
              onPressed: () =>
                  setState(() => excluded.removeAll(entries.map((e) => e.id))),
              child: const Text('全选')),
          TextButton(
              onPressed: () =>
                  setState(() => excluded.addAll(entries.map((e) => e.id))),
              child: const Text('全不选')),
        ]),
        Expanded(
            child: entries.isEmpty
                ? const Center(child: Text('所选范围内暂无账目。'))
                : ListView.builder(
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return CheckboxListTile(
                          key: ValueKey('entry:${entry.id}'),
                          value: !excluded.contains(entry.id),
                          title: Text(
                              '${entry.refundOf != null ? '退款' : entry.category} · ${money(entry.valuationCents ?? entry.amountCents)}'),
                          subtitle:
                              Text('${dateKey(entry.date)}  ${entry.note}'),
                          onChanged: (selected) => setState(() {
                                if (selected == true) {
                                  excluded.remove(entry.id);
                                } else {
                                  excluded.add(entry.id);
                                }
                              }));
                    })),
      ])));
}
