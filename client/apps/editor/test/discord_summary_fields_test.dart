import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

const legacyLayout = Layout(
  canvas: CanvasSize(width: 1280, height: 632),
  panels: [
    Panel(
      id: 'discord',
      title: 'Discord',
      widgets: [
        WidgetLayout(
          id: 'voice-header',
          type: 'discordSummary',
          bounds: Bounds(x: 70, y: 52, width: 1134, height: 87),
          style: {},
          binding: {'feature': 'discord', 'field': 'status'},
        ),
        WidgetLayout(
          id: 'voice-header-ping',
          type: 'text',
          bounds: Bounds(x: 70, y: 180, width: 320, height: 80),
          style: {'text': '기존 텍스트'},
        ),
      ],
    ),
  ],
);

void main() {
  test(
    'legacy summaries split once into four individually editable fields',
    () {
      final layout = legacyLayout.splitDiscordWidgets();
      final widgets = layout.panels.single.widgets;
      expect(widgets.take(4).map((item) => item.binding?['field']), [
        'channel',
        'guild',
        'ping',
        'hostname',
      ]);
      expect(widgets.take(4).map((item) => item.type), everyElement('text'));
      expect(widgets.map((item) => item.id).toSet(), hasLength(5));
      expect(widgets.last, same(legacyLayout.panels.single.widgets.last));
      expect(layout.splitDiscordWidgets(), same(layout));
      expect(layout.canvas, same(legacyLayout.canvas));
      expect(widgets.take(4).map(widgetTypeTitle), [
        'Discord 채널명',
        'Discord 서버명',
        'Discord 핑',
        'Discord 음성 서버 주소',
      ]);
      expect(templateFor('text', null).type, 'text');
      for (final field in DiscordSummaryField.values) {
        expect(widgetTitles['discord.${field.name}'], isNull);
      }
    },
  );

  testWidgets('the four fields render live state at different positions', (
    tester,
  ) async {
    final layout = legacyLayout.splitDiscordWidgets();
    Future<void> show(JsonObject discord) => tester.pumpWidget(
      MaterialApp(
        home: PanelCanvas(
          canvas: layout.canvas,
          panel: layout.panels.single,
          loadImage: (_) async => null,
          states: {'discord': discord},
        ),
      ),
    );

    await show({
      'status': 'connected',
      'channel': '테스트 채널',
      'guild': '테스트 서버',
      'ping': 38.3,
      'hostname': 'voice.example.test',
      'region': '테스트 리전',
    });
    final channel = tester.getRect(find.text('테스트 채널'));
    final guild = tester.getRect(find.text('테스트 서버'));
    final ping = tester.getRect(find.text('38 ms'));
    final host = tester.getRect(find.text('voice.example.test'));
    expect(channel.left, guild.left);
    expect(channel.top, lessThan(guild.top));
    expect(ping.right, host.right);
    expect(ping.top, lessThan(host.top));

    await show({'status': 'offline', 'region': '테스트 리전'});
    expect(find.text('Discord에 다시 연결하는 중'), findsOneWidget);
    expect(find.text('테스트 리전'), findsOneWidget);
    expect(find.text('38 ms'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
