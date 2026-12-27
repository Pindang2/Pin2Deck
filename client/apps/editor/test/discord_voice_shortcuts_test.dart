import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/src/discord_voice_shortcuts.dart';

void main() {
  testWidgets('soundboard page and search ignore an obsolete reply', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final commands = <Command>[];
    final catalog = ValueNotifier<JsonObject?>(null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<JsonObject?>(
            valueListenable: catalog,
            builder: (_, page, _) => Center(
              child: SizedBox(
                width: 310,
                height: 70,
                child: DiscordSoundboardButton(
                  channel: '123',
                  enabled: true,
                  favorite: null,
                  page: page,
                  scale: 1,
                  send: (command) {
                    commands.add(command);
                    return true;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('사운드보드'));
    await tester.pumpAndSettle();
    final first = commands.last;
    expect(first.name, 'discord.sounds');
    expect(first.args['page'], 0);
    JsonObject response(
      Command request,
      String name,
      int page,
      int pageCount,
    ) => {
      'requestId': request.args['requestId'],
      'status': 'ready',
      'page': page,
      'pageCount': pageCount,
      'sounds': [
        {'id': 'sound', 'name': name},
      ],
    };
    catalog.value = response(first, 'first result', 0, 24);
    await tester.pumpAndSettle();
    expect(find.text('first result'), findsOneWidget);
    await tester.tap(find.byTooltip('다음 소리 목록'));
    await tester.pumpAndSettle();
    final second = commands.last;
    expect(second.args['page'], 1);

    await tester.enterText(find.byType(TextField), 'server name');
    await tester.pump(const Duration(milliseconds: 260));
    final search = commands.last;
    expect(search.args['search'], 'server name');
    expect(search.args['page'], 0);
    catalog.value = response(second, 'obsolete result', 1, 24);
    await tester.pumpAndSettle();
    expect(find.text('obsolete result'), findsNothing);
    catalog.value = response(search, 'matching sound', 0, 1);
    await tester.pumpAndSettle();
    expect(find.text('matching sound'), findsOneWidget);
    await tester.tap(find.text('닫기'));
    await tester.pumpAndSettle();
  });

  testWidgets('push to talk stays held beyond the tooltip delay', (
    tester,
  ) async {
    final commands = <Command>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Center(
          child: SizedBox(
            width: 140,
            height: 60,
            child: PushToTalkButton(
              channel: '123',
              enabled: true,
              active: false,
              scale: 1,
              send: (command) {
                commands.add(command);
                return true;
              },
            ),
          ),
        ),
      ),
    );

    final touch = await tester.startGesture(
      tester.getCenter(find.byType(PushToTalkButton)),
    );
    await tester.pump(const Duration(milliseconds: 1500));

    expect(commands.length, greaterThan(3));
    expect(
      commands,
      everyElement(isA<Command>().having((c) => c.args['held'], 'held', true)),
    );
    await touch.up();
    await tester.pump();
    expect(commands.last.args, {'held': false});
  });
}
