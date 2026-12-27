import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'editor_geometry.dart';

class PreviewDisplay {
  const PreviewDisplay(
    this.pixels, {
    this.devicePixelRatio = 1,
    this.textScale = 1,
    this.panelZoom = 1,
  });

  final Size pixels;
  final double devicePixelRatio;
  final double textScale;
  final double panelZoom;

  static List<PreviewDisplay> parse(List<Object?> displays) => [
    for (final data in displays)
      if (data case {
        'width': final int width,
        'height': final int height,
        'devicePixelRatio': final num ratio,
        'textScale': final num text,
        'panelZoom': final num zoom,
      } when width > 0 && height > 0 && ratio > 0 && text > 0 && zoom > 0)
        PreviewDisplay(
          Size(width.toDouble(), height.toDouble()),
          devicePixelRatio: ratio.toDouble(),
          textScale: text.toDouble(),
          panelZoom: zoom.toDouble(),
        ),
  ];

  static PreviewDisplay select(List<PreviewDisplay> displays, Size size) {
    return displays.where((d) => d.pixels == size).firstOrNull ??
        displays
            .where(
              (d) => (d.pixels.aspectRatio >= 1) == (size.aspectRatio >= 1),
            )
            .firstOrNull ??
        displays.firstOrNull ??
        PreviewDisplay(size);
  }

  Size layoutSize(CanvasSize canvas) {
    final scale =
        math.min(pixels.width / canvas.width, pixels.height / canvas.height) *
        panelZoom /
        devicePixelRatio;
    return Size(canvas.width * scale, canvas.height * scale);
  }
}

/// Lay out in the client's logical units. Only painting follows the editor zoom,
/// so intrinsic Material sizes and text wrapping stay in the same proportions.
class _DeviceCanvas extends StatelessWidget {
  const _DeviceCanvas({
    required this.display,
    required this.theme,
    required this.child,
  });

