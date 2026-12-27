import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_preview.dart';

void main() {
  testWidgets('a single pointer movement moves and resizes a widget', (
    tester,
  ) async {
    final movements = <(Offset, bool)>[];
    final starts = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: EditorPreview(
              canvas: const CanvasSize(width: 400, height: 300),
              panel: const Panel(
                id: 'sample',
                title: 'Sample',
                widgets: [
                  WidgetLayout(
                    id: 'button',
                    type: 'button',
                    bounds: Bounds(x: 40, y: 40, width: 160, height: 90),
                    style: {'text': 'Test'},
                  ),
                ],
              ),
              selected: const {'button'},
              transformBounds: const Rect.fromLTWH(40, 40, 160, 90),
              guides: (x: null, y: null),
              phoneSize: const Size(400, 300),
              loadImage: (_) async => null,
              states: const {},
              history: const {},
              onSelect: (_) {},
              onMarquee: (_, _) {},
              onDragStart: starts.add,
              onDrag: (offset, resize, _) => movements.add((offset, resize)),
              onDragEnd: () {},
            ),
          ),
        ),
      ),
    );

    final origin = tester.getTopLeft(find.byType(EditorPreview));
    final move = await tester.startGesture(origin + const Offset(105, 78));
    await move.moveBy(const Offset(45, 22));
    await move.up();
    final resize = await tester.startGesture(origin + const Offset(194, 124));
    await resize.moveBy(const Offset(31, 27));
    await resize.up();

    expect(starts, ['button', null]);
    expect(movements, [
      (const Offset(45, 22), false),
      (const Offset(31, 27), true),
    ]);
  });

  testWidgets(
    'locked and hidden layers let the visible editable layer receive clicks',
    (tester) async {
      final picks = <String?>[];
      final areas = <Rect>[];
      final contextTargets = <(String?, Offset, Offset)>[];
      const bounds = Bounds(x: 40, y: 40, width: 100, height: 100);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 300,
              child: EditorPreview(
                canvas: const CanvasSize(width: 400, height: 300),
                panel: const Panel(
                  id: 'panel',
                  title: 'Panel',
                  widgets: [
                    WidgetLayout(
                      id: 'base',
                      type: 'text',
                      bounds: bounds,
                      style: {'text': 'base'},
                    ),
                    WidgetLayout(
                      id: 'lock',
                      type: 'text',
                      bounds: bounds,
                      style: {'text': 'locked'},
                      layer: WidgetLayer(locked: true),
                    ),
                    WidgetLayout(
                      id: 'hide',
                      type: 'text',
                      bounds: bounds,
                      style: {'text': 'hidden'},
                      layer: WidgetLayer(hidden: true),
                    ),
                  ],
                ),
                selected: const {},
                transformBounds: null,
                guides: (x: null, y: null),
                phoneSize: const Size(400, 300),
                loadImage: (_) async => null,
                states: const {},
                history: const {},
                onSelect: picks.add,
                onContextMenu: (id, position, point) =>
                    contextTargets.add((id, position, point)),
                onMarquee: (area, _) => areas.add(area),
                onDragStart: (_) =>
                    fail('A drag from empty canvas starts a marquee'),
                onDrag: (_, _, _) {},
                onDragEnd: () {},
              ),
            ),
          ),
        ),
      );
      final origin = tester.getTopLeft(find.byType(EditorPreview));
      await tester.tapAt(origin + const Offset(80, 80));
      final overlap = origin + const Offset(80, 80);
      final blank = origin + const Offset(20, 20);
      await tester.tapAt(
        overlap,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.tapAt(
        blank,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.dragFrom(
        origin + const Offset(20, 20),
        const Offset(135, 135),
      );
      expect(picks, ['base']);
      expect(contextTargets, [
        ('lock', overlap, const Offset(80, 80)),
        (null, blank, const Offset(20, 20)),
      ]);
      expect(areas, [const Rect.fromLTRB(20, 20, 155, 155)]);
      expect(find.text('locked'), findsOneWidget);
      expect(find.text('hidden'), findsNothing);
    },
  );
}
