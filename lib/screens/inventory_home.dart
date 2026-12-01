import 'package:flutter/material.dart';

import '../controller.dart';
import '../domain.dart';
import '../finance_widgets.dart' show financeTokens;
import '../inventory.dart';
import '../ui.dart';
import 'inventory.dart';
import 'inventory_report.dart';

/// Asset inventory entry point. Keep the small dashboard query
/// independent of navigation, scrolling, and ordinary widget rebuilds.
class InventoryHomeActions extends StatefulWidget {
  const InventoryHomeActions(
      {super.key, required this.controller, required this.onAccounts});
  final LedgerController controller;
  final VoidCallback onAccounts;

  @override
  State<InventoryHomeActions> createState() => _InventoryHomeActionsState();
}

class _InventoryHomeActionsState extends State<InventoryHomeActions> {
  late LedgerData source;
  late Future<(InventorySession?, InventoryReport?)> overview;
  bool opening = false;

  Future<(InventorySession?, InventoryReport?)> _read() async {
    final session = await widget.controller.loadInventoryDraft();
    final latest = await widget.controller.inventoryHistory(limit: 1);
    return (session, latest.firstOrNull);
  }

  void refresh() {
    source = widget.controller.data;
    overview = _read();
  }

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void didUpdateWidget(covariant InventoryHomeActions old) {
    super.didUpdateWidget(old);
    if (widget.controller != old.controller ||
        !identical(source, widget.controller.data)) refresh();
  }

  Future<void> openInventory(
      InventorySession? existing, InventoryReport? last) async {
    if (opening) return;
    if (widget.controller.data.accounts.isEmpty) {
      widget.onAccounts();
      return;
    }
    setState(() => opening = true);
    try {
      var day = dateOnly(DateTime.now());
      if (existing == null && last?.date == day) {
        final picked = await showDatePicker(
          context: context,
          initialDate: day,
          firstDate: DateTime(1),
          lastDate: day,
          helpText: '选择盘点日期',
        );
        if (picked == null || !mounted) return;
        if (picked == last!.date) {
          await Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => InventoryReportScreen(report: last),
          ));
          return;
        }
        day = picked;
      }
      // Read at navigation time as another route may have advanced the draft.
      final session = await widget.controller.startInventory(day);
      if (!mounted) return;
      final report = await Navigator.of(context).push<InventoryReport>(
        MaterialPageRoute(
            builder: (_) =>
                InventoryScreen(controller: widget.controller, draft: session)),
      );
      if (report != null && mounted) {
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => InventoryReportScreen(report: report),
        ));
      }
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted)
        setState(() {
          opening = false;
          refresh();
        });
    }
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<(InventorySession?, InventoryReport?)>(
        future: overview,
        builder: (context, snap) {
          final session = snap.data?.$1, last = snap.data?.$2;
          final latestToday = last?.date == dateOnly(DateTime.now());
          String shortDate(DateTime date) => date.year == DateTime.now().year
              ? '${date.month} 月 ${date.day} 日'
              : dateKey(date);
          final status = session != null
              ? '${dateKey(session.draft.date)} 草稿 · 已核对 ${session.draft.actualCents.length} 个账户'
              : last != null
                  ? '上次盘点 · ${shortDate(last.date)}${last.complete ? '' : ' · 部分核对'}'
                  : snap.hasError
                      ? '盘点记录读取失败'
                      : null;
          final palette = financeTokens(context);
          final label = session != null
              ? '继续盘点'
              : latestToday
                  ? '补做盘点'
                  : '资产盘点';
          final text = Theme.of(context).textTheme;
          Future<void> history() async {
            await Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) =>
                    InventoryHistoryScreen(controller: widget.controller)));
            if (mounted) setState(refresh);
          }

          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OverflowBar(
                    spacing: 8,
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.start,
                    children: [
                      Semantics(
                          header: true,
                          child: Text('资产账户', style: text.titleMedium)),
                      Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton.icon(
                              key: const ValueKey('asset-inventory-start'),
                              onPressed: opening ||
                                      snap.connectionState ==
                                          ConnectionState.waiting
                                  ? null
                                  : () => openInventory(session, last),
                              icon: const Icon(
                                  Icons.assignment_turned_in_outlined,
                                  size: 16),
                              label: Text(label),
                            ),
                            if (last != null)
                              TextButton(
                                  onPressed: history, child: const Text('盘点记录'))
                            else
                              IconButton(
                                  tooltip: '盘点记录',
                                  onPressed: history,
                                  icon: Icon(Icons.history,
                                      size: 17, color: palette.muted)),
                          ]),
                    ]),
                if (status != null)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(status,
                          style: text.bodySmall?.copyWith(
                              color: snap.hasError
                                  ? palette.warning
                                  : palette.muted))),
              ]);
        },
      );
}
