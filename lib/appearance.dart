import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract final class RecorderLayout {
  static const double gap = 8;
  static const double edge = 24;
  static const double sectionGap = 32;
  static const double headingGap = 16;
  static const double cardInset = 20;
  static const double row = 60;
  static const double detailRow = 72;
  static const double control = 48;
  static const double icon = 20;
  static const double bottomInset = 32;
  static const double trendHeight = 116;
  static const double pageWidth = 760;
  static const radius = BorderRadius.all(Radius.circular(8));
  static const page = EdgeInsets.fromLTRB(edge, headingGap, edge, bottomInset);
  static const formPage =
      EdgeInsets.fromLTRB(edge, cardInset, edge, bottomInset);
}

/// Canvas, paper, quiet highlight, action ink, text, secondary text and rule.
typedef _Tones = ({
  int canvas,
  int paper,
  int tint,
  int accent,
  int ink,
  int muted,
  int line,
});

enum RecorderPalette {
  mist('雾蓝', Color(0xFF3978D5), (
    canvas: 0xFFF5F5F7,
    paper: 0xFFFFFFFF,
    tint: 0xFFE9EDF3,
    accent: 0xFF3069B9,
    ink: 0xFF202124,
    muted: 0xFF565E6A,
    line: 0xFFD5DAE1
  ), (
    canvas: 0xFF16191E,
    paper: 0xFF20242A,
    tint: 0xFF283442,
    accent: 0xFF9BBFFF,
    ink: 0xFFE8ECF2,
    muted: 0xFFB2BBC8,
    line: 0xFF3E4754
  )),
  mauve('藕紫', Color(0xFF897483), (
    canvas: 0xFFF7F5F6,
    paper: 0xFFFFFFFF,
    tint: 0xFFEAE4E8,
    accent: 0xFF76606F,
    ink: 0xFF29252A,
    muted: 0xFF655A62,
    line: 0xFFDBD4D9
  ), (
    canvas: 0xFF201C20,
    paper: 0xFF2A252A,
    tint: 0xFF393039,
    accent: 0xFFCFB1C4,
    ink: 0xFFF1E9EE,
    muted: 0xFFC4B5BF,
    line: 0xFF4D424B
  )),
  forest('森林', Color(0xFF42745F), (
    canvas: 0xFFF5F7F4,
    paper: 0xFFFFFFFF,
    tint: 0xFFE4EBE5,
    accent: 0xFF3F705B,
    ink: 0xFF232C27,
    muted: 0xFF526158,
    line: 0xFFD3DBD4
  ), (
    canvas: 0xFF181E1B,
    paper: 0xFF222A25,
    tint: 0xFF2B3B31,
    accent: 0xFFA0CCB0,
    ink: 0xFFE8EFE9,
    muted: 0xFFB1C0B5,
    line: 0xFF404F44
  )),
  graphite('石墨', Color(0xFF555961), (
    canvas: 0xFFF4F4F5,
    paper: 0xFFFFFFFF,
    tint: 0xFFE5E5E7,
    accent: 0xFF555961,
    ink: 0xFF202124,
    muted: 0xFF595C62,
    line: 0xFFD6D6D9
  ), (
    canvas: 0xFF1A1B1D,
    paper: 0xFF252629,
    tint: 0xFF323437,
    accent: 0xFFBFC3CC,
    ink: 0xFFECEDEF,
    muted: 0xFFB9BBC0,
    line: 0xFF47494D
  ));

  const RecorderPalette(this.label, this.swatch, this._light, this._dark);
  final String label;
  final Color swatch;
  final _Tones _light, _dark;

  FinanceTokens tokens(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final t = dark ? _dark : _light;
    final ink = Color(t.ink), muted = Color(t.muted), tint = Color(t.tint);
    final surface = Color(t.paper), accent = Color(t.accent);
    final base =
        ColorScheme.fromSeed(seedColor: swatch, brightness: brightness);
    final scheme = base.copyWith(
      primary: accent,
      onPrimary: dark ? Color(t.canvas) : Colors.white,
      primaryContainer: tint,
      onPrimaryContainer: ink,
      secondary: muted,
      onSecondary: surface,
      secondaryContainer: tint,
      onSecondaryContainer: ink,
      tertiaryContainer: tint,
      onTertiaryContainer: ink,
      surface: surface,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainerLowest: Color(t.canvas),
      surfaceContainerLow: surface,
      surfaceContainer: Color.lerp(surface, tint, .5),
      surfaceContainerHigh: tint,
      surfaceContainerHighest: Color.lerp(tint, Color(t.line), .5),
      surfaceTint: Colors.transparent,
      outline: muted,
      outlineVariant: Color(t.line),
      error: dark ? const Color(0xFFFFACA7) : const Color(0xFF9B3635),
    );
    return FinanceTokens.fromScheme(scheme);
  }

