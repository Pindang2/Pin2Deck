import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets('editing the member slider width keeps the percentage aligned', (
    tester,
  ) async {
    const canvas = CanvasSize(width: 520, height: 360);
    var item = const WidgetLayout(
      id: 'members',
      type: 'discordMembers',
      bounds: Bounds(x: 0, y: 0, width: 520, height: 360),
      style: {},
      binding: {'feature': 'discord', 'field': 'members'},
    );
    Panel panel() => Panel(id: 'voice', title: 'Discord', widgets: [item]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Row(
              children: [
                SizedBox(
                  width: 260,
                  child: EditorInspector(
                    item: item,
                    onChanged: (next) => setState(() => item = next),
                    onImage: () {},
                    onAction: () {},
                  ),
                ),
                Expanded(
                  child: PanelCanvas(
                    canvas: canvas,
                    panel: panel(),
                    loadImage: (_) async => null,
                    states: const {
                      'discord': {
                        'status': 'connected',
                        'members': [
                          {'id': 'guest', 'name': '참여자', 'volume': 100},
                          {'id': 'self', 'name': '나', 'self': true},
                        ],
                      },
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final adjustment = find.descendant(
      of: find.byType(EditorInspector),
      matching: find.byType(Slider),
    );
    final track = find.descendant(
      of: find.byType(PanelCanvas),
      matching: find.byType(Slider),
    );
    final defaultWidth = tester.getSize(track).width;
    final valuePosition = tester.getTopRight(find.text('100%'));
    expect(tester.widget<Slider>(adjustment).value, 55);
    expect(defaultWidth, greaterThan(242 - 55));
    expect(find.text('내 계정'), findsOneWidget);

    await tester.drag(adjustment, const Offset(190, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(track).width, greaterThan(defaultWidth));
    expect(tester.getTopRight(find.text('100%')), valuePosition);
    final widestWithName = tester.getSize(track).width;
    final nameChip = find.widgetWithText(FilterChip, '이름');
    await tester.tap(nameChip);
    await tester.pumpAndSettle();
    expect(tester.getSize(track).width, greaterThan(widestWithName));
    expect(
      (tester.getTopRight(find.text('100%')) - valuePosition).distance,
      lessThan(.001),
    );
    expect(adjustment, findsNothing);
    await tester.tap(nameChip);
    await tester.pumpAndSettle();
    expect(tester.getSize(track).width, widestWithName);

    final saved = Layout.fromJson(
      jsonDecode(jsonEncode(Layout(canvas: canvas, panels: [panel()]).toJson()))
          as JsonObject,
    );
    expect(
      saved.panels.single.widgets.single.style[DiscordMemberLayout
          .sliderWidthKey],
      75,
    );

    await tester.tap(find.text('프로필 사진'));
    await tester.pumpAndSettle();
    expect(find.text('참'), findsOneWidget);
    await tester.tap(find.text('음량 숫자'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsNothing);
    expect(track, findsOneWidget);
    final viewChoice = find.byType(DropdownButton<DiscordMemberView>);
    await tester.tap(viewChoice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('격자').last);
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('음량 슬라이더 폭'), findsNothing);
    await tester.tap(viewChoice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('확장된 목록').last);
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsNothing);
    expect(DiscordMemberLayout.view(item.style), DiscordMemberView.expanded);
    expect(item.style[DiscordMemberLayout.viewKey], 'vertical');
    await tester.tap(find.text('음량 페이더'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('음량 숫자'));
    await tester.pumpAndSettle();
    expect(track, findsNothing);
    expect(find.text('100%'), findsOneWidget);
    final visibility = WidgetLayout.fromJson(
      jsonDecode(jsonEncode(item.toJson())) as JsonObject,
    );
    expect(
      DiscordMemberLayout.fields(visibility.style),
      containsAll([DiscordMemberField.avatar, DiscordMemberField.volume]),
    );
    expect(
      DiscordMemberLayout.fields(visibility.style),
      isNot(contains(DiscordMemberField.fader)),
    );

    await tester.tap(viewChoice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('세로 목록').last);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(nameChip).onSelected, isNull);
    expect(tester.widget<FilterChip>(nameChip).selected, isFalse);
    expect(find.text('참여자'), findsNothing);
    expect(item.style[DiscordMemberLayout.viewKey], 'verticalFaders');
    await tester.tap(viewChoice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('확장된 목록').last);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(nameChip).selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'vertical faders send an increase on up drag and scroll across members',
    (tester) async {
      final commands = <Command>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 300,
                child: PanelCanvas(
                  canvas: const CanvasSize(width: 360, height: 300),
                  panel: const Panel(
                    id: 'voice',
                    title: 'Discord',
                    widgets: [
                      WidgetLayout(
                        id: 'members',
                        type: 'discordMembers',
                        bounds: Bounds(x: 0, y: 0, width: 360, height: 300),
                        style: {
                          'memberView': 'verticalFaders',
                          'memberFields': ['avatar', 'name', 'fader', 'volume'],
                        },
                        binding: {'feature': 'discord', 'field': 'members'},
                      ),
                    ],
                  ),
                  loadImage: (_) async => null,
                  states: {
                    'discord': {
                      'status': 'connected',
                      'members': [
                        for (var i = 0; i < 12; i++)
                          {'id': 'guest$i', 'name': 'Guest $i', 'volume': 100},
                      ],
                    },
                  },
                  sendCommand: (command) {
                    commands.add(command);
                    return true;
                  },
                ),
              ),
            ),
          ),
        ),
      );

      final row = find.byKey(const ValueKey(DiscordMemberView.vertical));
      expect(tester.widget<ListView>(row).scrollDirection, Axis.horizontal);
      final first = find.byKey(const ValueKey('guest0'));
      final thumb = find.descendant(of: first, matching: find.byType(Slider));
      final photo = find.descendant(
        of: first,
        matching: find.byIcon(Icons.person_outline),
      );
      final amount = find.descendant(of: first, matching: find.text('100%'));
      expect(find.text('Guest 0'), findsNothing);
      expect(tester.getCenter(photo).dy, lessThan(tester.getCenter(thumb).dy));
      expect(
        tester.getCenter(amount).dy,
        greaterThan(tester.getCenter(thumb).dy),
      );

      await tester.drag(thumb, const Offset(0, -55));
      await tester.pumpAndSettle();
      expect(commands.single.name, 'discord.participantVolume');
      expect(commands.single.args['userId'], 'guest0');
      expect(commands.single.args['volume'], greaterThan(100));
      final scrollable = find.descendant(
        of: row,
        matching: find.byType(Scrollable),
      );
      await tester.drag(row, const Offset(-230, 0));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
      );
      expect(commands, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  test('accepts previous layouts and constrains stored percentages', () {
    final key = DiscordMemberLayout.sliderWidthKey;
    expect(DiscordMemberLayout.sliderWidthPercent({}), 55);
    expect(DiscordMemberLayout.sliderWidthPercent({key: 200}), 75);
    expect(DiscordMemberLayout.sliderWidthPercent({key: -1}), 30);
    expect(DiscordMemberLayout.sliderWidthPercent({key: double.nan}), 55);
  });
}
