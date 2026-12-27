import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class EditorStage extends StatefulWidget {
  const EditorStage({
    super.key,
    required this.canvas,
    required this.previewSize,
    required this.gridSpacing,
    required this.showGrid,
    required this.toolbar,
    required this.status,
    required this.child,
    this.onBackgroundContextMenu,
  });

  final Size canvas;
  final Size previewSize;
  final int gridSpacing;
  final bool showGrid;
  final Widget Function(double zoom, bool fit, ValueChanged<double?> setZoom)
  toolbar;
  final Widget Function(Offset? position, double zoom) status;
  final Widget child;
  final void Function(Offset position, Offset canvasPosition)?
  onBackgroundContextMenu;

  @override
  State<EditorStage> createState() => EditorStageState();
}

class EditorStageState extends State<EditorStage> {
  static const _rulerSize = 23.0;
  static const _canvasMargin = 24.0;
  final _horizontal = ScrollController();
  final _vertical = ScrollController();
  final _viewportKey = GlobalKey();
  final _canvasKey = GlobalKey();
  final _pointer = ValueNotifier<Offset?>(null);
  late final AppLifecycleListener _lifecycle;
  double? _zoom;
  Offset? _pendingScroll;
  bool _spaceHeld = false;
  ({int pointer, int button})? _pan;

  double get _scrollX => _horizontal.hasClients ? _horizontal.offset : 0;
  double get _scrollY => _vertical.hasClients ? _vertical.offset : 0;
  bool get pointerOnCanvas => _pointer.value != null;
  bool get handToolActive => _spaceHeld || _pan != null;

  Offset? get canvasPointer {
    final local = _pointer.value;
    final viewport = _viewportKey.currentContext?.findRenderObject();
    return local == null || viewport is! RenderBox
        ? null
        : canvasPointAt(viewport.localToGlobal(local));
  }

