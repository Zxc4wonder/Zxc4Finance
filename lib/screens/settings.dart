import 'package:flutter/material.dart';

import '../app_version.dart';
import '../appearance.dart';
import '../brand.dart';
import '../controller.dart';
import '../file_transfer.dart';
import '../finance.dart';
import '../migration_archive.dart';
import '../ui.dart';
import 'appearance_settings.dart';
import 'launcher_shortcut.dart';
import 'record_export.dart';
import 'recurring.dart';

class SettingsScreen extends StatefulWidget {
  final LedgerController controller;
  final Future<String?> Function()? pickBackup;
  const SettingsScreen({super.key, required this.controller, this.pickBackup});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool busy = false;
  String? version;

  @override
  void initState() {
    super.initState();
    loadAppVersion().then((value) {
      if (mounted) setState(() => version = value);
    });
  }

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await operation();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> restore() async {
    FinanceRestore? backup;
    if (widget.pickBackup == null) {
      backup = await pickFinanceRestore();
    } else {
      final source = await widget.pickBackup!();
      if (source != null) backup = readFinanceRestore(source);
    }
    if (backup == null || !mounted) return;
    final data = backup.data;
    final before = widget.controller.data;
    final accounts = {
      for (final account in [...before.accounts, ...data.accounts])
        account.id: account.name
    };
    final ids = accounts.keys.toList();
    final today = DateTime.now();
    final currentBalances = assetPosition(before, today).balances;
    final restoredBalances = assetPosition(data, today).balances;
    final legacy = backup.legacy;
    final inventory = backup.inventory;
    final accepted = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
                    title: const Text('恢复这份备份？'),
                    content: SizedBox(
                        width: 440,
                        child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: ids.length + 1,
                            itemBuilder: (_, index) {
                              if (index == 0)
                                return Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Text(
                                        '备份有 ${data.accounts.length} 个账户、${data.entries.length} 笔账单、${data.rules.length} 条固定收支。'
                                        '${before.goals.isNotEmpty || data.goals.isNotEmpty ? '\n历史预留目标（只读）：当前 ${before.goals.length} 个目标 → 备份 ${data.goals.length} 个目标。' : ''}'
                                        '\n\n当前 ${before.entries.length} 笔账单将被完整替换。如需保留当前版本，请先导出财务备份。'
                                        '\n盘点报告 ${inventory.reports.length} 份，${inventory.draft == null ? '无草稿' : '含一份未完成草稿'}。恢复后以备份为准。'
                                        '${before.financialPlans.isNotEmpty || data.financialPlans.isNotEmpty ? '\n年度储蓄与收入计划：${before.financialPlans.length} 年 → ${data.financialPlans.length} 年。' : ''}'
                                        '${legacy ? '\n\n旧备份仅恢复财务记录，原文件可继续保留。' : ''}\n\n截至 ${dateKey(today)} 的账户余额'));
                              final id = ids[index - 1];
                              final was = currentBalances[id],
                                  next = restoredBalances[id];
                              return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(accounts[id]!),
                                  subtitle: Text(
                                      '${was == null ? '无此账户' : money(was)} → ${next == null ? '无此账户' : money(next)}'));
                            })),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dialog, true),
                          child: const Text('替换并恢复')),
                    ])) ??
        false;
    if (!accepted || !mounted) return;
    await widget.controller.update((current) {
      if (!identical(current, before)) throw StateError('预览后账本有变化，请重新选择备份。');
      return data;
    }, restoredObservations: backup.observations, restoredInventory: inventory);
    if (mounted) showMessage(context, '财务备份已恢复。');
  }

  Future<void> exportCsvWithCutoff() async {
    final data = widget.controller.data;
    final today = dateOnly(DateTime.now());
    final latest = data.entries.fold<DateTime>(
        today,
        (last, entry) =>
            entry.date.isAfter(last) ? dateOnly(entry.date) : last);
    var end = today;
    if (latest.isAfter(today)) {
      final picked = await showDialog<DateTime>(
          context: context,
          builder: (dialog) =>
              SimpleDialog(title: const Text('选择 CSV 截止日'), children: [
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(dialog, today),
                    child: Text('截至今天 · ${dateKey(today)}')),
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(dialog, latest),
                    child: Text('包括未来已录账单至 ${dateKey(latest)}')),
                const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                    child:
                        Text('选择未来日期时，CSV 也会按现有预付计划推算该日前的摊销。未来行请按日期与已发生明细区分。')),
              ]));
      if (picked == null || !mounted) return;
      end = picked;
    }
    if (await saveCsvFile(financeCsv(data, end: end)) && mounted) {
      showMessage(context, '已导出截至 ${dateKey(end)} 的财务明细。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final archive = controller.store.migrationBackup;
    final appearance = RecorderAppearance.maybeOf(context);
    final theme = Theme.of(context);
    void open(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    return ListView(padding: RecorderLayout.page, children: [
      if (appearance != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.palette_outlined),
          title: const Text('外观'),
          subtitle: Text(appearance.palette.label),
          trailing: const Icon(Icons.chevron_right),
          onTap: busy ? null : () => open(const AppearanceSettings()),
        ),
      ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_repeat_outlined),
          title: const Text('固定收支'),
          onTap: () => open(RecurringScreen(controller: controller))),
      const SizedBox(height: RecorderLayout.sectionGap),
      ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.save_alt),
          title: const Text('导出财务备份'),
          subtitle: const Text('JSON · 账户、账单、规则、目标、分摊及盘点'),
          onTap: busy
              ? null
              : () => run(() async {
                    if (await saveFinanceBackup(
                            await controller.store.exportBackup()) &&
                        mounted) showMessage(context, '财务备份已保存。');
                  })),
      ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.restore_outlined),
          title: const Text('从备份恢复'),
          subtitle: const Text('选择财务 JSON、旧版 JSON 或 ZIP，预览后替换'),
          onTap: busy ? null : () => run(restore)),
      if (archive != null)
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.folder_copy_outlined),
            title: const Text('保存升级前完整备份'),
            subtitle: Text(controller.store.migrationExportVerified
                ? '已验证过外部副本，可另存一份。'
                : '目前仅保存在应用内，卸载会丢失。请选择本地文件夹另存；回读校验通过后才清理旧文件。'),
            onTap: busy
                ? null
                : () => run(() async {
                      await MigrationArchive.verify(archive);
                      if (await saveMigrationDirectory(archive)) {
                        await controller.store.completeVerifiedArchiveExport();
                        if (mounted) showMessage(context, '升级前完整备份已保存并校验。');
                      }
                    })),
      if (busy) const LinearProgressIndicator(),
      const SizedBox(height: RecorderLayout.sectionGap),
      ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.table_chart_outlined),
          title: const Text('导出账单 CSV'),
          subtitle: const Text('默认截至今天，包含已发生的摊销'),
          onTap: busy ? null : () => run(exportCsvWithCutoff)),
      ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: const Text('导出财务 PDF / Markdown'),
          onTap: busy
              ? null
              : () => open(RecordExportScreen(controller: controller))),
      const SizedBox(height: RecorderLayout.sectionGap),
      ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.add_to_home_screen),
          title: const Text('自定义桌面图标'),
          onTap: () => open(const LauncherShortcutScreen())),
      ListTile(
        leading: Image.asset(appLogoAsset,
            width: 40, height: 40, excludeFromSemantics: true),
        title: Text(version == null ? appName : '$appName $version'),
        subtitle: const Text('关于 $appName'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showAboutDialog(
          context: context,
          applicationIcon: Image.asset(appLogoAsset,
              width: 48, height: 48, excludeFromSemantics: true),
          applicationName: appName,
          applicationVersion: version,
          children: const [Text('$developerName · $appTagline')],
        ),
      ),
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text('数据仅保存在本机。更换手机或卸载前，请导出财务备份。',
              style: theme.textTheme.bodyMedium)),
      Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
              onPressed: () => showLicensePage(
                  context: context,
                  applicationName: appName,
                  applicationVersion: version),
              child: const Text('开源组件许可'))),
    ]);
  }
}
