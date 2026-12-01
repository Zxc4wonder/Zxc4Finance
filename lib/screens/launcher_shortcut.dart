import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../brand.dart';
import '../launcher_shortcut.dart';
import '../ui.dart';

class LauncherShortcutScreen extends StatefulWidget {
  const LauncherShortcutScreen({super.key, this.actions});
  final LauncherShortcutActions? actions;

  @override
  State<LauncherShortcutScreen> createState() => _LauncherShortcutScreenState();
}

class _LauncherShortcutScreenState extends State<LauncherShortcutScreen>
    with WidgetsBindingObserver {
  late final actions = widget.actions ?? LauncherShortcutActions();
  LauncherShortcutStatus? status;
  String? statusError;
  String? feedback;
  bool busy = false;
  ui.Image? image;
  Offset center = const Offset(.5, .5);
  double zoom = 1, gestureZoom = 1;
  int statusRequest = 0;
  final scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refreshStatus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    scroll.dispose();
    image?.dispose();
    super.dispose();
  }

  Future<void> refreshStatus() async {
    final request = ++statusRequest;
    try {
      final value = await actions.status();
      if (!mounted || request != statusRequest) return;
      setState(() {
        status = value;
        statusError = null;
      });
    } catch (_) {
      if (!mounted || request != statusRequest) return;
      setState(() => statusError = '暂时无法读取桌面支持情况，请重试。');
    }
  }

  Future<void> pickImage() async {
    if (busy) return;
    setState(() => busy = true);
    ui.Codec? codec;
    ui.Image? picked;
    try {
      final bytes = await actions.pickImage();
      if (bytes == null || !mounted) return;
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        throw const FormatException('图片预览无效，请换一张图片。');
      }
      codec = await ui.instantiateImageCodec(bytes);
      picked = (await codec.getNextFrame()).image;
      if (!mounted) return;
      final old = image;
      setState(() {
        image = picked;
        picked = null;
        center = const Offset(.5, .5);
        zoom = 1;
        feedback = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
    } catch (e) {
      if (mounted) reportError(e);
    } finally {
      picked?.dispose();
      codec?.dispose();
      if (mounted) setState(() => busy = false);
    }
  }

  Rect get crop => shortcutCropRect(
      Size(image!.width.toDouble(), image!.height.toDouble()), zoom, center);

  void reportError(Object error) => showError(context,
      error is PlatformException ? error.message ?? '操作失败，请重试。' : error);

  void moveCrop(double nextZoom, Offset delta, double extent) {
    final previous = crop;
    setState(() {
      zoom = nextZoom.clamp(1.0, 4.0);
      center = Offset(
        (previous.center.dx - delta.dx * previous.width / extent) /
            image!.width,
        (previous.center.dy - delta.dy * previous.height / extent) /
            image!.height,
      );
      final constrained = crop.center;
      center =
          Offset(constrained.dx / image!.width, constrained.dy / image!.height);
      feedback = null;
    });
  }

  Future<void> submit() async {
    if (busy || image == null) return;
    setState(() => busy = true);
    try {
      final bytes = await renderShortcutIcon(image!, crop);
      if (!mounted) return;
      final result = await actions.pin(bytes);
      if (!mounted) return;
      setState(() {
        feedback = switch (result) {
          LauncherShortcutResult.requested => '已请求添加。请在桌面的系统弹窗中确认；取消不会添加图标。',
          LauncherShortcutResult.updated =>
            '已提交图标更新。如果桌面弹出添加确认，请选择添加；已有入口的刷新可能稍有延迟。',
          LauncherShortcutResult.updatedOnly =>
            '已有快捷方式的更新已提交，但当前桌面未接受添加请求。若当前桌面没有入口，请稍后重试。',
          LauncherShortcutResult.unsupported =>
            '当前桌面不支持添加快捷方式。你仍可使用原图标打开 $appName。',
        };
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) {
          scroll.jumpTo(scroll.position.maxScrollExtent);
        }
      });
      await refreshStatus();
    } catch (e) {
      if (mounted) reportError(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final supported = status?.supported == true;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('自定义桌面图标')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
              children: [
                Text('用喜欢的图片打开 $appName', style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                const Text('添加一个桌面快捷方式，应用列表中的原 logo 继续保留。'),
                const SizedBox(height: 24),
                if (statusError != null) ...[
                  Text(statusError!),
                  TextButton(onPressed: refreshStatus, child: const Text('重试')),
                ] else if (status == null)
                  const Center(child: CircularProgressIndicator())
                else if (!supported)
                  const Text(
                      '需要 Android 8.0 或更新版本，并使用支持添加快捷方式的桌面。当前设备暂不支持，原图标仍可正常使用。')
                else ...[
                  if (image != null) ...[
                    LayoutBuilder(builder: (context, constraints) {
                      final extent = constraints.maxWidth.clamp(0.0, 280.0);
                      return Center(
                        child: Semantics(
                          key: const ValueKey('shortcut-preview'),
                          label: '图标取景预览，可拖动调整位置或双指缩放',
                          image: true,
                          customSemanticsActions: busy
                              ? null
                              : {
                                  const CustomSemanticsAction(label: '取景向左移动'):
                                      () => moveCrop(
                                          zoom, const Offset(.1, 0), 1),
                                  const CustomSemanticsAction(label: '取景向右移动'):
                                      () => moveCrop(
                                          zoom, const Offset(-.1, 0), 1),
                                  const CustomSemanticsAction(label: '取景向上移动'):
                                      () => moveCrop(
                                          zoom, const Offset(0, .1), 1),
                                  const CustomSemanticsAction(label: '取景向下移动'):
                                      () => moveCrop(
                                          zoom, const Offset(0, -.1), 1),
                                },
                          child: GestureDetector(
                            onScaleStart:
                                busy ? null : (_) => gestureZoom = zoom,
                            onScaleUpdate: busy
                                ? null
                                : (details) => moveCrop(
                                    gestureZoom * details.scale,
                                    details.focalPointDelta,
                                    extent),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(24),
                              child: CustomPaint(
                                key: const ValueKey('shortcut-crop'),
                                size: Size.square(extent),
                                painter: _IconCropPainter(image!, crop),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 12),
                    const Center(child: Text(appName)),
                    const SizedBox(height: 12),
                    const Text('拖动图片调整取景，双指或滑杆缩放。'),
                    Row(children: [
                      const Icon(Icons.zoom_out),
                      Expanded(
                        child: Slider(
                          value: zoom,
                          min: 1,
                          max: 4,
                          label: '${(zoom * 100).round()}%',
                          semanticFormatterCallback: (value) =>
                              '缩放 ${(value * 100).round()}%',
                          onChanged: busy
                              ? null
                              : (value) => moveCrop(value, Offset.zero, 1),
                        ),
                      ),
                      const Icon(Icons.zoom_in),
                      IconButton(
                        tooltip: '重置取景',
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  zoom = 1;
                                  center = const Offset(.5, .5);
                                  feedback = null;
                                }),
                        icon: const Icon(Icons.refresh),
                      ),
                    ]),
                    const SizedBox(height: 8),
                  ],
                  OutlinedButton.icon(
                    onPressed: busy ? null : pickImage,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: Text(image == null ? '从相册选择图片' : '换一张图片'),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '最终形状和角标由手机桌面决定。已有快捷方式会更新图标；尚未添加时会请求桌面确认。不需要时可在桌面长按移除快捷方式。',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
                if (feedback != null) ...[
                  const SizedBox(height: 20),
                  Semantics(liveRegion: true, child: Text(feedback!)),
                ],
              ],
            ),
          ),
        ),
        bottomNavigationBar: supported
            ? SafeArea(
                minimum: const EdgeInsets.fromLTRB(24, 12, 24, 16),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 472),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: busy || image == null || statusError != null
                            ? null
                            : submit,
                        icon: busy
                            ? const SizedBox.square(
                                dimension: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.add_to_home_screen),
                        label: Text(busy ? '正在处理…' : '应用到桌面'),
                      ),
                    ),
                  ),
                ),
              )
            : null,
      ),
    );
  }
}

class _IconCropPainter extends CustomPainter {
  const _IconCropPainter(this.image, this.crop);
  final ui.Image image;
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Colors.white, BlendMode.src);
    canvas.drawImageRect(image, crop, Offset.zero & size,
        Paint()..filterQuality = FilterQuality.high);
  }

  @override
  bool shouldRepaint(_IconCropPainter oldDelegate) =>
      image != oldDelegate.image || crop != oldDelegate.crop;
}
