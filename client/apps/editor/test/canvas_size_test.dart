import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/canvas_size_dialog.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  test('resizing the shared canvas preserves placement on every panel', () {
    const original = Layout(
      canvas: CanvasSize(width: 1280, height: 720),
      panels: [
        Panel(
          id: 'audio',
          title: '음량',
          widgets: [
            WidgetLayout(
              id: 'output',
              type: 'audioOutputs',
              bounds: Bounds(x: 128, y: 180, width: 640, height: 360),
              style: {'fit': 'contain'},
              binding: {'feature': 'audio', 'field': 'outputs'},
            ),
          ],
        ),
        Panel(
          id: 'text',
          title: '텍스트',
          widgets: [
            WidgetLayout(
              id: 'label',
              type: 'text',
              bounds: Bounds(x: -8, y: 90, width: 160, height: 45),
              style: {'text': 'sample'},
            ),
          ],
        ),
      ],
    );

    final resized = original.resizeCanvas(
      const CanvasSize(width: 1600, height: 640),
    );
    expect(resized.canvas.toJson(), {'width': 1600, 'height': 640});
    expect(resized.panels.first.widgets.single.bounds.toJson(), {
      'x': 160,
      'y': 160,
      'width': 800,
      'height': 320,
    });
    expect(resized.panels.last.widgets.single.bounds.toJson(), {
      'x': -10,
      'y': 80,
      'width': 200,
      'height': 40,
    });
    expect(
      resized.panels.first.widgets.single.binding,
      original.panels.first.widgets.single.binding,
    );
    expect(
      resized.panels.last.widgets.single.style,
      original.panels.last.widgets.single.style,
    );
    expect(resized.resizeCanvas(resized.canvas), same(resized));
  });

  testWidgets('applying a preset or device viewport returns its dimensions', (
    tester,
  ) async {
    CanvasSizeSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selection = await showDialog<CanvasSizeSelection>(
                context: context,
                builder: (_) => CanvasSizeDialog(
                  initial: const CanvasSize(width: 1280, height: 720),
                  devices: Future.value([
                    (
                      name: 'SM-J727S',
                      size: const CanvasSize(width: 1280, height: 632),
                    ),
                  ]),
                ),
              );
            },
            child: const Text('캔버스'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('캔버스'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('800 × 1280 세로'));
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(selection?.size.toJson(), {'width': 800, 'height': 1280});
    expect(selection?.viewport?.toJson(), {'width': 800, 'height': 1280});

    await tester.tap(find.text('캔버스'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SM-J727S · 1280 × 632'));
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(selection?.size.height, 632);
    expect(selection?.viewport?.width, 1280);
  });

  testWidgets('the shared canvas fills the handset area after resizing', (
    tester,
  ) async {
    const original = Layout(
      canvas: CanvasSize(width: 1280, height: 720),
      panels: [
        Panel(
          id: 'audio',
          title: '음량',
          widgets: [
            WidgetLayout(
              id: 'background',
              type: 'shape',
              bounds: Bounds(x: 0, y: 0, width: 1280, height: 720),
              style: {'fill': '#203830'},
            ),
          ],
        ),
      ],
    );
    final area = find.byKey(const Key('device-viewport'));
    final background = find.byKey(const Key('background'));

    Future<void> showLayout(Layout layout) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            key: const Key('device-viewport'),
            width: 640,
            height: 316,
            child: PanelCanvas(
              canvas: layout.canvas,
              panel: layout.panels.single,
              loadImage: (_) async => null,
            ),
          ),
        ),
      ),
    );

    await showLayout(original);
    expect(
      tester.getRect(background).left,
      greaterThan(tester.getRect(area).left),
    );
    await showLayout(
      original.resizeCanvas(const CanvasSize(width: 1280, height: 632)),
    );
    expect(tester.getRect(background), tester.getRect(area));
  });
}