  Offset? canvasPointAt(Offset position) {
    final viewport = _viewportKey.currentContext?.findRenderObject();
    final canvas = _canvasKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox ||
        !viewport.hasSize ||
        !viewport.size.contains(viewport.globalToLocal(position)) ||
        canvas is! RenderBox ||
        !canvas.hasSize) {
      return null;
    }
    final local = canvas.globalToLocal(position);
    if (!canvas.size.contains(local)) return null;
    return Offset(
      local.dx * widget.canvas.width / canvas.size.width,
      local.dy * widget.canvas.height / canvas.size.height,
    );
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: cancelPanning);
  }

  void setSpaceHeld(bool held) {
    if (_spaceHeld != held) setState(() => _spaceHeld = held);
  }

  void cancelPanning() {
    if (!handToolActive) return;
    setState(() {
      _spaceHeld = false;
      _pan = null;
    });
  }

  void _startPan(PointerDownEvent event) {
    if (_pan != null || event.kind != PointerDeviceKind.mouse) return;
    if (event.buttons == kMiddleMouseButton ||
        (_spaceHeld && event.buttons == kPrimaryMouseButton)) {
      setState(() => _pan = (pointer: event.pointer, button: event.buttons));
    }
  }

  void _movePan(PointerMoveEvent event) {
    final pan = _pan;
    if (pan == null || event.pointer != pan.pointer) return;
    if (event.buttons & pan.button == 0) {
      _endPan(event);
      return;
    }
    _pendingScroll = null;
    _scrollTo(Offset(_scrollX, _scrollY) - event.delta);
  }

  void _endPan(PointerEvent event) {
    if (event.pointer == _pan?.pointer) setState(() => _pan = null);
  }

  void fitToScreen() => _setZoom(null);

  void _setZoom(double? value) {
    _pendingScroll = null;
    setState(() => _zoom = value?.clamp(.1, 4.0));
    if (value == null) _scrollTo(Offset.zero);
  }

  void _scrollTo(Offset target) {
    for (final (controller, offset) in [
      (_horizontal, target.dx),
      (_vertical, target.dy),
    ]) {
      if (!controller.hasClients) continue;
      final position = controller.position;
      final bounded = offset.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (bounded != position.pixels) controller.jumpTo(bounded);
    }
  }

  void _scrollAfterLayout(Offset offset) {
    final scheduled = _pendingScroll != null;
    _pendingScroll = offset;
    if (scheduled) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _pendingScroll;
      _pendingScroll = null;
      if (mounted && target != null) _scrollTo(target);
    });
  }

  void _zoomWithWheel(
    PointerSignalEvent signal,
    double fit,
    Size Function(double) sceneAt,
    Size viewport,
  ) {
    final keyboard = HardwareKeyboard.instance;
    if (signal is! PointerScrollEvent ||
        signal.scrollDelta.dy == 0 ||
        !keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return;
    }

    GestureBinding.instance.pointerSignalResolver.register(signal, (_) {
      final previousZoom = _zoom ?? fit;
      final step = math.pow(1.2, -signal.scrollDelta.dy / 100);
      final nextZoom = (previousZoom * step).clamp(.1, 4.0);
      if (nextZoom == previousZoom) return;

      final scroll = Offset(_scrollX, _scrollY);
      final cursor = signal.localPosition - scroll;
      final fromCenter =
          (_pendingScroll ?? scroll) +
          cursor -
          sceneAt(previousZoom).center(Offset.zero);
      final nextScene = sceneAt(nextZoom);
      final target =
          nextScene.center(Offset.zero) +
          fromCenter * (nextZoom / previousZoom) -
          cursor;

      setState(() => _zoom = nextZoom);
      _scrollAfterLayout(
        Offset(
          target.dx.clamp(0.0, nextScene.width - viewport.width),
          target.dy.clamp(0.0, nextScene.height - viewport.height),
        ),
      );
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _horizontal.dispose();
    _vertical.dispose();
    _pointer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final viewport = Size(
        math.max(1, box.maxWidth - _rulerSize),
        math.max(1, box.maxHeight - _rulerSize - 40 - 28),
      );
      final phone = widget.previewSize;
      final innerScale = math.min(
        phone.width / widget.canvas.width,
        phone.height / widget.canvas.height,
      );
      final fit =
          innerScale *
          math.min(
            math.max(1, viewport.width - _canvasMargin * 2) / phone.width,
            math.max(1, viewport.height - _canvasMargin * 2) / phone.height,
          );
      final scale = _zoom ?? fit;
      final phoneSize = phone * (scale / innerScale);
      Size sceneAt(double zoom) => Size(
        math.max(
          viewport.width,
          phone.width * (zoom / innerScale) + _canvasMargin * 2,
        ),
        math.max(
          viewport.height,
          phone.height * (zoom / innerScale) + _canvasMargin * 2,
        ),
      );
      final scene = sceneAt(scale);
      final phoneBox = Rect.fromCenter(
        center: scene.center(Offset.zero),
        width: phoneSize.width,
        height: phoneSize.height,
      );
      final layoutOrigin =
          scene.center(Offset.zero) -
          Offset(widget.canvas.width, widget.canvas.height) * (scale / 2);
      final rulers = Listenable.merge([_horizontal, _vertical]);
      final colors = Theme.of(context).colorScheme;
      return Column(
        children: [
          SizedBox(
            height: 40,
            child: widget.toolbar(scale, _zoom == null, _setZoom),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  left: _rulerSize,
                  top: _rulerSize,
                  child: ListenableBuilder(
                    listenable: rulers,
                    builder: (_, _) => CustomPaint(
                      painter: _Pasteboard(
                        origin: layoutOrigin - Offset(_scrollX, _scrollY),
                        spacing: widget.showGrid
                            ? widget.gridSpacing * scale
                            : 0,
                        background: colors.surfaceContainerHigh,
                        grid: colors.primary.withValues(alpha: .24),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  left: _rulerSize,
                  top: _rulerSize,
                  child: MouseRegion(
                    key: _viewportKey,
                    cursor: _pan != null
                        ? SystemMouseCursors.grabbing
                        : _spaceHeld
                        ? SystemMouseCursors.grab
                        : MouseCursor.defer,
                    onEnter: (e) => _pointer.value = e.localPosition,
                    onHover: (e) => _pointer.value = e.localPosition,
                    onExit: (_) => _pointer.value = null,
                    child: ScrollConfiguration(
                      behavior: const MaterialScrollBehavior().copyWith(
                        scrollbars: false,
                      ),
                      child: Scrollbar(
                        controller: _horizontal,
                        notificationPredicate: (note) =>
                            note.metrics.axis == Axis.horizontal,
                        child: SingleChildScrollView(
                          controller: _horizontal,
                          scrollDirection: Axis.horizontal,
                          child: Scrollbar(
                            controller: _vertical,
                            notificationPredicate: (note) =>
                                note.metrics.axis == Axis.vertical,
                            child: SingleChildScrollView(
                              controller: _vertical,
                              // Register zoom before the enclosing scrollables see the wheel.
                              child: Listener(
                                behavior: HitTestBehavior.opaque,
                                onPointerDown: _startPan,
                                onPointerMove: _movePan,
                                onPointerUp: _endPan,
                                onPointerCancel: _endPan,
                                onPointerSignal: (event) => _zoomWithWheel(
                                  event,
                                  fit,
                                  sceneAt,
                                  viewport,
                                ),
                                child: SizedBox.fromSize(
                                  size: scene,
                                  child: Stack(
                                    children: [
                                      if (widget.onBackgroundContextMenu
                                          case final onContextMenu?)
                                        Positioned.fill(
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onSecondaryTapUp: (event) {
                                              if (handToolActive) return;
                                              onContextMenu(
                                                event.globalPosition,
                                                (event.localPosition -
                                                        layoutOrigin) /
                                                    scale,
                                              );
                                            },
                                          ),
                                        ),
                                      Positioned.fromRect(
                                        rect: phoneBox,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            boxShadow: [
                                              BoxShadow(
                                                blurRadius: 20,
                                                offset: const Offset(0, 7),
                                                color: colors.shadow.withValues(
                                                  alpha: .22,
                                                ),
                                              ),
                                            ],
                                          ),
                                          child: IgnorePointer(
                                            ignoring: handToolActive,
                                            child: widget.child,
                                          ),
                                        ),
                                      ),
                                      Positioned.fromRect(
                                        rect:
                                            layoutOrigin &
                                            (widget.canvas * scale),
                                        child: SizedBox(key: _canvasKey),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: rulers,
                  builder: (_, _) => Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        left: _rulerSize,
                        right: 0,
                        top: 0,
                        height: _rulerSize,
                        child: CustomPaint(
                          painter: _Ruler(
                            Axis.horizontal,
                            layoutOrigin.dx - _scrollX,
                            scale,
                            colors,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        width: _rulerSize,
                        top: _rulerSize,
                        bottom: 0,
                        child: CustomPaint(
                          painter: _Ruler(
                            Axis.vertical,
                            layoutOrigin.dy - _scrollY,
                            scale,
                            colors,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  width: _rulerSize,
                  height: _rulerSize,
                  child: ColoredBox(
                    color: colors.surfaceContainer,
                    child: Center(
                      child: Text(
                        'px',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 9,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 28,
            child: ListenableBuilder(
              listenable: Listenable.merge([_pointer, rulers]),
              builder: (_, _) {
                final local = _pointer.value;
                final point = local == null
                    ? null
                    : (local + Offset(_scrollX, _scrollY) - layoutOrigin) /
                          scale;
                return widget.status(point, scale);
              },
            ),
          ),
        ],
      );
    },
  );
}

class _Pasteboard extends CustomPainter {
  const _Pasteboard({
    required this.origin,
    required this.spacing,
    required this.background,
    required this.grid,
  });

  final Offset origin;
  final double spacing;
  final Color background;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(background, BlendMode.src);
    if (spacing <= 0) return;
    // Keep the displayed grid on the snap interval when zoomed far out.
    final step = spacing * (10 / spacing).ceil().clamp(1, 1000);
    final dots = <Offset>[
      for (var y = origin.dy % step; y < size.height; y += step)
        for (var x = origin.dx % step; x < size.width; x += step) Offset(x, y),
    ];
    final paint = Paint()
      ..color = grid
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round;
    canvas.drawPoints(PointMode.points, dots, paint);
  }

  @override
  bool shouldRepaint(_Pasteboard oldDelegate) =>
      origin != oldDelegate.origin ||
      spacing != oldDelegate.spacing ||
      background != oldDelegate.background ||
      grid != oldDelegate.grid;
}

class _Ruler extends CustomPainter {
  const _Ruler(this.axis, this.origin, this.scale, this.colors);

  final Axis axis;
  final double origin;
  final double scale;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final horizontal = axis == Axis.horizontal;
    final length = horizontal ? size.width : size.height;
    final thickness = horizontal ? size.height : size.width;
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(colors.surfaceContainer, BlendMode.src);
    Offset at(double along, double across) =>
        horizontal ? Offset(along, across) : Offset(across, along);
    final major = [
      25,
      50,
      100,
      200,
      500,
      1000,
      2000,
      5000,
      10000,
    ].firstWhere((step) => step * scale >= 45, orElse: () => 20000);
    final interval = major / 5;
    final tick = Paint()
      ..color = colors.outline
      ..strokeWidth = .75;
    canvas.drawLine(at(0, thickness - .5), at(length, thickness - .5), tick);
    final label = TextPainter(textDirection: TextDirection.ltr);
    for (var i = (-origin / (interval * scale)).ceil(); ; i++) {
      final x = origin + i * interval * scale;
      if (x > length) break;
      final long = i % 5 == 0;
      canvas.drawLine(
        at(x, thickness - (long ? 10 : 5)),
        at(x, thickness),
        tick,
      );
      if (long) {
        label.text = TextSpan(
          text: (i * interval).round().toString(),
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 9),
        );
        label.layout();
        if (horizontal) {
          label.paint(canvas, Offset(x + 3, 0));
        } else {
          canvas.save();
          canvas.translate(0, x + label.width + 3);
          canvas.rotate(-math.pi / 2);
          label.paint(canvas, Offset.zero);
          canvas.restore();
        }
      }
    }
    label.dispose();
  }

  @override
  bool shouldRepaint(_Ruler oldDelegate) =>
      axis != oldDelegate.axis ||
      origin != oldDelegate.origin ||
      scale != oldDelegate.scale ||
      colors.surfaceContainer != oldDelegate.colors.surfaceContainer ||
      colors.outline != oldDelegate.colors.outline ||
      colors.onSurfaceVariant != oldDelegate.colors.onSurfaceVariant;
}
