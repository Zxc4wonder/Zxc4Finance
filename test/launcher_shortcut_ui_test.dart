import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/launcher_shortcut.dart';
import 'package:zxc4finance/screens/launcher_shortcut.dart';
import 'package:zxc4finance/screens/settings.dart';

import 'app_flow_test.dart' show MemoryLedgerStore, oneAccount;

class FakeShortcutActions extends LauncherShortcutActions {
  LauncherShortcutStatus current =
      const LauncherShortcutStatus(supported: true);
  Uint8List? image;
  Object? pickError, pinError, statusError;
  int picks = 0, pins = 0;
  Uint8List? submitted;
  Completer<LauncherShortcutResult>? pending;
  Completer<void>? firstPinStarted;
  LauncherShortcutResult result = LauncherShortcutResult.requested;

  @override
  Future<LauncherShortcutStatus> status() async {
    if (statusError != null) throw statusError!;
    return current;
  }

  @override
  Future<Uint8List?> pickImage() async {
    picks++;
    if (pickError != null) throw pickError!;
    return image;
  }

  @override
  Future<LauncherShortcutResult> pin(Uint8List png) async {
    pins++;
    submitted = png;
    if (pins == 1) firstPinStarted?.complete();
    if (pinError != null) throw pinError!;
    return pending == null ? result : pending!.future;
  }
}

Uint8List iconPhoto() {
  final image = img.Image(width: 32, height: 64);
  img.fill(image, color: img.ColorRgb8(120, 170, 210));
  return img.encodePng(image);
}

