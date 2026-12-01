import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class LauncherShortcutStatus {
  const LauncherShortcutStatus({required this.supported});
  final bool supported;
}

enum LauncherShortcutResult { requested, updated, updatedOnly, unsupported }

/// This is a launcher-owned shortcut, never a ledger record or photo attachment.
class LauncherShortcutActions {
  static const _channel = MethodChannel('app.recorder/shortcut');

  Future<LauncherShortcutStatus> status() async {
    if (kIsWeb) return const LauncherShortcutStatus(supported: false);
    try {
      final value =
          await _channel.invokeMapMethod<String, dynamic>('getStatus');
      return LauncherShortcutStatus(
        supported: value?['supported'] == true,
      );
    } on MissingPluginException {
      return const LauncherShortcutStatus(supported: false);
    }
  }

  // Android returns a bounded, oriented preview without EXIF.
  Future<Uint8List?> pickImage() =>
      _channel.invokeMethod<Uint8List>('pickImage');

  Future<LauncherShortcutResult> pin(Uint8List png) async {
    final value =
        await _channel.invokeMethod<String>('pinIcon', {'bytes': png});
    return switch (value) {
      'requested' => LauncherShortcutResult.requested,
      'updated' => LauncherShortcutResult.updated,
      'updatedOnly' => LauncherShortcutResult.updatedOnly,
      'unsupported' => LauncherShortcutResult.unsupported,
      _ => throw const FormatException('桌面没有返回有效结果，请稍后重试。'),
    };
  }
}

/// A square crop wholly inside the source, shared by preview and final output.
ui.Rect shortcutCropRect(ui.Size size, double zoom, ui.Offset center) {
  final side = math.min(size.width, size.height) / zoom.clamp(1.0, 4.0);
  final x = (center.dx * size.width).clamp(side / 2, size.width - side / 2);
  final y = (center.dy * size.height).clamp(side / 2, size.height - side / 2);
  return ui.Rect.fromCenter(center: ui.Offset(x, y), width: side, height: side);
}

Future<Uint8List> renderShortcutIcon(ui.Image image, ui.Rect crop) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
  canvas.drawImageRect(image, crop, const ui.Rect.fromLTWH(0, 0, 512, 512),
      ui.Paint()..filterQuality = ui.FilterQuality.high);
  final picture = recorder.endRecording();
  ui.Image? icon;
  try {
    icon = await picture.toImage(512, 512);
    final bytes = await icon.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw const FormatException('无法生成图标，请重新选择图片。');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    icon?.dispose();
    picture.dispose();
  }
}
