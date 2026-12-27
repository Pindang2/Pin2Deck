import 'package:flutter/widgets.dart';

Widget clipImageCorners(BoxFit fit, double radius, Widget image) {
  if (radius <= 0) return image;
  if (fit != BoxFit.contain) {
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: image);
  }

  // Clip the artwork before fitting it, so letterboxing stays outside the
  // rounded rectangle. The image itself supplies its natural size.
  return LayoutBuilder(
    builder: (context, constraints) => FittedBox(
      child: ClipRRect(
        clipper: _ArtworkClipper(constraints.biggest, radius),
        child: image,
      ),
    ),
  );
}

class _ArtworkClipper extends CustomClipper<RRect> {
  const _ArtworkClipper(this.viewport, this.radius);

  final Size viewport;
  final double radius;

  @override
  RRect getClip(Size size) {
    if (size.isEmpty || viewport.isEmpty) return RRect.zero;
    final destination = applyBoxFit(BoxFit.contain, size, viewport).destination;
    final sourceRadius = radius * size.width / destination.width;
    return RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(sourceRadius),
    ).scaleRadii();
  }

  @override
  bool shouldReclip(_ArtworkClipper oldClipper) =>
      radius != oldClipper.radius || viewport != oldClipper.viewport;
}
