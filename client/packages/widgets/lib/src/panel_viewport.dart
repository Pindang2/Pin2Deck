import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Gives the panel a larger layout area so native views and touch targets
/// receive the same dimensions as the painted controls.
class PanelViewport extends StatelessWidget {
  const PanelViewport({
    super.key,
    required this.canvasSize,
    required this.zoom,
    required this.child,
    this.panOnly = false,
  });

  final Size canvasSize;
  final double zoom;
  final bool panOnly;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final bounds = constraints.biggest;
      final scale =
          math.min(
            bounds.width / canvasSize.width,
            bounds.height / canvasSize.height,
          ) *
          zoom;
      if (!scale.isFinite || scale <= 0) return const SizedBox.shrink();
      final panelSize = canvasSize * scale;
      final panel = Center(
        child: SizedBox.fromSize(size: panelSize, child: child),
      );
      if (zoom <= 1 ||
          (panelSize.width <= bounds.width &&
              panelSize.height <= bounds.height)) {
        return panel;
      }

      final area = Size(
        math.max(bounds.width, panelSize.width),
        math.max(bounds.height, panelSize.height),
      );
      return _PannablePanel(
        key: ValueKey((bounds, area)),
        viewport: bounds,
        area: area,
        child: IgnorePointer(ignoring: panOnly, child: panel),
      );
    },
  );
}

class _PannablePanel extends StatefulWidget {
  const _PannablePanel({
    super.key,
    required this.viewport,
    required this.area,
    required this.child,
  });

  final Size viewport;
  final Size area;
  final Widget child;

  @override
  State<_PannablePanel> createState() => _PannablePanelState();
}

class _PannablePanelState extends State<_PannablePanel> {
  late final _position = TransformationController(
    Matrix4.translationValues(
      (widget.viewport.width - widget.area.width) / 2,
      (widget.viewport.height - widget.area.height) / 2,
      0,
    ),
  );

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InteractiveViewer(
    constrained: false,
    scaleEnabled: false,
    minScale: 1,
    maxScale: 1,
    transformationController: _position,
    child: SizedBox.fromSize(size: widget.area, child: widget.child),
  );
}
