import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/app.dart';
import 'package:zxc4finance/appearance.dart';
import 'package:zxc4finance/finance_widgets.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/screens/assets_dashboard.dart';

import 'app_flow_test.dart'
    show MemoryLedgerStore, oneAccount, openTab, phoneApp;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.recorder/app');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
      'first install, legacy preferences and unknown keys decode independently',
      () async {
    expect(await loadRecorderAppearance(), defaultAppearance);
    for (final (stored, expected) in [
      (
        {'palette': 'sage'},
        (palette: RecorderPalette.forest, mode: ThemeMode.system)
      ),
      (
        {'palette': 'mauve'},
        (palette: RecorderPalette.mauve, mode: ThemeMode.system)
      ),
      (
        {'palette': 'future', 'mode': 'dark'},
        (palette: defaultPalette, mode: ThemeMode.dark)
      ),
      (
        {'palette': 'graphite', 'mode': 'future'},
        (palette: RecorderPalette.graphite, mode: ThemeMode.system)
      ),
      (<String, String?>{'palette': null, 'mode': null}, defaultAppearance),
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => stored);
      expect(await loadRecorderAppearance(), expected);
    }
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'read'));
    expect(await loadRecorderAppearance(), defaultAppearance);
  });

  Future<void> select(WidgetTester t, String label) async {
    final target = find.text(label).last;
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
      'four themes and independent modes save, repaint, restart and reset',
      (t) async {
    Map<String, String> durable = {};
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAppearance') return durable;
      if (call.method == 'setAppearance')
        durable = Map<String, String>.from(call.arguments as Map);
      return null;
    });
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    final store = MemoryLedgerStore(oneAccount);
    await phoneApp(t, store);
    await openTab(t, '分析');
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await select(t, '外观');
    BuildContext screen() => t.element(find.byType(SegmentedButton<ThemeMode>));
    for (final palette in [
      RecorderPalette.forest,
      RecorderPalette.mauve,
      RecorderPalette.graphite,
      RecorderPalette.mist
    ]) {
      await select(t, palette.label);
      expect(RecorderAppearance.maybeOf(screen())!.palette, palette);
      expect((await loadRecorderAppearance()).palette, palette);
      for (final (mode, label, brightness) in [
        (ThemeMode.light, '浅色', Brightness.light),
        (ThemeMode.dark, '深色', Brightness.dark),
        (ThemeMode.system, '跟随系统', Brightness.dark),
      ]) {
        await select(t, label);
        expect(Theme.of(screen()).brightness, brightness);
        expect(
            (await loadRecorderAppearance()), (palette: palette, mode: mode));
      }
    }
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await t.pumpAndSettle();
    expect(Theme.of(screen()).brightness, Brightness.light);
    await select(t, '藕紫');
    await select(t, '深色');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(
        t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 2);
    expect(store.saveCalls, 0);
    await t.pumpWidget(const SizedBox.shrink());
    final saved = await loadRecorderAppearance();
    await t.pumpWidget(RecorderApp(
        store: MemoryLedgerStore(oneAccount),
        initialPalette: saved.palette,
        initialMode: saved.mode));
    await t.pumpAndSettle();
    expect(Theme.of(t.element(find.byType(NavigationBar))).colorScheme.primary,
        RecorderPalette.mauve.scheme(Brightness.dark).primary);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await select(t, '外观');
    await select(t, '恢复默认');
    expect(await loadRecorderAppearance(), defaultAppearance);
  });

  testWidgets(
      'pending preference previews immediately and failed write rolls back; retry succeeds',
      (t) async {
    final gate = Completer<void>();
    var fail = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setAppearance' && fail) {
        await gate.future;
        throw PlatformException(code: 'write');
      }
      return null;
    });
    await phoneApp(t, MemoryLedgerStore());
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await select(t, '外观');
    await t.tap(find.text('雾蓝'));
    await t.pump();
    final ctx = t.element(find.byType(SegmentedButton<ThemeMode>));
    expect(RecorderAppearance.maybeOf(ctx)!.palette, RecorderPalette.mist);
    gate.complete();
    await t.pumpAndSettle();
    expect(RecorderAppearance.maybeOf(ctx)!.palette, defaultPalette);
    fail = false;
    await select(t, '重试');
    expect(RecorderAppearance.maybeOf(ctx)!.palette, RecorderPalette.mist);
  });

  test('all eight color sets maintain readable semantic and control text', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
    }

    for (final brightness in Brightness.values) {
      final mist = RecorderPalette.mist.tokens(brightness);
      for (final palette in RecorderPalette.values) {
        final t = palette.tokens(brightness), scheme = t.scheme;
        expect(t.positive, mist.positive);
        expect(t.negative, mist.negative);
        expect(t.positive.g, greaterThan(t.positive.r));
        expect(t.negative.r, greaterThan(t.negative.g));
        for (final ink in [
          t.positive,
          t.negative,
          t.warning,
          t.muted,
          t.ink,
          scheme.primary
        ]) {
          for (final surface in [t.surface, t.background, t.tint]) {
            expect(contrast(ink, surface), greaterThanOrEqualTo(4.5),
                reason: '${palette.name} ${brightness.name}: $ink on $surface');
          }
        }
        expect(contrast(scheme.onPrimary, scheme.primary),
            greaterThanOrEqualTo(4.5));
        for (final accent in t.categories) {
          expect(contrast(accent, t.surface), greaterThanOrEqualTo(3));
        }
      }
    }
  });

  testWidgets('only the expressed financial event colors a transaction amount',
      (t) async {
    LedgerEntry entry(EntryKind kind,
            {FinanceType type = FinanceType.standard,
            String? refund,
            int? valuation}) =>
        LedgerEntry(
            id: 'example',
            kind: kind,
            accountId: 'a',
            date: DateTime(2026, 12, 1),
            amountCents: 1250,
            category: '测试',
            financeType: type,
            refundOf: refund,
            valuationCents: valuation);
    for (final palette in RecorderPalette.values) {
      await t.pumpWidget(MaterialApp(
          theme: const RecorderApp().theme(Brightness.light, palette),
          home: const SizedBox()));
      await t.pumpAndSettle();
      final ctx = t.element(find.byType(SizedBox).last),
          tokens = financeTokens(ctx);
      expect(financeFlowColor(ctx, entry(EntryKind.expense)), tokens.neutral);
      expect(financeFlowColor(ctx, entry(EntryKind.income)), tokens.neutral);
      expect(
          financeFlowColor(ctx,
              entry(EntryKind.expense, type: FinanceType.investmentReturn)),
          tokens.negative);
      for (final value in [
        entry(EntryKind.transfer),
        entry(EntryKind.transfer, type: FinanceType.prepayment),
        entry(EntryKind.adjustment),
        entry(EntryKind.income, refund: 'source'),
        entry(EntryKind.adjustment,
            type: FinanceType.investmentReturn, valuation: 120000)
      ]) {
        expect(financeFlowColor(ctx, value), tokens.neutral);
      }
    }
  });

  testWidgets(
      'large negative balance, long name, empty ledger and scaled width remain accessible',
      (t) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final now = DateTime.now();
    final account = Account(
        id: 'long',
        name: '受托管理的长期家庭住房装修项目贷款专用账户',
        openingDate: DateTime(2020),
        openingBalanceCents: -987654321099,
        classHistory: [AccountPolicy(DateTime(2020), AssetClass.liability)]);
    for (final data in [
      const LedgerData(),
      LedgerData(accounts: [account])
    ]) {
      await t.pumpWidget(RecorderApp(
          key: UniqueKey(),
          store: MemoryLedgerStore(data),
          initialPalette: RecorderPalette.graphite,
          initialMode: ThemeMode.dark));
      await t.pumpAndSettle();
      expect(find.byType(AssetsDashboard), findsOneWidget);
      if (data.accounts.isNotEmpty) {
        expect(assetPosition(data, now).netCents, -987654321099);
        final netAssets = find.bySemanticsLabel('净资产 -¥9,876,543,210.99');
        final number = t.widget<Text>(
            find.descendant(of: netAssets, matching: find.byType(Text)));
        expect(number.data!.replaceAll('\u200b', ''), '−¥9,876,543,210.99');
        expect(number.style!.fontFamily, 'Manrope');
        expect(number.style!.fontWeight, FontWeight.w500);
        final item = find.text('负债');
        await t.scrollUntilVisible(item.hitTestable(), 180,
            scrollable: find
                .descendant(
                  of: find.byType(AssetsDashboard),
                  matching: find.byType(Scrollable),
                )
                .first);
        await t.tap(item);
        await t.pumpAndSettle();
        expect(find.widgetWithText(ListTile, account.name), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    }
  });
}
