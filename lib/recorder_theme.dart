import 'package:flutter/material.dart';
import 'appearance.dart';

ThemeData recorderTheme(RecorderPalette palette, Brightness brightness) {
  final tokens = palette.tokens(brightness);
  final scheme = tokens.scheme;
  const radius = RecorderLayout.radius;
  const shape = RoundedRectangleBorder(borderRadius: radius);
  const figures = [FontFeature.tabularFigures()];
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final type = base.textTheme
      .copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(
            fontSize: 40,
            height: 1.15,
            letterSpacing: -1,
            fontWeight: FontWeight.w500,
            fontFeatures: figures),
        titleLarge: base.textTheme.titleLarge?.copyWith(
            fontSize: 26,
            height: 1.25,
            letterSpacing: -.45,
            fontWeight: FontWeight.w600),
        titleMedium: base.textTheme.titleMedium
            ?.copyWith(fontSize: 18, height: 1.4, fontWeight: FontWeight.w500),
        titleSmall: base.textTheme.titleSmall
            ?.copyWith(fontSize: 15, height: 1.4, fontWeight: FontWeight.w400),
        bodyLarge: base.textTheme.bodyLarge
            ?.copyWith(fontSize: 16, height: 1.5, fontWeight: FontWeight.w400),
        bodyMedium: base.textTheme.bodyMedium
            ?.copyWith(fontSize: 14, height: 1.5, fontWeight: FontWeight.w400),
        bodySmall: base.textTheme.bodySmall
            ?.copyWith(fontSize: 13, height: 1.4, color: tokens.muted),
      )
      .apply(bodyColor: tokens.ink, displayColor: tokens.ink);
  final navigationText = WidgetStateProperty.resolveWith<TextStyle>((states) {
    final selected = states.contains(WidgetState.selected);
    return TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
        color: selected ? scheme.primary : tokens.muted);
  });
  WidgetStateProperty<Color?> overlay(Color color) =>
      WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.disabled)) return null;
        if (s.contains(WidgetState.pressed) || s.contains(WidgetState.focused))
          return color.withValues(alpha: .12);
        if (s.contains(WidgetState.hovered))
          return color.withValues(alpha: .07);
        return null;
      });
  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: color, width: width));
  const button = ButtonStyle(
    shape: WidgetStatePropertyAll(shape),
    minimumSize: WidgetStatePropertyAll(Size.square(RecorderLayout.control)),
  );
  final quietButton = button.copyWith(overlayColor: overlay(scheme.primary));
  return base.copyWith(
    extensions: [tokens],
    textTheme: type,
    scaffoldBackgroundColor: tokens.background,
    canvasColor: tokens.background,
    cardColor: tokens.surface,
    dividerColor: tokens.line,
    hoverColor: scheme.primary.withValues(alpha: .07),
    focusColor: scheme.primary.withValues(alpha: .12),
    highlightColor: scheme.primary.withValues(alpha: .12),
    disabledColor: tokens.ink.withValues(alpha: .38),
    appBarTheme: AppBarTheme(
      backgroundColor: tokens.background,
      foregroundColor: tokens.ink,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: RecorderLayout.edge,
      titleTextStyle: type.titleLarge,
    ),
    navigationBarTheme: NavigationBarThemeData(
        height: 56,
        backgroundColor: tokens.surface,
        elevation: 0,
        indicatorShape: shape,
        indicatorColor: Colors.transparent,
        overlayColor: overlay(scheme.primary),
        labelTextStyle: navigationText,
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            size: RecorderLayout.icon,
            color: s.contains(WidgetState.selected)
                ? scheme.primary
                : tokens.muted)),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow),
    navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.surface,
        indicatorShape: shape,
        indicatorColor: tokens.tint,
        selectedIconTheme: IconThemeData(color: scheme.primary),
        selectedLabelTextStyle: navigationText.resolve({WidgetState.selected}),
        unselectedLabelTextStyle: navigationText.resolve({})),
    dividerTheme: DividerThemeData(thickness: 1, space: 1, color: tokens.line),
    cardTheme: CardThemeData(elevation: 0, color: tokens.surface, shape: shape),
    dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: tokens.surface,
        shape: shape,
        titleTextStyle: type.titleMedium,
        contentTextStyle: type.bodyMedium),
    bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surface,
        elevation: 0,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(10)))),
    popupMenuTheme:
        PopupMenuThemeData(color: tokens.surface, shape: shape, elevation: 1),
    chipTheme:
        base.chipTheme.copyWith(shape: shape, selectedColor: tokens.tint),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: shape,
        elevation: 0,
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surface,
      border: inputBorder(tokens.line),
      enabledBorder: inputBorder(tokens.line),
      focusedBorder: inputBorder(scheme.primary, 2),
      errorBorder: inputBorder(scheme.error),
      focusedErrorBorder: inputBorder(scheme.error, 2),
      disabledBorder: inputBorder(tokens.line),
      hintStyle: TextStyle(color: tokens.muted),
      contentPadding: const EdgeInsets.all(16),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(style: quietButton),
    textButtonTheme: TextButtonThemeData(style: quietButton),
    iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
            minimumSize: const Size.square(RecorderLayout.control))),
    segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
            shape: shape,
            selectedBackgroundColor: tokens.tint,
            selectedForegroundColor: tokens.ink)),
    listTileTheme: ListTileThemeData(
        iconColor: tokens.muted,
        textColor: tokens.ink,
        titleTextStyle: type.bodyLarge,
        subtitleTextStyle: type.bodySmall?.copyWith(color: tokens.muted),
        minTileHeight: RecorderLayout.row),
    visualDensity: VisualDensity.standard,
  );
}
