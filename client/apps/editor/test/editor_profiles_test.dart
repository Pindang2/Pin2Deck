import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_profiles.dart';
import 'package:pin2deck_editor/editor_rpc.dart';
import 'package:pin2deck_editor/editor_workspace.dart';
import 'package:pin2deck_editor/onboarding.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

Layout _stock(String name) => Layout.fromJson(
  jsonDecode(
        File(
          '../../../host/crates/server/assets/profiles/$name.json',
        ).readAsStringSync(),
      )
      as JsonObject,
);

class _TestHost {
  final messages = StreamController<String>();
  final rpc = EditorRpc(HostConnection(ClientRole.editor));
  final commands = <Command>[];
  bool accept = true;

  _TestHost() {
    rpc.connection.attachLocalRenderer(messages.stream, (frame) {
      final message = Message.fromJson(jsonDecode(frame) as JsonObject);
      if (message is! Command) return;
      commands.add(message);
      send(
        StateUpdate(
          feature: message.name,
          changes: {'requestId': message.args['requestId'], 'ok': accept},
        ),
      );
    });
    addTearDown(messages.close);
    addTearDown(rpc.connection.dispose);
  }

  void send(Message message) => messages.add(jsonEncode(message.toJson()));

  void activate(String id) {
    send(
      StateUpdate(
        feature: 'editor.profiles',
        changes: {
          'catalog': {
            'active': id,
            'entries': [
              {'id': 'main', 'name': '가로 버전'},
              {'id': 'portrait', 'name': '세로 버전'},
            ],
          },
        },
      ),
    );
    send(LayoutSnapshot(_stock(id == 'main' ? 'landscape' : 'portrait')));
  }
}

