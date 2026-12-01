import 'package:flutter/material.dart';
import '../controller.dart';
import '../finance.dart';
import '../finance_widgets.dart';
import '../inventory.dart';
import '../ui.dart';
import 'inventory_explanation.dart';
import 'inventory_report.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen(
      {super.key, required this.controller, required this.draft});
  final LedgerController controller;
  final InventorySession draft;
  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  late InventorySession session;
  InventoryReport? previous;
  List<SavingsGoal>? historicalGoals;
  bool busy = false,
      loadingPrevious = true,
      previousFailed = false,
      leaving = false;
  (
    LedgerData,
    InventoryDraft,
    InventoryReport?,
    List<SavingsGoal>?
  )? projectionKey;
  InventoryPreview? projection;
  void ledgerChanged() {
    if (mounted) setState(() {});
  }

  Object? error;
  InventoryDraft? pending;
  final scroller = ScrollController();
  InventoryDraft get draft => session.draft;
  static const steps = ['核对余额', '解释差额', '确认报告'];
  @override
  void initState() {
    super.initState();
    session = widget.draft;
    widget.controller.addListener(ledgerChanged);
    loadPrevious();
  }

  @override
  void dispose() {
    widget.controller.removeListener(ledgerChanged);
    scroller.dispose();
    super.dispose();
  }

  Future<void> loadPrevious() async {
    final date = draft.date;
    setState(() {
      loadingPrevious = true;
      previousFailed = false;
      error = null;
    });
    try {
      InventoryReport? latest;
      List<SavingsGoal>? observedGoals;
      await Future.wait<void>([
        widget.controller.previousInventory(date).then((value) {
          latest = value;
        }),
        if (!DateUtils.isSameDay(date, DateTime.now()))
          widget.controller.inventoryGoalsAt(date).then((value) {
            observedGoals = value;
          }),
      ]);
      if (mounted && draft.date == date) {
        setState(() {
          previous = latest;
          historicalGoals = observedGoals;
        });
      }
    } catch (e) {
      if (mounted && draft.date == date)
        setState(() {
          previousFailed = true;
          error = e;
        });
    } finally {
      if (mounted && draft.date == date)
        setState(() => loadingPrevious = false);
    }
  }

  void top() {
    if (scroller.hasClients) scroller.jumpTo(0);
  }

  Future<bool> persist(InventoryDraft next) async {
    if (busy) return false;
    setState(() {
      busy = true;
      error = null;
      pending = next;
    });
    try {
      final saved = await widget.controller.saveInventoryDraft(session, next);
      if (!mounted) return false;
      setState(() {
        session = saved;
        pending = null;
      });
      return true;
    } catch (e) {
      if (mounted) setState(() => error = e);
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> step(int value) async {
    if (value != draft.stage &&
        await persist(draft.copyWith(stage: value)) &&
        mounted) top();
  }

  Future<void> quit() async {
    if (busy) return;
    if (pending != null && !await persist(pending!)) return;
    if (mounted) Navigator.pop(context);
  }

  Future<void> discard() async {
    if (busy) return;
    final accept = await confirm(context,
        title: '放弃本次盘点草稿？',
        message: '将清除本草稿内核对的余额和待入账凭证。正式账本和历次盘点报告会保留。',
        action: '放弃草稿');
    if (!accept || !mounted) return;
    setState(() => busy = true);
    try {
      await widget.controller.discardInventoryDraft(session);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reload() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final now = await widget.controller.loadInventoryDraft();
      if (!mounted) return;
      if (now == null) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        session = now;
        error = null;
        pending = null;
      });
      await loadPrevious();
      top();
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> rebase({DateTime? date}) async {
    if (busy) return;
    final hasWork = draft.actualCents.isNotEmpty || draft.entries.isNotEmpty;
    if (hasWork &&
        !await confirm(context,
            title: date == null ? '按最新账本重新核对？' : '更换盘点日？',
            message:
                '将按${date == null ? '最新账本' : '新日期'}重算账面余额。本草稿内已核对的余额和差额解释会清除。',
            action: date == null ? '重新核对' : '更换日期')) return;
    if (!mounted) return;
    setState(() => busy = true);
    try {
      final result = date == null
          ? await widget.controller.rebaseInventoryDraft(session)
          : await widget.controller.changeInventoryDate(session, date);
      if (!mounted) return;
      setState(() {
        session = result;
        error = null;
        pending = null;
      });
      await loadPrevious();
      top();
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> selectDate() async {
    final day = await showDatePicker(
        context: context,
        initialDate: draft.date,
        firstDate: DateTime(1),
        lastDate: dateOnly(DateTime.now()),
        helpText: '选择资产盘点日');
    if (day != null && mounted && dateKey(day) != dateKey(draft.date))
      await rebase(date: day);
  }

  Future<void> observe(InventoryRow row) async {
    final result = await showDialog<({int? cents})>(
        context: context, builder: (_) => _ObservationDialog(row: row));
    if (result == null || !mounted) return;
    final actual = {...draft.actualCents};
    if (result.cents == null) {
      actual.remove(row.accountId);
    } else {
      actual[row.accountId] = result.cents!;
    }
    await persist(draft.copyWith(actualCents: actual));
  }

  Future<void> bulk(List<InventoryRow> remaining) async {
    if (remaining.isEmpty) return;
    final accept = await confirm(context,
        title: '确认这 ${remaining.length} 个账户与账面一致？',
        message:
            '请先与银行、钱包或投资账户的实际余额逐项核对。确认后，将下面显示的金额记作本次实盘余额。\n\n${remaining.map((r) => '${r.name}　${money(r.bookCents)}').join('\n')}',
        action: '已核对，使用账面余额');
    if (!accept || !mounted) return;
    await persist(draft.copyWith(actualCents: {
      ...draft.actualCents,
      for (final r in remaining) r.accountId: r.bookCents
    }));
  }

  Future<void> explain(InventoryRow row, List<InventoryRow> rows) async {
    if (row.assetClass == AssetClass.investment) {
      try {
        final entry = inventoryValuation(
            widget.controller.data, draft, row.accountId, row.actualCents!);
        final changed = withInventoryEntry(draft, entry);
        final ledger = previewInventory(widget.controller.data, changed,
                previous: previous, historicalGoals: historicalGoals)
            .ledger;
        final effect =
            financeRows(ledger, draft.date, draft.date, entryIds: {entry.id})
                .fold<int>(0, (sum, e) => sum + e.investmentCents);
        final choice = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                    scrollable: true,
                    title: const Text('核对投资市值'),
                    content: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${row.name} · ${dateKey(draft.date)}'),
                          const SizedBox(height: 12),
                          Text('实盘市值　${money(row.actualCents!)}'),
                          Text('预计估值损益　${signedAmount(effect, symbol: true)}',
                              style: TextStyle(
                                  color: financePerformance(c, effect))),
                          const SizedBox(height: 12),
                          const Text('请先补齐申购、赎回等转账。系统按当日全部收付计算估值损益。')
                        ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('取消')),
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('先补记转账')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('记录期末市值'))
                    ]));
        if (choice == null || !mounted) return;
        if (choice) {
          await persist(changed);
          return;
        }
      } catch (e) {
        if (mounted) setState(() => error = e);
        return;
      }
    }
    final previousDate = previous?.date;
    final start = previousDate == null
        ? DateTime(1)
        : DateTime(previousDate.year, previousDate.month, previousDate.day + 1);
    final entry = await Navigator.push<LedgerEntry>(
        context,
        MaterialPageRoute(
            builder: (_) => InventoryExplanation(
                row: row,
                accounts: rows,
                date: draft.date,
                firstDay: start,
                transferFirst: row.assetClass == AssetClass.investment)));
    if (entry != null && mounted)
      await persist(withInventoryEntry(draft, entry));
  }

  Future<void> finish(InventoryPreview view) async {
    if (busy || !view.canCommit) return;
    final skipped = view.rows.where((r) => !r.reviewed).toList();
    final ok = await confirm(context,
        title: skipped.isEmpty ? '完成本次资产盘点？' : '保存为部分盘点？',
        action: skipped.isEmpty ? '完成盘点' : '确认保存部分盘点',
        message: skipped.isEmpty
            ? '将保存 ${dateKey(draft.date)} 的盘点报告，同时入账 ${draft.entries.length} 条草稿凭证。'
            : '以下 ${skipped.length} 个账户尚未核对：\n${skipped.map((r) => r.name).join('、')}\n\n本报告会标记为部分盘点。同一天只能保存一份正式报告，保存后无法为该日追加核对。选择取消可留在草稿继续核对。');
    if (!ok || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final report = await widget.controller
          .submitInventory(session, confirmPartial: skipped.isNotEmpty);
      if (!mounted) return;
      setState(() => leaving = true);
      Navigator.pop<InventoryReport>(context, report);
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget issue(Object fault) {
    final isLedger = fault is InventoryLedgerConflict,
        isDraft = fault is InventoryDraftConflict;
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              fault.toString().replaceFirst(
                  RegExp(r'^(FormatException|Bad state):\s*'), ''),
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (isLedger || isDraft || pending != null || previousFailed)
            TextButton(
                onPressed: busy
                    ? null
                    : () {
                        if (isLedger) {
                          rebase();
                        } else if (isDraft) {
                          reload();
                        } else if (pending != null) {
                          persist(pending!);
                        } else {
                          loadPrevious();
                        }
                      },
                child: Text(isLedger
                    ? '按最新账本重新核对'
                    : isDraft
                        ? '重新读取草稿'
                        : '重试')),
          if (pending != null && !isLedger && !isDraft)
            TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                          pending = null;
                          error = null;
                        }),
                child: const Text('返回已保存的草稿')),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final key = (widget.controller.data, draft, previous, historicalGoals);
    if (key != projectionKey) {
      projection = previewInventory(key.$1, draft,
          previous: previous, historicalGoals: historicalGoals);
      projectionKey = key;
    }
    final view = projection!;
    final baselineChanged = !loadingPrevious &&
        !previousFailed &&
        (draft.baseRevision != inventoryRevision(key.$1) ||
            draft.comparisonBound && draft.previousId != previous?.id);
    final fault =
        error ?? (baselineChanged ? const InventoryLedgerConflict() : null);
    final rows = view.rows,
        outstanding = rows.where((r) => (r.gapCents ?? 0) != 0).toList();
    final unreviewed = rows.where((r) => !r.reviewed).toList();
    final lastReview = {
      for (final r in previous?.rows ?? const <InventoryRow>[])
        r.accountId: r.reviewed
    };
    final checked = rows.length - unreviewed.length;
    final stage = draft.stage.clamp(0, 2);
    final stale = rows.where((r) => r.staleValuation).toList();
    final blocked = busy ||
        loadingPrevious ||
        previousFailed ||
        fault is InventoryDraftConflict ||
        fault is InventoryLedgerConflict ||
        pending != null;
    final advance = stage == 0 ? checked > 0 : view.canCommit;
    final action = stage == 0
        ? '下一步 · 解释差额'
        : stage == 1
            ? '预览盘点报告'
            : unreviewed.isEmpty
                ? '完成盘点'
                : '保存部分盘点';
    final ink = Theme.of(context).colorScheme.onSurfaceVariant;
    return PopScope<InventoryReport>(
      canPop: leaving || (!busy && pending == null),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !busy && pending != null)
          showMessage(context, '上次草稿保存失败，请重试或读取已保存草稿。');
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('资产盘点'), actions: [
          TextButton(onPressed: busy ? null : quit, child: const Text('保存退出')),
          PopupMenuButton<String>(
              tooltip: '盘点选项',
              enabled: !busy,
              onSelected: (_) => discard(),
              itemBuilder: (_) =>
                  const [PopupMenuItem(value: 'discard', child: Text('放弃草稿'))]),
        ]),
        body: SafeArea(
            bottom: false,
            child: FinancePanel(
                child: ListView(
                    controller: scroller,
                    padding: RecorderLayout.page,
                    children: [
                  _StageHeading(
                    step: stage,
                    label: steps[stage],
                    title: ['核对账户余额', '解释账户差额', '盘点报告预览'][stage],
                  ),
                  if (fault != null) issue(fault),
                  if (stage == 0) ...[
                    Wrap(
                      spacing: RecorderLayout.gap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: blocked ? null : selectDate,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.calendar_today_outlined,
                                size: RecorderLayout.icon),
                            const SizedBox(width: RecorderLayout.gap),
                            const Text('盘点日'),
                            const SizedBox(width: RecorderLayout.gap),
                            Text(dateKey(draft.date)),
                          ]),
                        ),
                        if (!loadingPrevious && !previousFailed)
                          Text(
                              previous == null
                                  ? '首次盘点'
                                  : '上次盘点 ${dateKey(previous!.date)}${previous!.complete ? '' : ' · 部分'}',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: ink)),
                      ],
                    ),
                    const SizedBox(height: RecorderLayout.headingGap),
                    OverflowBar(
                      alignment: MainAxisAlignment.spaceBetween,
                      spacing: RecorderLayout.gap,
                      children: [
                        Text('已核对 $checked / ${rows.length}',
                            style: TextStyle(color: ink)),
                        if (unreviewed.isNotEmpty)
                          TextButton.icon(
                            onPressed: blocked ? null : () => bulk(unreviewed),
                            icon: const Icon(Icons.done_all,
                                size: RecorderLayout.icon),
                            label: Text('核对其余 ${unreviewed.length} 户与账面一致'),
                          ),
                      ],
                    ),
                    const SizedBox(height: RecorderLayout.gap),
                    if (rows.isEmpty)
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('这一天没有可盘点的账户。可更换日期或先添加账户。')),
                    for (final row in rows)
                      _ObservedRow(
                          row: row,
                          previouslySkipped: lastReview[row.accountId] == false,
                          disabled: blocked,
                          onTap: () => observe(row)),
                  ] else if (stage == 1) ...[
                    Text('${outstanding.length} 项待处理',
                        style: TextStyle(color: ink)),
                    const SizedBox(height: RecorderLayout.headingGap),
                    if (unreviewed.isNotEmpty)
                      Text('尚有 ${unreviewed.length} 个账户未盘点。',
                          style:
                              TextStyle(color: financeTokens(context).warning)),
                    if (outstanding.isEmpty)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                              checked == 0 ? '请先核对至少一个账户。' : '已核对账户的差额均已解释。')),
                    for (final row in rows.where((r) =>
                        r.reviewed &&
                        ((r.gapCents ?? 0) != 0 ||
                            r.staleValuation &&
                                r.assetClass == AssetClass.investment))) ...[
                      FinanceAmountTile(
                          leading: Icon(
                              row.staleValuation
                                  ? Icons.update
                                  : Icons.compare_arrows_outlined,
                              color: row.staleValuation
                                  ? financeTokens(context).warning
                                  : ink,
                              size: RecorderLayout.icon),
                          title: Text(row.name),
                          subtitle: Text(
                              [
                                if (row.gapCents != 0)
                                  '账面 ${money(row.bookCents)} → 实盘 ${money(row.actualCents!)}',
                                if (row.staleValuation) '估值待更新',
                              ].join(' · '),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: ink)),
                          amount: Text(
                              row.gapCents == 0
                                  ? money(row.actualCents!)
                                  : signedAmount(row.gapCents!, symbol: true),
                              semanticsLabel: row.gapCents == 0
                                  ? '实际市值 ${money(row.actualCents!)}'
                                  : '待解释 ${signedAmount(row.gapCents!, symbol: true)}',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyLarge
                                  ?.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              )),
                          onTap: blocked ? null : () => explain(row, rows)),
                    ],
                    if (draft.entries.isNotEmpty) ...[
                      const FinanceSection('待入账凭证'),
                      for (final e in draft.entries)
                        ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: InventoryEntryTitle(
                                entry: e,
                                label: e.valuationCents != null
                                    ? '期末市值'
                                    : kindLabel(e.kind)),
                            subtitle: Text(
                                '${dateKey(e.date)} · ${rows.where((r) => r.accountId == e.accountId).firstOrNull?.name ?? e.accountId}${e.toAccountId == null ? '' : ' → ${rows.where((r) => r.accountId == e.toAccountId).firstOrNull?.name ?? e.toAccountId}'}'),
                            trailing: IconButton(
                                tooltip: '移除这条草稿凭证',
                                icon: const Icon(Icons.remove_circle_outline),
                                onPressed: blocked
                                    ? null
                                    : () => persist(draft.copyWith(
                                        entries: draft.entries
                                            .where((item) => item.id != e.id)
                                            .toList())))),
                    ],
                    for (final problem in view.errors)
                      if (problem ==
                          InventoryPreview.unresolvedDifferenceMessage)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text('点选账户可补录流水、确认估值或校准余额。',
                                style: TextStyle(color: ink)))
                      else
                        Text(problem,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                  ] else ...[
                    Text('草稿 · 未入账',
                        style:
                            TextStyle(color: financeTokens(context).warning)),
                    const SizedBox(height: RecorderLayout.gap),
                    Text(
                        '已核对 $checked / ${rows.length} 个账户 · ${draft.entries.length} 条凭证待入账',
                        style: TextStyle(color: ink)),
                    if (unreviewed.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                              '未盘点：${unreviewed.map((r) => r.name).join('、')}',
                              style: TextStyle(
                                  color: financeTokens(context).warning))),
                    if (stale.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                              '估值待更新：${stale.map((r) => r.name).join('、')}',
                              style: TextStyle(
                                  color: financeTokens(context).warning))),
                    const SizedBox(height: RecorderLayout.sectionGap),
                    InventorySummary(
                        metrics: view.metrics,
                        goals: view.goals,
                        date: draft.date,
                        previousDate: previous?.date,
                        partial: unreviewed.isNotEmpty,
                        hasUnclassified: rows.any(
                            (r) => r.assetClass == AssetClass.unclassified)),
                    for (final problem in view.errors)
                      Text(problem,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                  ],
                ]))),
        bottomNavigationBar: SafeArea(
            top: false,
            child: Align(
                heightFactor: 1,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(
                        maxWidth: RecorderLayout.pageWidth),
                    child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                            RecorderLayout.edge,
                            RecorderLayout.gap,
                            RecorderLayout.edge,
                            RecorderLayout.headingGap),
                        child: Row(children: [
                          if (stage > 0) ...[
                            TextButton(
                                onPressed:
                                    blocked ? null : () => step(stage - 1),
                                child: const Text('上一步')),
                            const SizedBox(width: RecorderLayout.gap)
                          ],
                          Expanded(
                              child: FilledButton(
                                  onPressed: blocked || !advance
                                      ? null
                                      : () => stage == 2
                                          ? finish(view)
                                          : step(stage + 1),
                                  child: Text(busy ? '正在保存…' : action))),
                        ]))))),
      ),
    );
  }
}

