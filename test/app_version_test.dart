import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/app_version.dart';
import 'package:zxc4finance/controller.dart';
import 'package:zxc4finance/screens/settings.dart';
import 'app_flow_test.dart' show MemoryLedgerStore;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.recorder/app');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('installed version is requested without a hardcoded release fallback',
      () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getVersion');
      return ' 9.8.7 ';
    });
    expect(await loadAppVersion(), '9.8.7');
  });

  test('unavailable or empty version stays unknown', () async {
    expect(await loadAppVersion(), isNull);
    messenger.setMockMethodCallHandler(channel, (_) async => '');
    expect(await loadAppVersion(), isNull);
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'version'));
    expect(await loadAppVersion(), isNull);
  });

  testWidgets('settings and licenses use the same installed version',
      (t) async {
    messenger.setMockMethodCallHandler(channel, (_) async => '9.8.7');
    final controller = LedgerController(MemoryLedgerStore())..loading = false;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: SettingsScreen(controller: controller))));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.textContaining('Meconomics 9.8.7'), 300);
    expect(find.textContaining('Meconomics 0.2.0'), findsNothing);
    await t.tap(find.textContaining('Meconomics 9.8.7'));
    await t.pumpAndSettle();
    expect(find.text('Zxc4 · The economics of being you.'), findsOneWidget);
    expect(find.text('9.8.7'), findsOneWidget);
    Navigator.of(t.element(find.byType(AboutDialog))).pop();
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('开源组件许可'), 200);
    await t.pumpAndSettle();
    await t.tap(find.text('开源组件许可'));
    await t.pumpAndSettle();
    expect(find.text('9.8.7'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
