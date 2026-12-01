import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'appearance.dart';
import 'brand.dart';
import 'recorder_theme.dart';
import 'controller.dart';
import 'storage.dart';
import 'ui.dart';
import 'finance.dart';
import 'finance_widgets.dart';
import 'screens/accounts.dart';
import 'screens/assets_dashboard.dart';
import 'screens/financial_analysis.dart';
import 'screens/finance_tools.dart';
import 'screens/entry_editor.dart';
import 'screens/ledger.dart';
import 'screens/recurring.dart';
import 'screens/settings.dart';

class RecorderApp extends StatefulWidget {
  final LedgerStore? store;
  final RecorderPalette initialPalette;
  final ThemeMode initialMode;
  const RecorderApp(
      {super.key,
      this.store,
      this.initialPalette = defaultPalette,
      this.initialMode = ThemeMode.system});

  ThemeData theme(Brightness brightness,
          [RecorderPalette palette = defaultPalette]) =>
      recorderTheme(palette, brightness);

  @override
  State<RecorderApp> createState() => _RecorderAppState();
}

class _RecorderAppState extends State<RecorderApp> {
  late AppearanceChoice savedAppearance =
      (palette: widget.initialPalette, mode: widget.initialMode);
  late AppearanceChoice appearance = savedAppearance;
  late final LedgerStore store = widget.store ?? LedgerStore();

  Future<void> writes = Future<void>.value();
  int requestId = 0;

  Future<void> changeAppearance(RecorderPalette palette, ThemeMode mode) async {
    final next = (palette: palette, mode: mode);
    if (appearance == next) return;
    final id = ++requestId;
    // Keep disk writes ordered even if Settings is reopened during a save.
    setState(() => appearance = next);
    final write = writes.then((_) async {
      await saveRecorderAppearance(next);
      savedAppearance = next;
    });
    writes = write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    try {
      await write;
    } catch (_) {
      if (mounted && id == requestId)
        setState(() => appearance = savedAppearance);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) => RecorderAppearance(
      palette: appearance.palette,
      mode: appearance.mode,
      onChange: changeAppearance,
      child: MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: widget.theme(Brightness.light, appearance.palette),
        darkTheme: widget.theme(Brightness.dark, appearance.palette),
        themeMode: appearance.mode,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) {
          if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
            return child!;
          }
          // On edge-to-edge Android the system draws its keys over the app.
          // Keep the strip and its system glyphs readable even on devices that
          // continue using white keys after an application theme change.
          const navSurface = Color(0xff202124);
          final bottom = MediaQuery.paddingOf(context).bottom;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              systemNavigationBarColor: navSurface,
              systemNavigationBarDividerColor: navSurface,
              systemNavigationBarContrastEnforced: false,
              systemNavigationBarIconBrightness: Brightness.light,
            ),
            child: Stack(fit: StackFit.expand, children: [
              child!,
              if (bottom > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: bottom,
                  child:
                      const IgnorePointer(child: ColoredBox(color: navSurface)),
                ),
            ]),
          );
        },
        home: RecorderHome(store: store),
      ));
}

class RecorderHome extends StatefulWidget {
  final LedgerStore store;
  const RecorderHome({super.key, required this.store});
  @override
  State<RecorderHome> createState() => _HomeState();
}