class _StageHeading extends StatelessWidget {
  const _StageHeading(
      {required this.step, required this.label, required this.title});
  final int step;
  final String label, title;

  @override
  Widget build(BuildContext context) => Padding(
        padding:
            const EdgeInsets.symmetric(vertical: RecorderLayout.headingGap),
        child: Row(children: [
          Expanded(
              child: Semantics(
                  header: true,
                  child: Text(title,
                      style: Theme.of(context).textTheme.titleMedium))),
          const SizedBox(width: RecorderLayout.gap),
          Text('${step + 1} / 3',
              semanticsLabel: '第 ${step + 1} 步，共 3 步，$label',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: financeTokens(context).muted,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}

class _ObservedRow extends StatelessWidget {
  const _ObservedRow(
      {required this.row,
      required this.disabled,
      required this.onTap,
      required this.previouslySkipped});
  final InventoryRow row;
  final bool disabled, previouslySkipped;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final delta = row.differenceCents ?? 0;
    final actual = row.actualCents;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final detail = [
      if (delta != 0)
        '账面 ${money(row.bookCents)} · 差额 ${signedAmount(delta, symbol: true)}',
      if (previouslySkipped) '上次未核对',
      if (row.staleValuation)
        '估值待更新${row.valuationDate == null ? '' : ' · ${dateKey(row.valuationDate!)}'}',
    ].join(' · ');
    return FinanceAmountTile(
        leading: Icon(
          row.reviewed
              ? Icons.check_circle_outline
              : Icons.radio_button_unchecked,
          size: RecorderLayout.icon,
          color: row.reviewed ? financeAccent(context) : muted,
          semanticLabel: row.reviewed ? '已核对' : '未盘点',
        ),
        title: Text(row.name),
        subtitle: detail.isEmpty
            ? null
            : Text(detail,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: row.staleValuation || previouslySkipped
                        ? financeTokens(context).warning
                        : muted)),
        amount: Text(money(actual ?? row.bookCents),
            semanticsLabel:
                '${actual == null ? '账面' : '实盘'} ${money(actual ?? row.bookCents)}',
            style: Theme.of(context)
                .textTheme
                .bodyLarge
                ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        onTap: disabled ? null : onTap);
  }
}

class _ObservationDialog extends StatefulWidget {
  const _ObservationDialog({required this.row});
  final InventoryRow row;
  @override
  State<_ObservationDialog> createState() => _ObservationState();
}

class _ObservationState extends State<_ObservationDialog> {
  late final input = TextEditingController(
      text: money(widget.row.actualCents ?? widget.row.bookCents, symbol: false)
          .replaceAll(',', ''));
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void accept() {
    final value = parseMoney(input.text);
    if (value == null ||
        widget.row.assetClass == AssetClass.investment && value < 0) {
      setState(() => error = '请输入有效金额，最多两位小数。');
      return;
    }
    Navigator.pop(context, (cents: value));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return AlertDialog(
        scrollable: true,
        title: Text(r.name),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('账面余额 ${money(r.bookCents)}'),
              const SizedBox(height: 14),
              TextField(
                  controller: input,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(
                      decimal: true, signed: true),
                  onSubmitted: (_) => accept(),
                  decoration: InputDecoration(
                      labelText: r.assetClass == AssetClass.investment
                          ? '实际市值（元）'
                          : '实际余额（元）',
                      helperText: r.assetClass == AssetClass.liability
                          ? '欠款填负数，结清填 0。'
                          : null,
                      errorText: error)),
              if (r.reviewed)
                TextButton(
                    onPressed: () => Navigator.pop(context, (cents: null)),
                    child: const Text('标为未盘点')),
            ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: accept, child: const Text('确认余额'))
        ]);
  }
}
