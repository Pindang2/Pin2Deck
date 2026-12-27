import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets('legacy favorite can be assigned an independent trigger target', (
    tester,
  ) async {
    var item = templateFor('discordFavoriteSound', null);
    final requests = <JsonObject>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return EditorInspector(
                item: item,
                onChanged: (value) => setState(() => item = value),
                onImage: () {},
                onAction: () {},
                legacyFavoriteName: '기존 즐겨찾기',
                discordCatalog: (args) async {
                  requests.add(args);
                  return {
                    'status': 'ready',
                    'items': switch (args['kind']) {
                      'sound' => [
                        {
                          'id': '1',
                          'name': '박수',
                          'guild': '5',
                          'guildName': '서버 A',
                        },
                        {
                          'id': '2',
                          'name': '알림',
                          'guild': '6',
                          'guildName': '서버 B',
                        },
                      ],
                      'voice' => [
                        {'id': '3', 'name': '테스트 음성', 'guildName': '서버 A'},
                      ],
                      _ => [
                        {'id': '4', 'name': '공지사항', 'guildName': '서버 A'},
                      ],
                    },
                  };
                },
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('기존 즐겨찾기'), findsOneWidget);
    expect(find.text('데이터 연결'), findsNothing);
    await tester.tap(find.text('동작 선택'));
    await tester.pumpAndSettle();
    expect(find.text('서버 A'), findsOneWidget);
    expect(find.text('서버 B'), findsOneWidget);
    await tester.tap(find.text('음성 채널 참가'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '테스트');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(requests.last['search'], '테스트');
    expect(find.text('테스트 음성'), findsOneWidget);
    await tester.tap(find.text('채널 표시'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('공지사항'));
    await tester.pumpAndSettle();

    expect(item.type, 'discordTrigger');
    final stored = WidgetLayout.fromJson(item.toJson());
    final action = DiscordTriggerAction.fromJson(stored.style['discordAction']);
    expect(action?.kind, DiscordTriggerKind.text);
    expect(action?.id, '4');
    expect(find.text('공지사항'), findsOneWidget);
  });

  testWidgets('trigger asks before moving an ongoing voice call', (
    tester,
  ) async {
    final commands = <Command>[];
    final item = templateFor('discordTrigger', null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelCanvas(
            canvas: const CanvasSize(width: 400, height: 300),
            panel: Panel(
              id: 'main',
              title: 'Main',
              widgets: [
                WidgetLayout(
                  id: 'voice',
                  type: item.type,
                  bounds: item.bounds,
                  style: const {
                    'discordAction': {
                      'kind': 'voice',
                      'id': '2',
                      'name': '다른 채널',
                    },
                  },
                  binding: item.binding,
                ),
              ],
            ),
            states: const {
              'discord': {'status': 'connected', 'channelId': '1'},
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
    await tester.tap(find.text('다른 채널'));
    await tester.pumpAndSettle();
    expect(commands, isEmpty);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(commands, isEmpty);
    await tester.tap(find.text('다른 채널'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이동'));
    await tester.pumpAndSettle();
    expect(commands.single.name, 'discord.trigger');
    expect(commands.single.args, {
      'panelId': 'main',
      'widgetId': 'voice',
      'fromChannelId': '1',
    });
  });
}