class _HomeState extends State<RecorderHome> with WidgetsBindingObserver {
  late final LedgerController controller;
  int tab = 0;
  final visitedTabs = <int>{0};
  DateTime ledgerMonth = dateOnly(DateTime.now());
  DateTime analysisMonth = dateOnly(DateTime.now());
  bool catchingUp = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller = LedgerController(widget.store);
    load();
  }

  Future<void> load() async {
    await controller.load();
    if (mounted && controller.error == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) catchUp();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? false)) catchUp();
  }

  Future<void> catchUp() async {
    if (catchingUp ||
        controller.loading ||
        controller.saving ||
        controller.error != null ||
        !mounted) return;
    catchingUp = true;
    try {
      final today = dateOnly(DateTime.now());
      final pending = pendingRecurring(controller.data, today);
      if (pending.isEmpty) return;
      if (pending.length > 30) {
        if (!await confirm(
          context,
          title: '补记到期的固定收支？',
          message: '有 ${pending.length} 笔到期账目尚未记录。将按各自到期日期补入账本，并更新账户余额。',
          action: '补记账目',
        )) return;
        if (!mounted) return;
      }
      await controller.update((data) => applyRecurring(data, today));
      if (mounted) showMessage(context, '已补记 ${pending.length} 笔固定收支，账户余额已更新。');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      catchingUp = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    widget.store.close();
    super.dispose();
  }

  void selectTab(int value) {
    if (tab != value)
      setState(() {
        tab = value;
        visitedTabs.add(value);
      });
  }

  void settings() => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('设置')),
            body: SettingsScreen(controller: controller),
          ),
        ),
      );

  void recurring() => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => RecurringScreen(controller: controller),
        ),
      );

  void accounts() => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => AccountsScreen(controller: controller),
        ),
      );
  Future<void> add() async {
    if (controller.data.accounts.isEmpty) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => AccountEditor(controller: controller),
        ),
      );
    }
    if (mounted && controller.data.accounts.isNotEmpty) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => EntryEditor(controller: controller),
        ),
      );
    }
  }

  void edit(LedgerEntry entry) => Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
            builder: (_) => isManagedFinanceEntry(controller.data, entry)
                ? FinanceToolsScreen(controller: controller, entry: entry)
                : EntryEditor(controller: controller, entry: entry)),
      );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          if (controller.loading)
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          if (controller.error != null)
            return Scaffold(
              appBar: AppBar(title: const Text(appName)),
              body: Center(
                child: EmptyState(
                  icon: Icons.folder_off_outlined,
                  title: '暂时无法打开账本',
                  description: controller.error!,
                  action: '重试',
                  onAction: load,
                ),
              ),
            );
          const items = [
            (
              label: '资产',
              icon: Icons.account_balance_wallet_outlined,
              active: Icons.account_balance_wallet
            ),
            (
              label: '账本',
              icon: Icons.receipt_long_outlined,
              active: Icons.receipt_long
            ),
            (
              label: '分析',
              icon: Icons.bar_chart_outlined,
              active: Icons.bar_chart
            ),
          ];
          final pages = [
            AssetsDashboard(
                controller: controller, onAccounts: accounts, onEdit: edit),
            LedgerScreen(
                controller: controller,
                month: ledgerMonth,
                showLocalTools: false,
                onAccounts: accounts,
                onAdd: add,
                onEdit: edit),
            FinancialAnalysis(
                controller: controller, month: analysisMonth, onEdit: edit),
          ];
          final wide = MediaQuery.sizeOf(context).width >= 720;
          final colors = Theme.of(context).colorScheme;
          final ledgerPaper = tab == 1 ? colors.surface : null;
          final today = DateTime.now();
          final dateLabel = '${today.year} 年 ${today.month} 月 ${today.day} 日';
          final compactDate = MediaQuery.sizeOf(context).width <
              300 * MediaQuery.textScalerOf(context).scale(12) / 12;
          return Scaffold(
            backgroundColor: ledgerPaper,
            appBar: AppBar(
              backgroundColor: ledgerPaper,
              titleSpacing: 20,
              toolbarHeight: 56,
              title: Text(items[tab].label),
              actions: [
                if (tab == 0)
                  Text(compactDate ? '${today.month}/${today.day}' : dateLabel,
                      semanticsLabel: dateLabel,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant, fontSize: 12)),
                if (tab != 0)
                  FinanceMonthButton(
                      month: tab == 1 ? ledgerMonth : analysisMonth,
                      onChanged: (date) => setState(() {
                            if (tab == 1) {
                              ledgerMonth = date;
                            } else {
                              analysisMonth = date;
                            }
                          })),
                if (tab == 1)
                  PopupMenuButton<String>(
                      tooltip: '账本工具',
                      onSelected: (action) {
                        if (action == 'recurring') {
                          recurring();
                        } else if (action == 'finance') {
                          Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) =>
                                  FinanceToolsScreen(controller: controller)));
                        } else {
                          settings();
                        }
                      },
                      itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'recurring', child: Text('固定收支')),
                            PopupMenuItem(
                                value: 'finance', child: Text('资金业务与分摊')),
                            PopupMenuItem(value: 'settings', child: Text('设置')),
                          ])
                else
                  IconButton(
                      tooltip: '设置',
                      icon: const Icon(Icons.tune_rounded,
                          size: RecorderLayout.icon),
                      onPressed: controller.saving ? null : settings),
                const SizedBox(width: 8),
              ],
            ),
            body: SafeArea(
                top: false,
                bottom: wide && tab != 1,
                child: Stack(children: [
                  Row(children: [
                    if (wide)
                      NavigationRail(
                          selectedIndex: tab,
                          onDestinationSelected: selectTab,
                          labelType: NavigationRailLabelType.all,
                          destinations: [
                            for (final item in items)
                              NavigationRailDestination(
                                  icon: Icon(item.icon),
                                  selectedIcon: Icon(item.active),
                                  label: Text(item.label)),
                          ]),
                    Expanded(
                        child: Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 940),
                                child: IndexedStack(index: tab, children: [
                                  for (var i = 0; i < pages.length; i++)
                                    visitedTabs.contains(i)
                                        ? pages[i]
                                        : const SizedBox.shrink()
                                ])))),
                  ]),
                  if (controller.saving)
                    const Align(
                        alignment: Alignment.topCenter,
                        child: LinearProgressIndicator()),
                ])),
            // A dedicated footer keeps the action outside both the scrolling
            // ledger and the space Scaffold reserves for transient messages.
            bottomNavigationBar: wide && tab != 1
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (tab == 1)
                        SafeArea(
                            top: false,
                            bottom: wide,
                            child: Padding(
                              padding: EdgeInsets.only(left: wide ? 72 : 0),
                              child: FinancePanel(
                                  child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: RecorderLayout.edge,
                                    vertical: RecorderLayout.gap),
                                child: Align(
                                    alignment: Alignment.centerRight,
                                    child: FloatingActionButton.extended(
                                        onPressed:
                                            controller.saving ? null : add,
                                        tooltip: '记一笔',
                                        icon: const Icon(Icons.add,
                                            size: RecorderLayout.icon),
                                        label: const Text('记一笔'))),
                              )),
                            )),
                      if (!wide)
                        DecoratedBox(
                            decoration: BoxDecoration(
                                border: Border(
                                    top: BorderSide(
                                        color: colors.outlineVariant))),
                            child: Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: NavigationBar(
                                    selectedIndex: tab,
                                    onDestinationSelected: selectTab,
                                    destinations: [
                                      for (final item in items)
                                        NavigationDestination(
                                            icon: Icon(item.icon,
                                                size: RecorderLayout.icon),
                                            selectedIcon: Icon(item.active,
                                                size: RecorderLayout.icon),
                                            label: item.label)
                                    ]))),
                    ],
                  ),
          );
        },
      );
}
