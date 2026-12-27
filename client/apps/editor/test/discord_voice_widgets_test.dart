import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

const _legacy = Layout(
  canvas: CanvasSize(width: 800, height: 450),
  panels: [
    Panel(
      id: 'discord',
      title: 'Discord',
      widgets: [
        WidgetLayout(
          id: 'controls',
          type: 'discordControls',
          bounds: Bounds(x: 40, y: 60, width: 360, height: 120),
          style: {},
          binding: {'feature': 'discord', 'field': 'controls'},
        ),
        WidgetLayout(
          id: 'levels',
          type: 'discordLevels',
          bounds: Bounds(x: 50, y: 220, width: 340, height: 160),
          style: {},
          binding: {'feature': 'discord', 'field': 'levels'},
        ),
      ],
    ),
  ],
);

void main() {
  test('voice groups split into eight individual editor widgets', () {
    final layout = _legacy.splitDiscordWidgets();
    final widgets = layout.panels.single.widgets;

    expect(widgets.map((item) => item.type), [
      for (final voice in DiscordVoiceWidget.buttons) voice.type,
      'slider',
      'slider',
    ]);
    expect(widgets.map((item) => item.id).toSet(), hasLength(8));
    expect(widgets.first.id, 'controls');
    expect(widgets[6].id, 'levels');
    expect(widgets.map((item) => (item.bounds.x, item.bounds.y)), [
      (40, 60),
      (160, 60),
      (280, 60),
      (40, 120),
      (160, 120),
      (280, 120),
      (50, 220),
      (50, 300),
    ]);
    expect(widgets.take(6).map((item) => item.bounds.width), everyElement(120));
    expect(widgets.skip(6).map((item) => item.bounds.height), everyElement(80));
    expect(layout.splitDiscordWidgets(), same(layout));

    for (final voice in DiscordVoiceWidget.buttons) {
      expect(widgetTitles[voice.type], isNotNull);
      expect(templateFor(voice.type, null).binding, {
        'feature': 'discord',
        'field': voice.field,
      });
    }
    expect(widgetTitles['discordInputVolume'], isNull);
    expect(widgetTitles['discordOutputVolume'], isNull);
    expect(templateFor('slider', null).binding, {
      'feature': 'discord',
      'field': 'inputVolume',
    });
  });

  testWidgets('split controls dispatch their own Discord commands', (
    tester,
  ) async {
    final layout = _legacy.splitDiscordWidgets();
    final commands = <Command>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelCanvas(
            canvas: layout.canvas,
            panel: layout.panels.single,
            loadImage: (_) async => null,
            states: const {
              'discord': {
                'status': 'connected',
                'channelId': 'channel',
                'microphoneMuted': false,
                'headphonesMuted': false,
                'pushToTalkEnabled': true,
                'favoriteSound': {'name': '테스트 소리'},
                'inputVolume': 77,
                'outputVolume': 140,
              },
            },
            sendCommand: (command) {
              commands.add(command);
              return true;
            },
          ),
        ),
      ),
    );

    final input = find.descendant(
      of: find.byKey(const ValueKey('levels')),
      matching: find.byType(Slider),
    );
    final output = find.descendant(
      of: find.byKey(const ValueKey('levels-outputVolume')),
      matching: find.byType(Slider),
    );
    expect(tester.widget<Slider>(input).max, 100);
    expect(tester.widget<Slider>(output).max, 200);
    expect(find.text('77%'), findsOneWidget);
    expect(find.text('140%'), findsOneWidget);
    expect(find.text('눌러서 말하기'), findsOneWidget);
    expect(find.text('사운드보드'), findsOneWidget);

    await tester.tap(find.text('마이크 끄기'));
    await tester.tap(find.text('헤드셋 끄기'));
    await tester.tap(find.text('테스트 소리'));
    await tester.tap(input);
    await tester.tap(output);
    await tester.tap(find.text('채널 나가기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('나가기'));
    await tester.pumpAndSettle();

    expect(commands.map((command) => command.name), [
      'discord.microphone',
      'discord.headphones',
      'discord.playFavorite',
      'discord.inputVolume',
      'discord.outputVolume',
      'discord.leave',
    ]);
    expect(commands[2].args['channelId'], 'channel');
    expect(commands[3].args['volume'], closeTo(50, 2));
    expect(commands[4].args['volume'], closeTo(100, 3));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
