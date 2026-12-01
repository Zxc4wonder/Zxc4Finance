import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/appearance.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/finance.dart';
import 'package:zxc4finance/recorder_theme.dart';
import 'package:zxc4finance/screens/ledger.dart';

import 'app_flow_test.dart' show MemoryLedgerStore;

void main() {
  testWidgets(
      'same-day entries share one date and retain their category, account and amount after filtering',
      (tester) async {
    final day = DateTime(2025, 6, 28);
    final data = LedgerData(
      accounts: [
        Account(
            id: 'bank',
            name: '日常银行卡',
            openingBalanceCents: 0,
            openingDate: DateTime(2025))
      ],
      entries: [
        for (final (id, category, note, cents, date) in [
          ('lunch', '餐饮', '午餐', 2800, day),
          ('supplies', '日用', '日用采购', 54000, day),
          ('fare', '交通', '出行', 90000, DateTime(2025, 6, 20)),
        ])
          LedgerEntry(
              id: id,
              kind: EntryKind.expense,
              accountId: 'bank',
              date: date,
              amountCents: cents,
              category: category,
              note: note),
      ],
    );
    final controller = LedgerController(MemoryLedgerStore(data))
      ..data = data
      ..loading = false;
    addTearDown(controller.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    LedgerEntry? opened;
    await tester.pumpWidget(MaterialApp(
      theme: recorderTheme(RecorderPalette.mauve, Brightness.dark),
      home: Scaffold(
          body: LedgerScreen(
              controller: controller,
              month: day,
              onAdd: () {},
              onAccounts: () {},
              onEdit: (entry) => opened = entry)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('28'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('餐饮 · 日常银行卡'), findsOneWidget);
    expect(find.text('日用 · 日常银行卡'), findsOneWidget);
    expect(find.text('−540.00'), findsOneWidget);
    await tester.tap(find.byTooltip('搜索账单'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '午餐');
    await tester.pumpAndSettle();
    expect(find.text('28'), findsOneWidget);
    expect(find.text('20'), findsNothing);
    expect(find.text('日用采购'), findsNothing);
    await tester.tap(find.text('−28.00'));
    expect(opened?.id, 'lunch');
    expect(tester.takeException(), isNull);
  });
}