  ColorScheme scheme(Brightness brightness) => tokens(brightness).scheme;
}

class FinanceTokens extends ThemeExtension<FinanceTokens> {
  const FinanceTokens(
      this.scheme, this.positive, this.negative, this.warning, this.categories);

  factory FinanceTokens.fromScheme(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    return FinanceTokens(
      scheme,
      dark ? const Color(0xFF93D3AB) : const Color(0xFF286649),
      dark ? const Color(0xFFECA8A0) : const Color(0xFFA14942),
      dark ? const Color(0xFFE8C27E) : const Color(0xFF785716),
      dark
          ? const [
              Color(0xFF99B9CD),
              Color(0xFFA1C2A8),
              Color(0xFFD4BB8C),
              Color(0xFFC0ABCD),
              Color(0xFFB6BABD),
              Color(0xFFCFAD9D)
            ]
          : const [
              Color(0xFF647F95),
              Color(0xFF648773),
              Color(0xFF9A8053),
              Color(0xFF8E7B9D),
              Color(0xFF7D8084),
              Color(0xFF997767)
            ],
    );
  }

  final ColorScheme scheme;
  final Color positive, negative, warning;
  final List<Color> categories;
  Color get background => scheme.surfaceContainerLowest;
  Color get surface => scheme.surface;
  Color get tint => scheme.secondaryContainer;
  Color get line => scheme.outlineVariant;
  Color get ink => scheme.onSurface;
  Color get muted => scheme.onSurfaceVariant;
  Color get neutral => ink;

  @override
  FinanceTokens copyWith(
          {ColorScheme? scheme,
          Color? positive,
          Color? negative,
          Color? warning,
          List<Color>? categories}) =>
      FinanceTokens(
          scheme ?? this.scheme,
          positive ?? this.positive,
          negative ?? this.negative,
          warning ?? this.warning,
          categories ?? this.categories);

  @override
  FinanceTokens lerp(covariant FinanceTokens? other, double t) {
    if (other == null) return this;
    return FinanceTokens(
        ColorScheme.lerp(scheme, other.scheme, t),
        Color.lerp(positive, other.positive, t)!,
        Color.lerp(negative, other.negative, t)!,
        Color.lerp(warning, other.warning, t)!,
        List.generate(categories.length,
            (i) => Color.lerp(categories[i], other.categories[i], t)!));
  }
}

FinanceTokens financeTokens(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<FinanceTokens>() ??
      FinanceTokens.fromScheme(theme.colorScheme);
}

typedef AppearanceChoice = ({RecorderPalette palette, ThemeMode mode});
const defaultPalette = RecorderPalette.mauve;
const defaultAppearance = (palette: defaultPalette, mode: ThemeMode.system);
const _appearanceChannel = MethodChannel('app.recorder/app');

Future<AppearanceChoice> loadRecorderAppearance() async {
  try {
    final settings = await _appearanceChannel
        .invokeMapMethod<String, String?>('getAppearance');
    final name = settings?['palette'];
    return (
      palette: name == 'sage'
          ? RecorderPalette.forest
          : RecorderPalette.values.asNameMap()[name] ??
              defaultAppearance.palette,
      mode: ThemeMode.values.asNameMap()[settings?['mode']] ??
          defaultAppearance.mode,
    );
  } on MissingPluginException {
    return defaultAppearance;
  } on PlatformException {
    return defaultAppearance;
  }
}

Future<void> saveRecorderAppearance(AppearanceChoice choice) async {
  try {
    await _appearanceChannel.invokeMethod<void>('setAppearance',
        {'palette': choice.palette.name, 'mode': choice.mode.name});
  } on PlatformException {
    throw StateError('外观未保存，请重试。');
  } on MissingPluginException {
    throw StateError('当前设备无法保存外观。');
  }
}

class RecorderAppearance extends InheritedWidget {
  const RecorderAppearance({
    super.key,
    required this.palette,
    required this.mode,
    required this.onChange,
    required super.child,
  });
  final RecorderPalette palette;
  final ThemeMode mode;
  final Future<void> Function(RecorderPalette, ThemeMode) onChange;
  static RecorderAppearance? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecorderAppearance>();
  @override
  bool updateShouldNotify(RecorderAppearance oldWidget) =>
      palette != oldWidget.palette || mode != oldWidget.mode;
}
