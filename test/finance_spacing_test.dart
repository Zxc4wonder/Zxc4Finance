import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/app.dart';
import 'package:zxc4finance/appearance.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/finance_widgets.dart';
import 'package:zxc4finance/screens/ledger.dart';

import 'app_flow_test.dart' show MemoryLedgerStore, openTab;

void main() {
  testWidgets(
      'narrow large-text metrics keep cents together with full-value semantics',
      (t) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final font = FontLoader('MetricFixture')
      ..addFont(rootBundle.load('assets/export_fonts/NotoSansSC-Regular.ttf'));
    await font.load();
    final base = const RecorderApp().theme(Brightness.light);
    for (final value in ['¥1,671.00', '¥9,876,543,210.99']) {
      await t.pumpWidget(MaterialApp(
        theme: base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'MetricFixture')),
        home: Scaffold(
            body: Center(
                child: SizedBox(
          width: 320 - 2 * (RecorderLayout.edge + RecorderLayout.cardInset),
          child: FinanceMetric(caption: '本月实际消费', value: value),
        ))),
      ));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel(value), findsOneWidget);
      final paragraph = t.renderObject<RenderParagraph>(find.descendant(
          of: find.text(value), matching: find.byType(RichText)));
      final text = TextPainter(
          text: paragraph.text,
          textDirection: paragraph.textDirection,
          textScaler: paragraph.textScaler)
        ..layout(maxWidth: paragraph.size.width);
      expect(paragraph.textScaler.scale(40), 60);
      expect(text.computeLineMetrics().length,
          value == '¥1,671.00' ? 1 : greaterThan(1));
      text.dispose();
    }
  });
  testWidgets(
      'asset history precedes inventory and accounts; scrolling entries stays clear of the add action',
      (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final today = dateOnly(DateTime.now());
    final start = DateTime(today.year, today.month - 6);
    final data = LedgerData(baselineDate: start, accounts: [
      Account(
          id: 'bank',
          name: '银行卡',
          openingDate: start,
          openingBalanceCents: 100000,
          classHistory: [AccountPolicy(start, AssetClass.cash)]),
    ], entries: [
      for (int n = 0; n < 20; n++)
        LedgerEntry(
            id: 'bill-${n.toString().padLeft(2, '0')}',
            kind: n.isEven ? EntryKind.expense : EntryKind.income,
            accountId: 'bank',
            category: n.isEven ? '餐饮' : '工资',
            note: '流水 $n',
            amountCents: (n + 1) * 100,
            date: today),
    ]);
    await t.pumpWidget(RecorderApp(
        store: MemoryLedgerStore(data), initialPalette: RecorderPalette.mauve));
    await t.pumpAndSettle();
    final chart = t.getRect(find.byType(TrendArea));
    final action =
        t.getRect(find.byKey(const ValueKey('asset-inventory-start')));
    final accounts = t.getRect(find.text('资产账户'));
    final amount = find
        .bySemanticsLabel('净资产 ${money(assetPosition(data, today).netCents)}');
    expect(chart.left, inInclusiveRange(20, 30));
    expect(chart.top, greaterThan(t.getRect(amount).bottom));
    expect(chart.bottom, lessThan(action.top));
    expect((action.center.dy - accounts.center.dy).abs(), lessThan(48));

    await t.tap(find.byTooltip('选择趋势时间范围'));
    await t.pumpAndSettle();
    await t.tap(find.text('近 12 个月'));
    await t.pumpAndSettle();
    final trend = t.widget<TrendArea>(find.byType(TrendArea));
    expect(trend.values, hasLength(12));
    expect(trend.values.first, isNull);
    final visible = t.getRect(find.byType(TrendArea));
    await t.tapAt(Offset(visible.left + 4, visible.top + 24));
    await t.pumpAndSettle();
    expect(find.text(trend.pointLabels.first), findsOneWidget);
    expect(find.text('缺少可比数据'), findsOneWidget);

    await openTab(t, '账本');
    final scroll = find.descendant(
        of: find.byType(LedgerScreen), matching: find.byType(CustomScrollView));
    final button = find.byType(FloatingActionButton);
    final addRect = t.getRect(button);
    expect(t.getRect(scroll).bottom, lessThanOrEqualTo(addRect.top));
    for (final amount in ['+20.00', '−19.00']) {
      final text = t.widget<Text>(find.text(amount));
      expect(text.style!.color,
          Theme.of(t.element(find.text(amount))).colorScheme.onSurface);
      expect(text.style!.fontFamily, 'Manrope');
      expect(text.style!.fontWeight, FontWeight.w400);
      expect(
          text.style!.fontFeatures,
          containsAll([
            const FontFeature.tabularFigures(),
            const FontFeature.liningFigures(),
          ]));
      expect(text.textAlign, TextAlign.end);
    }
    final viewport = t.widget<Scrollable>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)).first);
    expect(viewport.axisDirection, AxisDirection.down);
    await t.fling(scroll, const Offset(0, -2100), 2500);
    await t.pumpAndSettle();
    final last = find.text('−1.00');
    expect(last.hitTestable(), findsOneWidget);
    expect(t.getRect(last).bottom, lessThan(addRect.top));
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.text('金额'), findsWidgets);
    expect(t.takeException(), isNull);
  });
}
