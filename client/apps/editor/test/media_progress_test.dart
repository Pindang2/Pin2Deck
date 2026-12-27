import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets('the inspector previews and persists progress styles', (
    tester,
  ) async {
    var item = templateFor('mediaProgress', null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: 260,
              child: EditorInspector(
                item: item,
                onChanged: (value) => setState(() => item = value),
                onImage: () {},
                onAction: () {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('기본 슬라이더'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<MediaProgressBar>(find.byType(MediaProgressBar))
          .map((sample) => sample.preset),
      MediaProgressStyle.values,
    );
    expect(find.text('0:49'), findsNWidgets(MediaProgressStyle.values.length));
    await tester.tap(find.text('캡슐 채움'));
    await tester.pumpAndSettle();
    final restored = WidgetLayout.fromJson(item.toJson());
    expect(MediaProgressStyle.of(restored.style), MediaProgressStyle.capsule);
    expect(MediaProgressStyle.of({}), MediaProgressStyle.standard);
    expect(
      MediaProgressStyle.of({'progressStyle': 'future'}),
      MediaProgressStyle.standard,
    );

    await tester.tap(find.text('캡슐 채움'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('기본 슬라이더'));
    await tester.pumpAndSettle();
    expect(item.style[MediaProgressStyle.styleKey], isNull);
  });

  testWidgets('every progress style shows time and sends one seek per drag', (
    tester,
  ) async {
    final commands = <Command>[];
    Future<void> render(
      MediaProgressStyle preset, {
      int duration = 100000,
      bool seekable = true,
      Bounds bounds = const Bounds(x: 0, y: 0, width: 360, height: 68),
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelCanvas(
            canvas: const CanvasSize(width: 800, height: 600),
            panel: Panel(
              id: 'media',
              title: '미디어',
              widgets: [
                WidgetLayout(
                  id: 'progress',
                  type: 'mediaProgress',
                  bounds: bounds,
                  style: {MediaProgressStyle.styleKey: preset.name},
                  binding: const {'feature': 'media', 'field': 'timeline'},
                ),
              ],
            ),
            states: {
              'media': {
                'sessionId': 12,
                'controls': {'seek': seekable},
                'timeline': {
                  'anchorAtMs': 0,
                  'positionMs': 27000,
                  'durationMs': duration,
                  'playing': false,
                  'rate': 1.0,
                },
              },
            },
            loadImage: (_) async => null,
            sendCommand: (command) {
              commands.add(command);
              return true;
            },
          ),
        ),
      ),
    );

    final slider = find.byType(Slider);
    for (final (index, preset) in MediaProgressStyle.values.indexed) {
      await render(preset);
      expect(find.text('0:27'), findsOneWidget);
      expect(find.text('1:40'), findsOneWidget);
      final elapsed = tester.getCenter(find.text('0:27'));
      final track = tester.getRect(slider);
      if (preset == MediaProgressStyle.stacked) {
        expect(elapsed.dy, lessThan(track.top));
      } else {
        expect(elapsed.dx, lessThan(track.left));
      }
      final gesture = await tester.startGesture(track.center);
      await gesture.moveBy(Offset(track.width / 4, 0));
      await tester.pump();
      expect(commands, hasLength(index));
      expect(find.text('0:27'), findsNothing);
      await gesture.up();
      await tester.pump();
      expect(commands, hasLength(index + 1));
      expect(commands.last.name, 'media.seek');
      expect(commands.last.args['sessionId'], 12);
      expect(commands.last.args['positionMs'], inInclusiveRange(70000, 90000));

      await render(
        preset,
        seekable: false,
        bounds: const Bounds(x: 0, y: 0, width: 85, height: 18),
      );
      expect(tester.widget<Slider>(slider).onChanged, isNull);
      expect(find.text('1:40'), findsOneWidget);
      await tester.tap(slider);
      expect(commands, hasLength(index + 1));
      expect(tester.takeException(), isNull);
    }

    await render(MediaProgressStyle.stacked, duration: 0);
    expect(find.text('—'), findsOneWidget);
    expect(tester.widget<Slider>(slider).onChanged, isNull);
  });
}