void main() {
  late FakeShortcutActions actions;
  setUp(() => actions = FakeShortcutActions()..image = iconPhoto());

  Future<void> open(WidgetTester tester, {bool narrow = false}) async {
    tester.view.physicalSize = Size(narrow ? 320 : 390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(brightness: narrow ? Brightness.dark : Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(narrow ? 1.3 : 1)),
        child: child!,
      ),
      home: Builder(
          builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              LauncherShortcutScreen(actions: actions))),
                  child: const Text('open'),
                ),
              )),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  ButtonStyleButton button(WidgetTester tester, String text) =>
      tester.widget<ButtonStyleButton>(find
          .ancestor(
            of: find.text(text),
            matching:
                find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
          )
          .first);

  Future<void> invoke(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    final dynamic action = button(tester, text).onPressed;
    expect(action, isNotNull);
    await tester.runAsync(() async {
      final dynamic future = action();
      if (future is Future) {
        await future.timeout(const Duration(seconds: 10));
      }
    });
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('unsupported launcher offers explanation and keeps original icon',
      (tester) async {
    actions.current = const LauncherShortcutStatus(supported: false);
    await open(tester);
    expect(find.textContaining('当前设备暂不支持'), findsOneWidget);
    expect(find.textContaining('原 logo 继续保留'), findsOneWidget);
    expect(find.text('从相册选择图片'), findsNothing);
    expect(find.text('应用到桌面'), findsNothing);
    expect(actions.pins, 0);
  });

  testWidgets('cancel and failed replacement preserve the current crop',
      (tester) async {
    await open(tester);
    expect(button(tester, '应用到桌面').onPressed, isNull);
    await invoke(tester, '从相册选择图片');
    final original = (tester
            .widget<CustomPaint>(find.byKey(const ValueKey('shortcut-crop')))
            .painter as dynamic)
        .image;
    actions.image = null;
    await invoke(tester, '换一张图片');
    expect(
        (tester
                .widget<CustomPaint>(
                    find.byKey(const ValueKey('shortcut-crop')))
                .painter as dynamic)
            .image,
        same(original));
    actions.pickError =
        PlatformException(code: 'photo', message: '无法读取图片，请换一张');
    await invoke(tester, '换一张图片');
    expect(find.textContaining('无法读取图片'), findsOneWidget);
    expect(
        (tester
                .widget<CustomPaint>(
                    find.byKey(const ValueKey('shortcut-crop')))
                .painter as dynamic)
            .image,
        same(original));
    expect(button(tester, '应用到桌面').onPressed, isNotNull);
    expect(actions.pins, 0);
  });

  testWidgets(
      'requested feedback does not claim successful pin and sends 512 PNG',
      (tester) async {
    await open(tester);
    await invoke(tester, '从相册选择图片');
    await invoke(tester, '应用到桌面');
    expect(find.textContaining('已请求添加。'), findsOneWidget);
    expect(find.textContaining('已添加到桌面'), findsNothing);
    final output = img.decodePng(actions.submitted!)!;
    expect((output.width, output.height), (512, 512));
    expect(actions.pins, 1);
  });

  testWidgets(
      'existing shortcut updates and failed submit can retry same photo',
      (tester) async {
    actions.current = const LauncherShortcutStatus(supported: true);
    actions.pinError = PlatformException(code: 'shortcut', message: '更新失败，请重试');
    await open(tester);
    await invoke(tester, '从相册选择图片');
    await invoke(tester, '应用到桌面');
    expect(find.textContaining('更新失败，请重试'), findsOneWidget);
    expect(find.textContaining('PlatformException'), findsNothing);
    expect(find.byKey(const ValueKey('shortcut-crop')), findsOneWidget);
    expect(button(tester, '应用到桌面').onPressed, isNotNull);
    actions.pinError = null;
    actions.result = LauncherShortcutResult.updated;
    await invoke(tester, '应用到桌面');
    expect(find.textContaining('已提交图标更新。'), findsOneWidget);
    expect(actions.picks, 1);
    expect(actions.pins, 2);
  });

  testWidgets('busy submission prevents duplicate requests and back navigation',
      (tester) async {
    await open(tester);
    await invoke(tester, '从相册选择图片');
    await tester.ensureVisible(find.text('应用到桌面'));
    final submit = button(tester, '应用到桌面').onPressed as Future<void> Function();
    late final Future<void> submission;
    const timeout = Duration(seconds: 30);
    await tester.runAsync(() async {
      actions.pending = Completer<LauncherShortcutResult>();
      actions.firstPinStarted = Completer<void>();
      submission = submit();
      await actions.firstPinStarted!.future.timeout(timeout);
    });
    await tester.pump();
    expect(actions.pins, 1);
    expect(button(tester, '正在处理…').onPressed, isNull);
    expect(button(tester, '换一张图片').onPressed, isNull);
    await tester.runAsync(() => submit().timeout(timeout));
    expect(actions.pins, 1);
    final context = tester.element(find.byType(LauncherShortcutScreen));
    expect(await Navigator.of(context).maybePop(), isTrue);
    await tester.pump();
    expect(find.byType(LauncherShortcutScreen), findsOneWidget);
    await tester.runAsync(() async {
      actions.pending!.complete(LauncherShortcutResult.requested);
      await submission.timeout(timeout);
    });
    await tester.pumpAndSettle();
    expect(button(tester, '应用到桌面').onPressed, isNotNull);
  });

  testWidgets('partial update truthfully reports rejected current-home pin',
      (tester) async {
    actions.result = LauncherShortcutResult.updatedOnly;
    await open(tester, narrow: true);
    await invoke(tester, '从相册选择图片');
    await invoke(tester, '应用到桌面');
    expect(find.textContaining('已有快捷方式的更新已提交').hitTestable(), findsOneWidget);
    expect(find.textContaining('但当前桌面未接受添加请求'), findsOneWidget);
    expect(find.textContaining('已请求添加。'), findsNothing);
    expect(find.textContaining('已添加到桌面'), findsNothing);
    expect(button(tester, '应用到桌面').onPressed, isNotNull);
    expect(actions.pins, 1);
  });

  testWidgets(
      'four accessible crop actions are exposed and alter exported pixels',
      (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final source = img.Image(width: 64, height: 64);
      for (var y = 0; y < 64; y++) {
        for (var x = 0; x < 64; x++) {
          source.setPixelRgb(x, y, x * 4, y * 4, 100);
        }
      }
      actions.image = img.encodePng(source);
      await open(tester);
      await invoke(tester, '从相册选择图片');
      tester.widget<Slider>(find.byType(Slider)).onChanged!(2);
      await tester.pump();
      await invoke(tester, '应用到桌面');
      final original = img.decodePng(actions.submitted!)!.getPixel(256, 256);
      for (final direction in ['左', '右', '上', '下']) {
        await tester.ensureVisible(find.byTooltip('重置取景'));
        await tester.tap(find.byTooltip('重置取景'));
        await tester.pump();
        tester.widget<Slider>(find.byType(Slider)).onChanged!(2);
        await tester.pump();
        final preview = find.byKey(const ValueKey('shortcut-preview'));
        await tester.ensureVisible(preview);
        await tester.pump();
        final node = tester.getSemantics(preview);
        final ids = node.getSemanticsData().customSemanticsActionIds!;
        final labels = {
          for (final id in ids) CustomSemanticsAction.getAction(id)!.label: id
        };
        expect(labels.keys,
            unorderedEquals(['取景向左移动', '取景向右移动', '取景向上移动', '取景向下移动']));
        node.owner!.performAction(node.id, ui.SemanticsAction.customAction,
            labels['取景向${direction}移动']);
        await tester.pump();
        await invoke(tester, '应用到桌面');
        final moved = img.decodePng(actions.submitted!)!.getPixel(256, 256);
        switch (direction) {
          case '左':
            expect(moved.r, lessThan(original.r));
            expect(moved.g, closeTo(original.g, 1));
          case '右':
            expect(moved.r, greaterThan(original.r));
            expect(moved.g, closeTo(original.g, 1));
          case '上':
            expect(moved.g, lessThan(original.g));
            expect(moved.r, closeTo(original.r, 1));
          case '下':
            expect(moved.g, greaterThan(original.g));
            expect(moved.r, closeTo(original.r, 1));
        }
      }
      expect(actions.pins, 5);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('status error retries and narrow large text remains usable',
      (tester) async {
    actions.statusError = PlatformException(code: 'status');
    await open(tester, narrow: true);
    expect(find.textContaining('暂时无法读取'), findsOneWidget);
    actions.statusError = null;
    await invoke(tester, '重试');
    await invoke(tester, '从相册选择图片');
    await invoke(tester, '应用到桌面');
    expect(tester.takeException(), isNull);
    expect(find.textContaining('已请求添加。').hitTestable(), findsOneWidget);
  });

  testWidgets('settings opens shortcut page without changing ledger data',
      (tester) async {
    const channel = MethodChannel('app.recorder/shortcut');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        channel, (_) async => {'supported': false});
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = MemoryLedgerStore(oneAccount);
    final controller = LedgerController(store);
    await controller.load();
    final original = controller.data;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SettingsScreen(controller: controller))));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('自定义桌面图标'), 250);
    await tester.tap(find.text('自定义桌面图标'));
    await tester.pumpAndSettle();
    expect(find.byType(LauncherShortcutScreen), findsOneWidget);
    // The real channel adapter renders the launcher's unsupported status.
    expect(find.textContaining('当前设备暂不支持'), findsOneWidget);
    expect(controller.data, same(original));
    expect(store.saveCalls, 0);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
