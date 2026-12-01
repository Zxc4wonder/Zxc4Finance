import 'package:flutter/material.dart';

import '../appearance.dart';

class AppearanceSettings extends StatefulWidget {
  const AppearanceSettings({super.key});

  @override
  State<AppearanceSettings> createState() => _AppearanceSettingsState();
}

class _AppearanceSettingsState extends State<AppearanceSettings> {
  bool saving = false;
  (RecorderPalette, ThemeMode)? failed;

  Future<void> change(RecorderPalette palette, ThemeMode mode) async {
    final settings = RecorderAppearance.maybeOf(context)!;
    if (saving || (settings.palette == palette && settings.mode == mode))
      return;
    setState(() {
      saving = true;
      failed = null;
    });
    try {
      await settings.onChange(palette, mode);
    } catch (_) {
      if (mounted) setState(() => failed = (palette, mode));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = RecorderAppearance.maybeOf(context)!;
    final theme = Theme.of(context);
    final brightness = switch (settings.mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    final defaults = settings.palette == defaultAppearance.palette &&
        settings.mode == defaultAppearance.mode;
    final attempt = failed;
    return Scaffold(
      appBar: AppBar(title: const Text('外观')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 740),
            child: ListView(
              padding: RecorderLayout.formPage,
              children: [
                Semantics(
                    header: true,
                    child: Text('主题', style: theme.textTheme.titleMedium)),
                const SizedBox(height: 14),
                LayoutBuilder(builder: (context, constraints) {
                  final largeType =
                      MediaQuery.textScalerOf(context).scale(14) > 20;
                  final columns =
                      !largeType && constraints.maxWidth >= 300 ? 2 : 1;
                  const gap = 12.0;
                  final width =
                      (constraints.maxWidth - gap * (columns - 1)) / columns;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final palette in RecorderPalette.values)
                        SizedBox(
                            width: width,
                            child: _PalettePreview(
                              palette: palette,
                              brightness: brightness,
                              selected: palette == settings.palette,
                              onTap: saving
                                  ? null
                                  : () => change(palette, settings.mode),
                            )),
                    ],
                  );
                }),
                const SizedBox(height: 28),
                Semantics(
                    header: true,
                    child: Text('显示模式', style: theme.textTheme.titleMedium)),
                const SizedBox(height: 12),
                LayoutBuilder(builder: (context, constraints) {
                  final vertical = constraints.maxWidth < 300 ||
                      MediaQuery.textScalerOf(context).scale(14) > 18;
                  return SegmentedButton<ThemeMode>(
                    direction: vertical ? Axis.vertical : Axis.horizontal,
                    segments: const [
                      ButtonSegment(
                          value: ThemeMode.system, label: Text('跟随系统')),
                      ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
                      ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
                    ],
                    selected: {settings.mode},
                    onSelectionChanged: saving
                        ? null
                        : (modes) => change(settings.palette, modes.single),
                  );
                }),
                const SizedBox(height: 20),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: saving || defaults
                        ? null
                        : () => change(
                            defaultAppearance.palette, defaultAppearance.mode),
                    icon: const Icon(Icons.restart_alt, size: 19),
                    label: const Text('恢复默认'),
                  ),
                ),
                if (attempt != null)
                  Row(children: [
                    Expanded(
                        child: Semantics(
                            liveRegion: true,
                            child: Text(
                              '外观未保存',
                              style: TextStyle(color: theme.colorScheme.error),
                            ))),
                    TextButton(
                        onPressed: saving
                            ? null
                            : () => change(attempt.$1, attempt.$2),
                        child: const Text('重试')),
                  ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PalettePreview extends StatelessWidget {
  const _PalettePreview({
    required this.palette,
    required this.brightness,
    required this.selected,
    required this.onTap,
  });

  final RecorderPalette palette;
  final Brightness brightness;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = palette.scheme(brightness);
    final theme = Theme.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(
        color: selected
            ? theme.colorScheme.primary
            : theme.colorScheme.outlineVariant,
        width: selected ? 2 : 1,
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: palette.label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: ExcludeSemantics(
                  child: SizedBox(
                    height: 78,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(children: [
                              Expanded(
                                  child: Text('净资产',
                                      textScaler: TextScaler.noScaling,
                                      style: TextStyle(
                                          fontSize: 9,
                                          color: scheme.onSurfaceVariant))),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                    color: scheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(4)),
                                child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 5),
                                    child: Icon(
                                        Icons.account_balance_wallet_outlined,
                                        size: 10,
                                        color: scheme.primary)),
                              ),
                            ]),
                            Text('¥ 8,640',
                                textScaler: TextScaler.noScaling,
                                style: TextStyle(
                                    fontSize: 15,
                                    height: 1.1,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface)),
                            const SizedBox(height: 5),
                            Expanded(
                                child:
                                    CustomPaint(painter: _MiniTrend(scheme))),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                        child: Text(palette.label,
                            style: theme.textTheme.titleSmall
                                ?.copyWith(color: scheme.onSurface))),
                    const SizedBox(width: 4),
                    Icon(selected ? Icons.check_circle : Icons.circle_outlined,
                        size: 18,
                        color: selected ? scheme.primary : scheme.outline),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniTrend extends CustomPainter {
  const _MiniTrend(this.scheme);
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(1, h * .55)
      ..lineTo(w * .18, h * .43)
      ..lineTo(w * .34, h * .49)
      ..lineTo(w * .52, h * .25)
      ..lineTo(w * .7, h * .33)
      ..lineTo(w - 1, h * .08);
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeJoin = StrokeJoin.round
          ..color = scheme.primary);
    final row = Paint()
      ..color = scheme.outlineVariant
      ..strokeWidth = 2;
    canvas.drawLine(Offset(0, h * .84), Offset(w * .4, h * .84), row);
    canvas.drawLine(Offset(w * .72, h * .84), Offset(w, h * .84), row);
  }

  @override
  bool shouldRepaint(_MiniTrend old) => scheme != old.scheme;
}
