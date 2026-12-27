import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets('the inspector previews every style and saves the chosen style', (
    tester,
  ) async {
    var item = templateFor('mediaTransport', null);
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

    await tester.tap(find.text('기본 아이콘'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<MediaTransportButtons>(find.byType(MediaTransportButtons))
          .map((sample) => sample.preset),
      MediaTransportStyle.values,
    );
    await tester.tap(find.text('닫기'));
    await tester.pumpAndSettle();
    expect(item.style[MediaTransportStyle.styleKey], isNull);

    await tester.tap(find.text('기본 아이콘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('연결형'));
    await tester.pumpAndSettle();
    final reloaded = WidgetLayout.fromJson(item.toJson());
    expect(
      MediaTransportStyle.of(reloaded.style),
      MediaTransportStyle.connected,
    );
    expect(MediaTransportStyle.of(const {}), MediaTransportStyle.standard);
    expect(
      MediaTransportStyle.of(const {'transportStyle': 'future'}),
      MediaTransportStyle.standard,
    );

    await tester.tap(find.text('연결형'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('기본 아이콘'));
    await tester.pumpAndSettle();
    expect(item.style[MediaTransportStyle.styleKey], isNull);
  });

  testWidgets('media buttons and touch targets scale with the widget bounds', (
    tester,
  ) async {
    final commands = <Command>[];
    Future<void> render(
      MediaTransportStyle preset, {
      bool playing = false,
      Bounds bounds = const Bounds(x: 0, y: 0, width: 122, height: 42),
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
                  id: 'transport',
                  type: 'mediaTransport',
                  bounds: bounds,
                  style: {MediaTransportStyle.styleKey: preset.name},
                  binding: const {'feature': 'media', 'field': 'controls'},
                ),
              ],
            ),
            states: {
              'media': {
                'sessionId': 12,
                'controls': {'previous': true, 'play': true, 'pause': true},
                'timeline': {
                  'anchorAtMs': 0,
                  'positionMs': 0,
                  'durationMs': 5000,
                  'playing': playing,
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

    for (final preset in MediaTransportStyle.values) {
      await render(preset);
      expect(
        tester
            .widget<MediaTransportButtons>(find.byType(MediaTransportButtons))
            .preset,
        preset,
      );
      final widgetBounds = tester.getRect(
        find.byKey(const ValueKey('transport')),
      );
      for (final icon in [
        Icons.skip_previous,
        Icons.play_arrow,
        Icons.skip_next,
      ]) {
        expect(
          widgetBounds.contains(tester.getCenter(find.byIcon(icon))),
          isTrue,
        );
      }
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == '다음 곡',
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('이전 곡'));
      await tester.tap(find.byTooltip('재생'));

      final icons = [Icons.skip_previous, Icons.play_arrow, Icons.skip_next];
      final playTarget = find.byTooltip('재생');
      await render(
        preset,
        bounds: const Bounds(x: 0, y: 0, width: 380, height: 120),
      );
      final mediumIcons = [
        for (final icon in icons) tester.getRect(find.byIcon(icon)).height,
      ];
      final mediumTarget = tester.getRect(playTarget);
      await render(
        preset,
        bounds: const Bounds(x: 0, y: 0, width: 760, height: 240),
      );
      for (final (index, icon) in icons.indexed) {
        expect(
          tester.getRect(find.byIcon(icon)).height,
          closeTo(2 * mediumIcons[index], .001),
          reason: preset.name,
        );
      }
      final largeTarget = tester.getRect(playTarget);
      expect(largeTarget.width, closeTo(2 * mediumTarget.width, .001));
      expect(largeTarget.height, closeTo(2 * mediumTarget.height, .001));
      await tester.tapAt(
        largeTarget.topCenter + Offset(0, largeTarget.height / 8),
      );
      expect(tester.takeException(), isNull);
    }
    await render(MediaTransportStyle.connected, playing: true);
    await tester.tap(find.byTooltip('일시정지'));
    expect(commands.map((command) => command.name), [
      for (final _ in MediaTransportStyle.values) ...[
        'media.previous',
        'media.play',
        'media.play',
      ],
      'media.pause',
    ]);
    expect(
      commands.map((command) => command.args['sessionId']),
      everyElement(12),
    );
  });
}