Future<_TestHost> _workspace(WidgetTester tester) async {
  final host = _TestHost();
  await tester.binding.setSurfaceSize(const Size(1280, 760));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: EditorWorkspace(rpc: host.rpc)),
    ),
  );
  host.activate('main');
  await tester.pumpAndSettle();
  return host;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
  // Let the RPC stream subscription finish cancellation outside FakeAsync.
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('About displays the version reported by the Windows runner', (
    tester,
  ) async {
    const channel = MethodChannel('pin2deck/editor-window');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return call.method == 'appVersion' ? '2.3.4' : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await _workspace(tester);
    await _tap(tester, find.byTooltip(tr('Settings')));
    await _tap(tester, find.text(tr('About')));
    expect(find.text(tr('Version {p0}', ['2.3.4'])), findsOneWidget);
  });

  testWidgets(
    'language picker preserves onboarding progress and unsaved panel edits',
    (tester) async {
      final host = _TestHost();
      final dispatcher = tester.platformDispatcher;
      dispatcher.localeTestValue = const Locale('ko', 'KR');
      addTearDown(dispatcher.clearLocaleTestValue);
      addTearDown(
        () => installDeckLanguage(
          'ko',
          File('../../packages/widgets/assets/l10n/ko.json').readAsStringSync(),
        ),
      );
      await tester.binding.setSurfaceSize(const Size(1280, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        await rootBundle.loadString(
          'packages/pin2deck_widgets/assets/l10n/ko.json',
        );
      });
      String? selected;
      var setup = true;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (_, update) => DeckSystemLanguage(
            languageOverride: selected,
            builder: (_) => MaterialApp(
              locale: deckLocale,
              supportedLocales: deckLocales,
              localizationsDelegates: deckDelegates,
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    Future<void> choose() async {
                      final option = await showDialog<String>(
                        context: context,
                        builder: (_) => DeckLanguageDialog(selected: selected),
                      );
                      if (option != null) {
                        update(
                          () => selected = option == DeckLanguageDialog.system
                              ? null
                              : option,
                        );
                      }
                    }

                    return setup
                        ? EditorOnboarding(
                            rpc: host.rpc,
                            onLanguage: choose,
                            onComplete: () => update(() => setup = false),
                          )
                        : EditorWorkspace(rpc: host.rpc, onLanguage: choose);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, find.text('시작하기'));
      await _tap(tester, find.text('언어'));
      expect(find.byType(RadioListTile<String>), findsNWidgets(17));
      await _tap(tester, find.text('English'));
      expect(find.text('Connect a device'), findsOneWidget);
      expect(deckLanguage, 'en');
      dispatcher.localeTestValue = const Locale('ja');
      await tester.pumpAndSettle();
      expect(deckLanguage, 'en');
      await _tap(tester, find.text('Skip for now'));
      host.activate('main');
      await tester.pumpAndSettle();
      final title = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == tr('Panel name'),
      );
      await tester.enterText(title, 'My custom panel');
      await tester.pumpAndSettle();
      expect(find.text('Unsaved changes'), findsOneWidget);
      dispatcher.localeTestValue = const Locale('ko', 'KR');
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Settings'));
      await _tap(tester, find.text('Language'));
      await _tap(tester, find.text('Cancel'));
      expect(selected, 'en');
      await _tap(tester, find.byTooltip('Settings'));
      await _tap(tester, find.text('Language'));
      await _tap(tester, find.text('System default'));
      expect(selected, isNull);
      expect(deckLanguage, 'ko');
      expect(find.text('저장 전 변경사항'), findsOneWidget);
      expect(
        tester.widget<TextField>(title).controller!.text,
        'My custom panel',
      );
      expect(find.byTooltip('설정'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final tag in deckLanguageTags) {
    testWidgets(
      '$tag editor and stock panels render using the bundled language',
      (tester) async {
        addTearDown(
          () => installDeckLanguage(
            'ko',
            File(
              '../../packages/widgets/assets/l10n/ko.json',
            ).readAsStringSync(),
          ),
        );
        await tester.runAsync(() => loadDeckLanguage(tag));
        expect(deckLanguage, tag);
        expect(tr('Save') == 'Save', tag == 'en');
        final host = await _workspace(tester);
        expect(find.text(tr('PC info')), findsWidgets);
        expect(find.text(tr('Landscape profile')), findsWidgets);
        host.activate('portrait');
        await tester.pumpAndSettle();
        expect(find.text(tr('Portrait profile')), findsWidgets);
        await tester.binding.setSurfaceSize(
          const Size(800 / 1.625, 1137 / 1.625),
        );
        final layout = _stock('portrait');
        for (final panel in layout.panels) {
          await tester.pumpWidget(
            MaterialApp(
              locale: deckLocale,
              supportedLocales: deckLocales,
              localizationsDelegates: deckDelegates,
              home: Scaffold(
                body: PanelCanvas(
                  canvas: layout.canvas,
                  panel: panel,
                  loadImage: (_) async => null,
                  audioDevices: layout.audioDevices,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: panel.id);
        }
      },
    );
  }

  testWidgets('one rectangle slider drag is a single undoable profile edit', (
    tester,
  ) async {
    await _workspace(tester);
    await _tap(tester, find.text('도형').first);
    final slider = find.byType(Slider);
    double radius() => tester.widget<Slider>(slider).value;
    expect(radius(), 24);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    final dragged = radius();
    expect(dragged, greaterThan(24));
    await gesture.up();
    await tester.pumpAndSettle();
    await _tap(tester, find.byIcon(Icons.undo_rounded));
    expect(radius(), 24);
    expect(find.text('저장됨'), findsOneWidget);
    await _tap(tester, find.byIcon(Icons.redo_rounded));
    expect(radius(), dragged);
    await _tap(tester, find.byTooltip('모서리 반경 초기화'));
    expect(radius(), 24);
  });

  testWidgets(
    'live display geometry follows the matching phone without editing the profile',
    (tester) async {
      final host = await _workspace(tester);
      host.activate('portrait');
      const portrait = {
        'width': 800,
        'height': 1137,
        'devicePixelRatio': 1.625,
        'textScale': 1.15,
        'panelZoom': 1.0,
      };
      Future<void> sendDisplays(List<JsonObject> displays) async {
        host.send(
          StateUpdate(
            feature: 'editor.viewports',
            changes: {'displays': displays},
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('저장됨'), findsOneWidget);
      }

      await sendDisplays([
        {...portrait, 'width': 1280, 'height': 632},
        portrait,
      ]);
      final canvas = find.byType(PanelCanvas);
      const pixels = Size(800, 1137);
      expect(tester.getSize(canvas), pixels / 1.625);
      expect(MediaQuery.devicePixelRatioOf(tester.element(canvas)), 1.625);
      final origin = tester.getTopLeft(canvas);
      await sendDisplays([
        {...portrait, 'panelZoom': 1.25},
      ]);
      expect(tester.getSize(canvas).height, closeTo(1137 * 1.25 / 1.625, .001));
      expect((tester.getTopLeft(canvas) - origin).distance, lessThan(.001));
      await sendDisplays([]);
      expect(tester.getSize(canvas), pixels);
    },
  );

  testWidgets('onboarding can switch the host before pairing', (tester) async {
    final host = _TestHost();
    await tester.pumpWidget(
      MaterialApp(
        home: EditorOnboarding(
          rpc: host.rpc,
          profiles: const EditorProfiles('main', {
            'main': '가로 버전',
            'portrait': '세로 버전',
          }),
          onComplete: () {},
        ),
      ),
    );
    await _tap(tester, find.text('시작하기'));
    await _tap(tester, find.text('세로 버전'));
    expect(host.commands.single.name, 'editor.profiles.change');
    expect(host.commands.single.args['profileId'], 'main');
    expect(host.commands.single.args['change'], {
      'operation': 'switch',
      'id': 'portrait',
    });
  });

  testWidgets(
    'cancel and failed switches preserve drafts, switching clears undo',
    (tester) async {
      final host = await _workspace(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'PC 정보'),
        '작업 중',
      );
      await tester.pumpAndSettle();
      Future<void> switchToPortrait() async {
        await _tap(tester, find.byTooltip('프로필 관리'));
        await _tap(tester, find.text('세로 버전'));
      }

      await switchToPortrait();
      await _tap(tester, find.text('취소'));
      expect(find.text('저장 전 변경사항'), findsOneWidget);
      expect(host.commands.last.name, 'editor.layout.templates');
      host.accept = false;
      await switchToPortrait();
      await _tap(tester, find.text('저장 안 함'));
      expect(find.text('저장 전 변경사항'), findsOneWidget);
      expect(find.textContaining('프로필을 변경하지 못했습니다.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      host.accept = true;
      await switchToPortrait();
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('저장'),
        ),
      );
      expect(
        host.commands[host.commands.length - 2].name,
        'editor.layout.save',
      );
      expect(host.commands[host.commands.length - 2].args['profileId'], 'main');
      expect(host.commands.last.name, 'editor.profiles.change');
      host.activate('portrait');
      await tester.pumpAndSettle();
      expect(host.rpc.profileId, 'portrait');
      expect(find.text('세로 버전'), findsOneWidget);
      expect(find.text('작업 중'), findsNothing);
      expect(find.text('저장됨'), findsOneWidget);
      final undo = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.undo_rounded),
      );
      expect(undo.onPressed, isNull);
    },
  );

  testWidgets(
    'new profile offers the current dashboard and both stock layouts',
    (tester) async {
      final host = await _workspace(tester);
      await _tap(tester, find.byTooltip('프로필 관리'));
      await _tap(tester, find.text('새 프로필'));
      expect(find.text('가로 버전으로 시작'), findsOneWidget);
      expect(find.text('세로 버전으로 시작'), findsOneWidget);
      await _tap(tester, find.text('현재 프로필 복제'));
      final input = find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.byType(TextField),
      );
      await tester.enterText(input, '가로 버전');
      await _tap(tester, find.text('만들고 전환'));
      expect(find.text('같은 이름의 프로필이 있습니다.'), findsOneWidget);
      await tester.enterText(input, '작업용');
      await _tap(tester, find.text('만들고 전환'));
      expect(host.commands.last.args['change'], {
        'operation': 'create',
        'name': '작업용',
        'source': 'current',
      });
    },
  );

  testWidgets('a remote switch cannot save a draft into a different profile', (
    tester,
  ) async {
    final host = await _workspace(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'PC 정보'),
      '보류한 편집',
    );
    host.activate('portrait');
    await tester.pumpAndSettle();
    expect(find.text('프로필 변경됨'), findsOneWidget);
    expect(host.rpc.profileId, 'main');
    expect(find.text('보류한 편집'), findsWidgets);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '저장'))
          .onPressed,
      isNull,
    );
    await _tap(tester, find.byTooltip('변경 취소 (마지막 저장 시점으로 되돌리기)'));
    expect(host.rpc.profileId, 'portrait');
    expect(find.text('보류한 편집'), findsNothing);
    expect(find.text('세로 버전'), findsOneWidget);
  });

  testWidgets(
    'rename and delete target the selected profile, delete needs confirmation',
    (tester) async {
      final host = await _workspace(tester);
      await _tap(tester, find.byTooltip('프로필 관리'));
      await _tap(tester, find.byTooltip('가로 버전 프로필 옵션'));
      final delete = tester.widget<PopupMenuItem<String>>(
        find.widgetWithText(PopupMenuItem<String>, '삭제'),
      );
      expect(delete.enabled, isFalse);
      await _tap(tester, find.text('이름 바꾸기'));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog).last,
          matching: find.byType(TextField),
        ),
        '데스크',
      );
      await _tap(tester, find.text('이름 바꾸기'));
      expect(host.commands.last.args['change'], {
        'operation': 'rename',
        'id': 'main',
        'name': '데스크',
      });
      await _tap(tester, find.byTooltip('프로필 관리'));
      await _tap(tester, find.byTooltip('세로 버전 프로필 옵션'));
      await _tap(tester, find.text('삭제'));
      expect(find.text('프로필 삭제'), findsOneWidget);
      expect(
        host.commands.last.args['change'],
        containsPair('operation', 'rename'),
      );
      await _tap(tester, find.text('삭제'));
      expect(host.commands.last.args['change'], {
        'operation': 'delete',
        'id': 'portrait',
      });
    },
  );

  testWidgets('portrait Discord percentages fit with enlarged Android text', (
    tester,
  ) async {
    const density = 1.625;
    final layout = _stock('portrait');
    await tester.binding.setSurfaceSize(
      const Size(800 / density, 1137 / density),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.textScaleFactorTestValue = 1.15;
    addTearDown(dispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(() async {
      final font = FontLoader(AppFonts.family)
        ..addFont(
          rootBundle.load(
            'packages/pin2deck_widgets/assets/fonts/PretendardJPVariable.ttf',
          ),
        );
      await font.load();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: AppFonts.family),
        home: Scaffold(
          body: PanelCanvas(
            canvas: layout.canvas,
            panel: layout.panels.singleWhere((panel) => panel.id == 'discord'),
            loadImage: (_) async => null,
            states: const {
              'discord': {
                'status': 'connected',
                'inputVolume': 100,
                'outputVolume': 200,
              },
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['100%', '200%']) {
      final text = tester.renderObject<RenderParagraph>(find.text(label));
      expect(text.didExceedMaxLines, isFalse, reason: label);
    }
  });

  testWidgets('stock panels render at the Toss Front display scale', (
    tester,
  ) async {
    const scale = 1.625;
    final layout = _stock('portrait');
    await tester.binding.setSurfaceSize(const Size(800 / scale, 1137 / scale));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final panel in layout.panels) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PanelCanvas(
              canvas: layout.canvas,
              panel: panel,
              loadImage: (_) async => null,
              audioDevices: layout.audioDevices,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: panel.id);
    }
  });
}
