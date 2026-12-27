import 'dart:math' as math;
import 'dart:ui';

import 'package:pin2deck_core/pin2deck_core.dart';

Rect widgetRect(Bounds bounds) => Rect.fromLTWH(
  bounds.x.toDouble(),
  bounds.y.toDouble(),
  bounds.width.toDouble(),
  bounds.height.toDouble(),
);

Rect? selectionRect(Iterable<WidgetLayout> items) {
  Rect? result;
  for (final item in items) {
    final rect = widgetRect(item.bounds);
    result = result?.expandToInclude(rect) ?? rect;
  }
  return result;
}

typedef AlignmentGuides = ({double? x, double? y});

({Rect bounds, AlignmentGuides guides}) dragBounds({
  required Rect start,
  required Offset offset,
  required CanvasSize canvas,
  required Iterable<Rect> neighbors,
  required bool resize,
  required bool grid,
  int gridSpacing = 8,
  required double alignmentTolerance,
  required Size minimumSize,
}) {
  final x = _snapAxis(
    start: start.left,
    extent: start.width,
    delta: offset.dx,
    canvas: canvas.width.toDouble(),
    targets: neighbors.map((box) => (box.left, box.right)),
    resize: resize,
    grid: grid,
    gridSpacing: gridSpacing,
    tolerance: alignmentTolerance,
    minExtent: minimumSize.width,
  );
  final y = _snapAxis(
    start: start.top,
    extent: start.height,
    delta: offset.dy,
    canvas: canvas.height.toDouble(),
    targets: neighbors.map((box) => (box.top, box.bottom)),
    resize: resize,
    grid: grid,
    gridSpacing: gridSpacing,
    tolerance: alignmentTolerance,
    minExtent: minimumSize.height,
  );
  return (
    bounds: resize
        ? Rect.fromLTRB(start.left, start.top, x.position, y.position)
        : Rect.fromLTWH(x.position, y.position, start.width, start.height),
    guides: (x: x.guide, y: y.guide),
  );
}

({double position, double? guide}) _snapAxis({
  required double start,
  required double extent,
  required double delta,
  required double canvas,
  required Iterable<(double, double)> targets,
  required bool resize,
  required bool grid,
  required int gridSpacing,
  required double tolerance,
  required double minExtent,
}) {
  final min = resize
      ? start + minExtent
      : math.min(start, math.min(0.0, canvas - extent));
  final max = resize
      ? math.max(start + extent, canvas)
      : math.max(start, math.max(0.0, canvas - extent));
  final requested = ((resize ? start + extent : start) + delta).clamp(min, max);
  double? guide;
  var best = tolerance;
  var position = requested;
  if (tolerance > 0) {
    final anchors = resize ? const [0.0] : [0.0, extent / 2, extent];
    for (final (low, high) in [(0.0, canvas), ...targets]) {
      for (final line in [low, (low + high) / 2, high]) {
        for (final anchor in anchors) {
          final candidate = line - anchor;
          final distance = (candidate - requested).abs();
          if (candidate < min || candidate > max || distance >= best) continue;
          best = distance;
          position = candidate;
          guide = line;
        }
      }
    }
  }
  if (guide == null && grid) {
    final origin = resize ? start : 0.0;
    position =
        (origin + ((requested - origin) / gridSpacing).round() * gridSpacing)
            .clamp(min, max);
  }
  return (position: position, guide: guide);
}

Bounds transformWidget(
  Bounds item,
  Rect before,
  Rect after, {
  required bool resize,
}) {
  if (!resize) {
    return Bounds(
      x: item.x + (after.left - before.left),
      y: item.y + (after.top - before.top),
      width: item.width,
      height: item.height,
    );
  }
  final horizontal = after.width / before.width;
  final vertical = after.height / before.height;
  return Bounds(
    x: before.left + (item.x - before.left) * horizontal,
    y: before.top + (item.y - before.top) * vertical,
    width: item.width * horizontal,
    height: item.height * vertical,
  );
}
