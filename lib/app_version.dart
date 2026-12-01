import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Read the installed package, including versions overridden at build time.
/// Unsupported preview/test hosts omit the version instead of inventing one.
Future<String?> loadAppVersion() async {
  if (kIsWeb) return null;
  try {
    final value = await const MethodChannel('app.recorder/app')
        .invokeMethod<String>('getVersion');
    final version = value?.trim();
    return version == null || version.isEmpty ? null : version;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
