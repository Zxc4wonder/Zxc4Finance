import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'app.dart';
import 'appearance.dart';
import 'brand.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['$appName · Third-party notices'],
      await rootBundle.loadString('docs/THIRD_PARTY.md'),
    );
    yield LicenseEntryWithLineBreaks(
      ['Noto Sans SC'],
      await rootBundle.loadString('assets/export_fonts/OFL.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['Noto Emoji'],
      await rootBundle.loadString('assets/export_fonts/OFL-NotoEmoji.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['Manrope'],
      await rootBundle.loadString('assets/ui_fonts/OFL-Manrope.txt'),
    );
  });
  final appearance = await loadRecorderAppearance();
  runApp(RecorderApp(
      initialPalette: appearance.palette, initialMode: appearance.mode));
}
