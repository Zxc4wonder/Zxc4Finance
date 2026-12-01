import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/app.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/storage.dart';
import 'package:zxc4finance/record_export.dart';
import 'package:zxc4finance/record_export_files.dart';
import 'package:zxc4finance/screens/record_export.dart';
import 'package:zxc4finance/screens/settings.dart';

class ExportReadStore extends LedgerStore {
  ExportReadStore(this.durable);
  final LedgerData durable;
  int saveCalls = 0;
  @override
  Future<LedgerData> load() async => durable;
  @override
  Future<void> save(LedgerData data) async {
    saveCalls++;
    throw StateError('阅读导出不应写入账本');
  }
}

class ExportActions extends RecordExportActions {
  int generations = 0, saves = 0, shares = 0;
  bool cancel = false, fail = false;
  Completer<bool>? pending;
  RecordExportDocument? document;
  RecordExportFormat? generatedFormat;
  @override
  Future<RecordExportFile> generate(
      RecordExportDocument doc, RecordExportFormat format) async {
    generations++;
    document = doc;
    generatedFormat = format;
    return RecordExportFile(
        name: 'Meconomics-ledger.md',
        mimeType: 'text/markdown',
        bytes: Uint8List.fromList(utf8.encode(recordExportMarkdown(doc))));
  }

  @override
  Future<bool> save(RecordExportFile file) async {
    saves++;
    if (fail) throw PlatformException(code: 'write', message: '空间不足，请重试');
    return pending == null ? !cancel : pending!.future;
  }

  @override
  Future<void> share(RecordExportFile file) async {
    shares++;
    if (fail) throw PlatformException(code: 'share', message: '无法打开系统分享');
  }
}

void main() {
  late ExportReadStore store;
  late LedgerController controller;
  late ExportActions actions;
  late LedgerData initial;
  setUp(() async {
    initial = LedgerData(
      accounts: const [
        Account(id: 'a', name: '私密账户', openingBalanceCents: 100000)
      ],
      entries: [
        LedgerEntry(
            id: 'e6',
            kind: EntryKind.expense,
            amountCents: 3200,
            accountId: 'a',
            category: '餐饮',
            note: '私密账单备注',
            date: DateTime(2026, 11, 6)),
        LedgerEntry(
            id: 'e7',
            kind: EntryKind.expense,
            amountCents: 4800,
            accountId: 'a',
            category: '娱乐',
            date: DateTime(2026, 11, 7)),
      ],
    );
    store = ExportReadStore(initial);
    controller = LedgerController(store);
    await controller.load();
    actions = ExportActions();
  });
  tearDown(() => controller.dispose());

  Future<void> open(WidgetTester tester, {bool narrow = false}) async {
    tester.view.physicalSize = Size(narrow ? 320 : 390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: const RecorderApp()
          .theme(narrow ? Brightness.dark : Brightness.light),
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(narrow ? 1.3 : 1)),
          child: child!),
      home: RecordExportScreen(
          controller: controller,
          initialStart: DateTime(2026, 11, 6),
          initialEnd: DateTime(2026, 11, 7),
          actions: actions),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label).last);
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tap(tester, '预览完整内容');
    await tap(tester, '保存文件');
  }

  testWidgets(
      'finance export freezes a single revision and omits private fields by default',
      (tester) async {
    await open(tester);
    controller.data = initial.copyWith(entries: []);
    await save(tester);
    final doc = actions.document!;
    final text = recordExportMarkdown(doc);
    expect(doc.options.scope, RecordExportScope.ledger);
    expect(doc.entryCount, 2);
    expect(doc.expenseCents, 8000);
    expect(text, contains('## 2026-11-06'));
    expect(text, contains('## 2026-11-07'));
    expect(
        text.indexOf('## 2026-11-06'), lessThan(text.indexOf('## 2026-11-07')));
    expect(text, isNot(contains('私密账户')));
    expect(text, isNot(contains('私密账单备注')));
    expect(actions.generatedFormat, RecordExportFormat.markdown);
    expect(store.saveCalls, 0);
    expect(encodeFinanceBackup(store.durable), encodeFinanceBackup(initial));
  });

  testWidgets(
      'explicit privacy switches and file format reach the reviewed output',
      (tester) async {
    await open(tester);
    await tester.tap(find.byType(DropdownButtonFormField<RecordExportFormat>));
    await tester.pumpAndSettle();
    await tap(tester, 'PDF · 阅读和打印');
    await tap(tester, '导出字段');
    await tap(tester, '账户名称');
    await tap(tester, '账单备注');
    await save(tester);
    expect(actions.generatedFormat, RecordExportFormat.pdf);
    final markdown = recordExportMarkdown(actions.document!);
    expect(markdown, contains('私密账户'));
    expect(markdown, contains('私密账单备注'));
    expect(store.saveCalls, 0);
  });

  testWidgets(
      'selected transactions and select-all reset affect only the export',
      (tester) async {
    await open(tester);
    await tap(tester, '逐条选择记录');
    await tap(tester, '全不选');
    await tap(tester, '全选');
    await tester.tap(find.byKey(const ValueKey('entry:e6')));
    await tester.pumpAndSettle();
    await tap(tester, '完成');
    await save(tester);
    final doc = actions.document!;
    expect(doc.entryCount, 1);
    expect(doc.expenseCents, 4800);
    expect(doc.options.excludedEntries, {'e6'});
    expect(recordExportMarkdown(doc), isNot(contains('餐饮')));
    expect(recordExportMarkdown(doc), contains('娱乐'));
    expect(store.durable.entries.length, 2);
    expect(store.saveCalls, 0);
  });

  testWidgets(
      'cancel, failure, busy and retry retain preview and never save ledger',
      (tester) async {
    await open(tester);
    actions.cancel = true;
    await save(tester);
    expect(find.text('已取消保存，导出选择仍保留。'), findsOneWidget);
    actions.fail = true;
    await tap(tester, '保存文件');
    expect(find.textContaining('空间不足'), findsOneWidget);
    actions.fail = false;
    actions.pending = Completer<bool>();
    await tester.tap(find.text('保存文件'));
    await tester.pump();
    expect(find.text('正在生成…'), findsOneWidget);
    final share = tester
        .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '分享'));
    expect(share.onPressed, isNull);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('检查导出内容'), findsOneWidget);
    actions.pending!.complete(true);
    await tester.pumpAndSettle();
    expect(actions.generations, 1);
    await tap(tester, '分享');
    expect(actions.shares, 1);
    expect(find.textContaining('系统分享面板已打开'), findsOneWidget);
    expect(store.saveCalls, 0);
  });

  testWidgets(
      'narrow dark large text handles settings and preview without overflow',
      (tester) async {
    await open(tester, narrow: true);
    expect(tester.takeException(), isNull);
    await tap(tester, '导出字段');
    await tap(tester, '预览完整内容');
    await tester.drag(find.byKey(const ValueKey('record-export-preview')),
        const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview action stays above the keyboard', (tester) async {
    await open(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(find.text('预览完整内容')).dy, lessThan(544));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'settings retains existing backups and CSV alongside document export',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SettingsScreen(controller: controller))));
    expect(find.text('导出财务备份'), findsOneWidget);
    expect(find.text('从备份恢复'), findsOneWidget);
    expect(find.text('导出账单 CSV'), findsOneWidget);
    await tap(tester, '导出财务 PDF / Markdown');
    expect(find.text('导出财务账本'), findsOneWidget);
    expect(store.saveCalls, 0);
  });
}
