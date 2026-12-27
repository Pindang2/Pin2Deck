import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_preview.dart';
import 'package:pin2deck_editor/editor_stage.dart';

void main() {
  testWidgets('secondary clicks on the pasteboard report canvas coordinates', (
    tester,
  ) async {
    const preview = Key('preview');
    final positions = <(Offset, Offset)>[];
    var scale = 0.0;
    await tester.pumpWidget(
      MaterialApp(
        home: EditorStage(
          canvas: const Size(1000, 500),
          previewSize: const Size(1000, 500),
          gridSpacing: 8,
          showGrid: true,
          toolbar: (zoom, _, _) {
            scale = zoom;
            return const SizedBox.shrink();
          },
          status: (_, _) => const SizedBox.shrink(),
          onBackgroundContextMenu: (position, point) =>
              positions.add((position, point)),
          child: const ColoredBox(key: preview, color: Colors.black),
        ),
      ),
    );

    final target =
        tester.getTopLeft(find.byKey(preview)) - const Offset(12, 10);
    await tester.tapAt(
      target,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    final (position, point) = positions.single;
    expect(position, target);
    expect(point.dx, closeTo(-12 / scale, .001));
    expect(point.dy, closeTo(-10 / scale, .001));
  });

  testWidgets(
    'Ctrl+wheel zooms around the cursor and plain wheel still scrolls',
    (tester) async {
      const preview = Key('preview');
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 740,
              height: 500,
              child: EditorStage(
                canvas: const Size(1000, 500),
                previewSize: const Size(1000, 500),
                gridSpacing: 8,
                showGrid: true,
                toolbar: (_, _, setZoom) => TextButton(
                  onPressed: () => setZoom(null),
                  child: const Text('Fit'),
                ),
                status: (_, _) => const SizedBox.shrink(),
                child: const ColoredBox(key: preview, color: Colors.black),
              ),
            ),
          ),
        ),
      );

      final canvas = find.byKey(preview);
      final fitted = tester.getRect(canvas);
      Offset testPoint(Rect rect) =>
          rect.topLeft + Offset(rect.width * .52, rect.height * .48);
      final cursor = testPoint(fitted);

      Future<void> wheel(double delta) => tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: cursor,
          scrollDelta: Offset(0, delta),
        ),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await wheel(-100);
      await wheel(-100);
      await tester.pumpAndSettle();
      final zoomed = tester.getRect(canvas);
      expect(zoomed.width, closeTo(fitted.width * 1.44, .01));
      expect((testPoint(zoomed) - cursor).distance, lessThan(.01));

      await wheel(100);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      final reduced = tester.getRect(canvas);
      expect(reduced.width, closeTo(fitted.width * 1.2, .01));

      await wheel(60);
      await tester.pumpAndSettle();
      final scrolled = tester.getRect(canvas);
      expect(scrolled.width, reduced.width);
      expect(scrolled.top, lessThan(reduced.top));

      await tester.tap(find.text('Fit'));
      await tester.pumpAndSettle();
      expect(tester.getRect(canvas), fitted);
    },
  );

  testWidgets('middle and Space drags pan without editing the preview', (
    tester,
  ) async {
    final stage = GlobalKey<EditorStageState>();
    var selections = 0;
    var widgetDrags = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 740,
            height: 500,
            child: EditorStage(
              key: stage,
              canvas: const Size(1000, 500),
              previewSize: const Size(1000, 500),
              gridSpacing: 8,
              showGrid: true,
              toolbar: (_, _, setZoom) => TextButton(
                onPressed: () => setZoom(1.5),
                child: const Text('Zoom'),
              ),
              status: (_, _) => const SizedBox.shrink(),
              child: EditorPreview(
                canvas: const CanvasSize(width: 1000, height: 500),
                phoneSize: const Size(1000, 500),
                panel: const Panel(
                  id: 'sample',
                  title: 'Panel',
                  widgets: [
                    WidgetLayout(
                      id: 'item',
                      type: 'text',
                      bounds: Bounds(x: 100, y: 100, width: 400, height: 300),
                      style: {'text': 'Item'},
                    ),
                  ],
                ),
                selected: const {},
                transformBounds: null,
                guides: (x: null, y: null),
                loadImage: (_) async => null,
                states: const {},
                history: const {},
                canEditPointer: () =>
                    stage.currentState?.handToolActive != true,
                onSelect: (_) => selections++,
                onMarquee: (_, _) => selections++,
                onDragStart: (_) => widgetDrags++,
                onDrag: (_, _, _) => widgetDrags++,
                onDragEnd: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Zoom'));
    await tester.pumpAndSettle();
    final preview = find.byType(EditorPreview);
    final origin = tester.getTopLeft(preview);
    final cursor = origin + const Offset(300, 250);
    expect(stage.currentState!.canvasPointAt(cursor)?.dx, closeTo(200, .001));
    expect(
      stage.currentState!.canvasPointAt(cursor)?.dy,
      closeTo(250 / 1.5, .001),
    );

    final middle = await tester.startGesture(
      cursor,
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await middle.moveBy(const Offset(-70, -50));
    await middle.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(preview), origin - const Offset(70, 50));
    expect(
      stage.currentState!.canvasPointAt(cursor)?.dx,
      closeTo(370 / 1.5, .001),
    );
    expect(stage.currentState!.canvasPointAt(cursor)?.dy, closeTo(200, .001));
    expect(stage.currentState!.canvasPointAt(const Offset(0, 0)), isNull);

    stage.currentState!.setSpaceHeld(true);
    // Begin before a new frame so the pointer filter also protects the widget.
    final space = await tester.startGesture(
      cursor,
      kind: PointerDeviceKind.mouse,
    );
    await space.moveBy(const Offset(-40, -30));
    stage.currentState!.setSpaceHeld(false);
    await space.moveBy(const Offset(-30, -20));
    await space.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(preview), origin - const Offset(140, 100));
    expect(selections, 0);
    expect(widgetDrags, 0);

    await tester.tapAt(cursor, kind: PointerDeviceKind.mouse);
    expect(selections, 1);
  });

  testWidgets('a file drop excludes the canvas letterbox and pasteboard', (
    tester,
  ) async {
    const preview = Key('file-drop-preview');
    final stage = GlobalKey<EditorStageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: EditorStage(
          key: stage,
          canvas: const Size(1000, 500),
          previewSize: const Size(800, 600),
          gridSpacing: 8,
          showGrid: true,
          toolbar: (_, _, _) => const SizedBox.shrink(),
          status: (_, _) => const SizedBox.shrink(),
          child: const ColoredBox(key: preview, color: Colors.black),
        ),
      ),
    );
    final box = tester.getRect(find.byKey(preview));
    final toCanvas = stage.currentState!.canvasPointAt;
    expect(toCanvas(box.center)?.dx, closeTo(500, .001));
    expect(toCanvas(box.center)?.dy, closeTo(250, .001));
    expect(toCanvas(box.topCenter + const Offset(0, 10)), isNull);
    expect(toCanvas(box.centerLeft - const Offset(10, 0)), isNull);
  });
}
