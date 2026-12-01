import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxc4finance/launcher_shortcut.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.recorder/shortcut');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final actions = LauncherShortcutActions();
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('status reads launcher support without assuming an existing home entry',
      () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getStatus');
      return {'supported': true};
    });
    final status = await actions.status();
    expect(status.supported, isTrue);
    messenger.setMockMethodCallHandler(channel, (_) async => <String, bool>{});
    expect((await actions.status()).supported, isFalse);
    messenger.setMockMethodCallHandler(channel, null);
    expect((await actions.status()).supported, isFalse);
  });

  test('picker uses dedicated channel and treats cancellation as no image',
      () async {
    final png = Uint8List.fromList([1, 2, 3]);
    var cancelled = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickImage');
      return cancelled ? null : png;
    });
    expect(await actions.pickImage(), png);
    cancelled = true;
    expect(await actions.pickImage(), isNull);
  });

  test('pin preserves requested versus updated and rejects unknown results',
      () async {
    final png = Uint8List.fromList([1, 2, 3]);
    for (final result in LauncherShortcutResult.values) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pinIcon');
        expect(call.arguments, {'bytes': png});
        return result.name;
      });
      expect(await actions.pin(png), result);
    }
    messenger.setMockMethodCallHandler(channel, (_) async => 'success');
    await expectLater(actions.pin(png), throwsFormatException);
  });

  test('platform failures propagate for recoverable UI feedback', () async {
    messenger.setMockMethodCallHandler(channel,
        (_) async => throw PlatformException(code: 'busy', message: '请稍后重试'));
    await expectLater(actions.status(), throwsA(isA<PlatformException>()));
    await expectLater(actions.pickImage(), throwsA(isA<PlatformException>()));
    await expectLater(
        actions.pin(Uint8List(0)), throwsA(isA<PlatformException>()));
  });

  test('portrait and landscape crops remain square and inside source bounds',
      () {
    expect(
        shortcutCropRect(const ui.Size(100, 200), 1, const ui.Offset(.5, .5)),
        const ui.Rect.fromLTWH(0, 50, 100, 100));
    expect(
        shortcutCropRect(const ui.Size(200, 100), 1, const ui.Offset(.5, .5)),
        const ui.Rect.fromLTWH(50, 0, 100, 100));
    for (final size in [const ui.Size(100, 200), const ui.Size(200, 100)]) {
      for (final zoom in [.1, 1.0, 2.0, 4.0, 20.0]) {
        for (final center in [
          const ui.Offset(-20, -20),
          const ui.Offset(.5, .5),
          const ui.Offset(20, 20)
        ]) {
          final crop = shortcutCropRect(size, zoom, center);
          expect(crop.width, crop.height);
          expect(crop.left, greaterThanOrEqualTo(0));
          expect(crop.top, greaterThanOrEqualTo(0));
          expect(crop.right, lessThanOrEqualTo(size.width));
          expect(crop.bottom, lessThanOrEqualTo(size.height));
          expect(crop.width, inInclusiveRange(25, 100));
        }
      }
    }
  });

  testWidgets('rendered PNG is 512 square and uses the selected source crop',
      (tester) async {
    await tester.runAsync(() async {
      final source = img.Image(width: 64, height: 32, numChannels: 4);
      img.fillRect(source,
          x1: 0, y1: 0, x2: 31, y2: 31, color: img.ColorRgba8(255, 0, 0, 255));
      img.fillRect(source,
          x1: 32, y1: 0, x2: 63, y2: 31, color: img.ColorRgba8(0, 255, 0, 255));
      final codec = await ui.instantiateImageCodec(img.encodePng(source));
      final image = (await codec.getNextFrame()).image;
      try {
        final crop =
            shortcutCropRect(const ui.Size(64, 32), 1, const ui.Offset(1, .5));
        final output = img.decodePng(await renderShortcutIcon(image, crop))!;
        expect((output.width, output.height), (512, 512));
        for (final x in [10, 256, 500]) {
          final pixel = output.getPixel(x, 256);
          expect(pixel.r, 0);
          expect(pixel.g, 255);
          expect(pixel.b, 0);
          expect(pixel.a, 255);
        }
      } finally {
        image.dispose();
        codec.dispose();
      }
    });
  });

  testWidgets('transparent input uses the same white background as preview',
      (tester) async {
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(
          img.encodePng(img.Image(width: 16, height: 16, numChannels: 4)));
      final image = (await codec.getNextFrame()).image;
      try {
        final output = img.decodePng(await renderShortcutIcon(
            image, const ui.Rect.fromLTWH(0, 0, 16, 16)))!;
        final pixel = output.getPixel(256, 256);
        expect([pixel.r, pixel.g, pixel.b, pixel.a], [255, 255, 255, 255]);
      } finally {
        image.dispose();
        codec.dispose();
      }
    });
  });
}
