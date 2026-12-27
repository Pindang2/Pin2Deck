import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets('ring gauges fit their stroke inside the widget at any size', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 100,
            child: PanelCanvas(
              canvas: const CanvasSize(width: 400, height: 200),
              panel: const Panel(
                id: 'test',
                title: 'Test',
                widgets: [
                  WidgetLayout(
                    id: 'wide',
                    type: 'gauge',
                    bounds: Bounds(x: 10, y: 10, width: 140, height: 100),
                    style: {'shape': 'ring'},
                  ),
                  WidgetLayout(
                    id: 'tiny',
                    type: 'gauge',
                    bounds: Bounds(x: 170, y: 10, width: 4, height: 5),
                    style: {'shape': 'ring'},
                  ),
                ],
              ),
              loadImage: (_) async => null,
            ),
          ),
        ),
      ),
    );

    for (final id in ['wide', 'tiny']) {
      final layer = find.byKey(ValueKey(id));
      final ring = find.descendant(
        of: layer,
        matching: find.byType(CircularProgressIndicator),
      );
      final paint = find.descendant(
        of: ring,
        matching: find.byType(CustomPaint),
      );
      final layerRect = tester.getRect(layer);
      final paintRect = tester.getRect(paint);
      final indicator = tester.widget<CircularProgressIndicator>(ring);

      expect(paintRect.width, paintRect.height);
      expect(paintRect.center, layerRect.center);
      expect(paintRect.left, greaterThan(layerRect.left));
      expect(paintRect.right, lessThan(layerRect.right));
      expect(paintRect.top, greaterThan(layerRect.top));
      expect(paintRect.bottom, lessThan(layerRect.bottom));
      expect(
        indicator.strokeAlign,
        CircularProgressIndicator.strokeAlignInside,
      );
      expect(indicator.strokeWidth, lessThan(paintRect.width / 2));
    }
  });
}