  final PreviewDisplay display;
  final ThemeData theme;
  final PanelCanvas child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeFocus(
      child: ExcludeSemantics(
        child: FittedBox(
          child: SizedBox.fromSize(
            size: display.layoutSize(child.canvas),
            child: MediaQuery(
              data: MediaQueryData(
                size: display.pixels / display.devicePixelRatio,
                devicePixelRatio: display.devicePixelRatio,
                textScaler: TextScaler.linear(display.textScale),
              ),
              child: Theme(
                data: theme,
                // Slider indicators must not publish detached accessibility
                // nodes in the editor's outer overlay when switching panels.
                child: Overlay.wrap(
                  child: Material(type: MaterialType.transparency, child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class EditorPreview extends StatefulWidget {
  const EditorPreview({
    super.key,
    required this.canvas,
    required this.panel,
    required this.selected,
    required this.transformBounds,
    required this.guides,
    required this.phoneSize,
    this.display,
    required this.loadImage,
    this.loadTransientImage,
    required this.states,
    required this.history,
    required this.onSelect,
    required this.onMarquee,
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    this.onContextMenu,
    this.palette,
    this.audioDevices = const AudioDeviceLayout(),
    this.canEditPointer,
    this.webViewPreview,
  });

  final CanvasSize canvas;
  final Panel panel;
  final Set<String> selected;
  final Rect? transformBounds;
  final AlignmentGuides guides;
  final Size phoneSize;
  final PreviewDisplay? display;
  final LoadLayoutImage loadImage;
  final LoadLayoutImage? loadTransientImage;
  final Map<String, JsonObject> states;
  final Map<MetricBinding, List<double>> history;
  final ValueChanged<String?> onSelect;
  final void Function(Rect area, bool extend) onMarquee;
  final ValueChanged<String?> onDragStart;
  final void Function(Offset delta, bool resize, double scale) onDrag;
  final VoidCallback onDragEnd;
  final void Function(String? id, Offset position, Offset canvasPosition)?
  onContextMenu;
  final DashboardPalette? palette;
  final AudioDeviceLayout audioDevices;
  final bool Function()? canEditPointer;
  final ({String id, PanelWebViewBuilder build})? webViewPreview;

  @override
  State<EditorPreview> createState() => _EditorPreviewState();
}

class _EditorPreviewState extends State<EditorPreview> {
  Offset? _marqueeStart;
  Offset? _marqueeEnd;
  bool _extendMarquee = false;
  bool _resize = false;
  MouseCursor _cursor = SystemMouseCursors.basic;
  DashboardPalette? _themedPalette;
  late ThemeData _mobileTheme;

  // Paint controls in their live state, without a route to the host.
  static bool _ignoreCommand(Command _) => false;

  bool get _canEdit => widget.canEditPointer?.call() ?? true;

  String? _itemAt(Offset point, {bool includeLocked = false}) {
    for (final item in widget.panel.widgets.reversed) {
      if (!item.layer.hidden &&
          (includeLocked || !item.layer.locked) &&
          widgetRect(item.bounds).contains(point)) {
        return item.id;
      }
    }
    return null;
  }

  void _finishGesture({required bool canceled}) {
    if (_marqueeStart case final start?) {
      final end = _marqueeEnd!;
      if (!canceled) {
        widget.onMarquee(Rect.fromPoints(start, end), _extendMarquee);
      }
      setState(() => _marqueeStart = _marqueeEnd = null);
    } else {
      widget.onDragEnd();
    }
    _resize = false;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final fit = math.min(
        constraints.maxWidth / widget.phoneSize.width,
        constraints.maxHeight / widget.phoneSize.height,
      );
      final width = widget.phoneSize.width * fit;
      final height = widget.phoneSize.height * fit;
      final scale = math.min(
        width / widget.canvas.width,
        height / widget.canvas.height,
      );
      if (!scale.isFinite || scale <= 0) return const SizedBox.shrink();
      final canvasWidth = widget.canvas.width * scale;
      final canvasHeight = widget.canvas.height * scale;
      final origin = Offset(
        (width - canvasWidth) / 2,
        (height - canvasHeight) / 2,
      );
      final viewport = origin & Size(canvasWidth, canvasHeight);
      Offset toCanvas(Offset point) => (point - origin) / scale;
      Rect toPreview(Rect rect) => Rect.fromPoints(
        origin + rect.topLeft * scale,
        origin + rect.bottomRight * scale,
      );

      final colors = Theme.of(context).colorScheme;
      final dashboard = widget.palette ?? DashboardPalette.classic;
      if (_themedPalette != dashboard) {
        _themedPalette = dashboard;
        _mobileTheme = dashboard.mobileTheme();
      }
      final display = widget.display ?? PreviewDisplay(widget.phoneSize);
      final selectionColor = dashboard.scheme.brightness == Brightness.dark
          ? colors.tertiaryFixed
          : colors.onTertiaryFixedVariant;
      final guideColor = selectionColor.withValues(alpha: .95);
      final selection = widget.transformBounds;
      final handle = selection == null
          ? null
          : Rect.fromCenter(
              center: toPreview(selection).bottomRight - const Offset(4, 4),
              width: 16,
              height: 16,
            );
      final marquee = _marqueeStart == null
          ? null
          : toPreview(Rect.fromPoints(_marqueeStart!, _marqueeEnd!));
      final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);

      void startDrag(DragStartDetails event) {
        final point = toCanvas(event.localPosition);
        final item = _itemAt(point);
        final keyboard = HardwareKeyboard.instance;
        _resize = handle?.contains(event.localPosition) == true;
        if (!_resize && (item == null || keyboard.isShiftPressed)) {
          _extendMarquee = keyboard.isControlPressed || keyboard.isShiftPressed;
          final start = Offset(
            point.dx.clamp(0, widget.canvas.width.toDouble()),
            point.dy.clamp(0, widget.canvas.height.toDouble()),
          );
          setState(() => _marqueeStart = _marqueeEnd = start);
        } else {
          widget.onDragStart(_resize ? null : item);
        }
      }

      void updateDrag(DragUpdateDetails event) {
        if (_marqueeStart != null) {
          setState(() => _marqueeEnd = toCanvas(event.localPosition));
        } else {
          widget.onDrag(event.delta / scale, _resize, scale);
        }
      }

      return Center(
        child: SizedBox(
          width: width,
          height: height,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: dashboard.scheme.surface),
                Positioned.fromRect(
                  rect: viewport,
                  child: _DeviceCanvas(
                    display: display,
                    theme: _mobileTheme,
                    child: PanelCanvas(
                      canvas: widget.canvas,
                      panel: widget.panel,
                      audioDevices: widget.audioDevices,
                      palette: dashboard,
                      loadImage: widget.loadImage,
                      loadTransientImage: widget.loadTransientImage,
                      states: widget.states,
                      history: widget.history,
                      sendCommand: _ignoreCommand,
                      webViewBuilder: widget.webViewPreview?.build,
                      webViewWidgetId: widget.webViewPreview?.id,
                    ),
                  ),
                ),
                for (final item in widget.panel.widgets)
                  if (!item.layer.hidden && widget.selected.contains(item.id))
                    _outline(
                      toPreview(widgetRect(item.bounds)),
                      selectionColor.withValues(alpha: .75),
                      width: 1,
                    ),
                if (selection != null)
                  _outline(toPreview(selection), selectionColor),
                if (widget.guides.x case final x?)
                  Positioned(
                    left: origin.dx + x * scale - .5,
                    top: origin.dy,
                    width: 1,
                    height: canvasHeight,
                    child: ColoredBox(color: guideColor),
                  ),
                if (widget.guides.y case final y?)
                  Positioned(
                    left: origin.dx,
                    top: origin.dy + y * scale - .5,
                    width: canvasWidth,
                    height: 1,
                    child: ColoredBox(color: guideColor),
                  ),
                if (handle != null)
                  Positioned.fromRect(
                    rect: handle,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: selectionColor,
                        border: Border.all(color: colors.onTertiaryContainer),
                      ),
                    ),
                  ),
                if (marquee != null)
                  _outline(
                    marquee.intersect(viewport),
                    selectionColor,
                    fill: selectionColor.withValues(alpha: .16),
                  ),
                MouseRegion(
                  cursor: _cursor,
                  onHover: (event) {
                    final next = handle?.contains(event.localPosition) == true
                        ? SystemMouseCursors.resizeDownRight
                        : _itemAt(toCanvas(event.localPosition)) == null
                        ? SystemMouseCursors.basic
                        : SystemMouseCursors.move;
                    if (next != _cursor) setState(() => _cursor = next);
                  },
                  child: RawGestureDetector(
                    behavior: HitTestBehavior.opaque,
                    gestures: {
                      TapGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            TapGestureRecognizer
                          >(
                            () => TapGestureRecognizer(
                              allowedButtonsFilter: (buttons) =>
                                  _canEdit &&
                                  (buttons == kPrimaryButton ||
                                      (buttons == kSecondaryButton &&
                                          widget.onContextMenu != null)),
                            ),
                            (tap) {
                              tap.gestureSettings = gestureSettings;
                              tap.onTapUp = (event) => widget.onSelect(
                                _itemAt(toCanvas(event.localPosition)),
                              );
                              tap.onSecondaryTapUp = (event) {
                                final point = toCanvas(event.localPosition);
                                widget.onContextMenu?.call(
                                  _itemAt(point, includeLocked: true),
                                  event.globalPosition,
                                  point,
                                );
                              };
                            },
                          ),
                      PanGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            PanGestureRecognizer
                          >(
                            () => PanGestureRecognizer(
                              allowedButtonsFilter: (buttons) =>
                                  buttons == kPrimaryButton && _canEdit,
                            ),
                            (pan) {
                              pan.gestureSettings = gestureSettings;
                              pan.dragStartBehavior = DragStartBehavior.down;
                              pan.onStart = startDrag;
                              pan.onUpdate = updateDrag;
                              pan.onEnd = (_) =>
                                  _finishGesture(canceled: false);
                              pan.onCancel = () =>
                                  _finishGesture(canceled: true);
                            },
                          ),
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _outline(Rect rect, Color color, {double width = 2, Color? fill}) =>
      Positioned.fromRect(
        rect: rect,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: color, width: width),
            color: fill,
          ),
        ),
      );
}
