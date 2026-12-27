import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/action_settings.dart';
import 'package:pin2deck_editor/editor_rpc.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets('a legacy action can be extended and reordered as a macro', (
    tester,
  ) async {
    final rpc = _MacroRpc();
    addTearDown(rpc.connection.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActionSettings(rpc: rpc, buttonId: 'demo'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('버튼을 눌렀을 때'), findsOneWidget);
    expect(find.text('1. 단축키 입력'), findsOneWidget);

    await tester.tap(find.text('동작 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('대기').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '1.5');
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(find.text('2. 대기'), findsOneWidget);

    final order = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    order.onReorder(1, 0);
    await tester.pumpAndSettle();
    expect(find.text('1. 대기'), findsOneWidget);
    await tester.tap(find.text('동작 저장'));
    await tester.pumpAndSettle();
    expect(rpc.saved, {
      'type': 'macro',
      'steps': [
        {'type': 'wait', 'milliseconds': 1500},
        {
          'type': 'windows',
          'action': {
            'type': 'shortcut',
            'keys': ['CTRL', 'F2'],
          },
        },
      ],
    });
  });

  testWidgets(
    'runtime sources override the saved URL and bound image until reset',
    (tester) async {
      const panel = Panel(
        id: 'panel',
        title: 'Test',
        widgets: [
          WidgetLayout(
            id: 'web',
            type: 'webView',
            bounds: Bounds(x: 0, y: 0, width: 100, height: 100),
            style: {
              'webViewUrl': 'https://original.example/',
              'webViewZoomPercent': 70,
            },
          ),
          WidgetLayout(
            id: 'image',
            type: 'image',
            bounds: Bounds(x: 100, y: 0, width: 100, height: 100),
            style: {},
            binding: {'feature': 'media', 'field': 'artHash'},
          ),
        ],
      );
      final requested = <String>[];
      Future<void> render(JsonObject overrides) async {
        await tester.pumpWidget(
          MaterialApp(
            home: PanelCanvas(
              canvas: const CanvasSize(width: 200, height: 100),
              panel: panel,
              states: {
                'media': {'artHash': 'bound'},
                PanelCanvas.widgetOverridesFeature: overrides,
              },
              loadImage: (hash) async {
                requested.add(hash);
                return null;
              },
              webViewBuilder: (source) =>
                  Text('${source.url} ${source.zoomPercent}%'),
            ),
          ),
        );
        await tester.pump();
      }

      await render({});
      expect(find.text('https://original.example/ 70%'), findsOneWidget);
      expect(requested.last, 'bound');
      await render({
        'web': {'type': 'webUrl', 'url': 'https://new.example/'},
        'image': {'type': 'imageAsset', 'hash': 'override'},
      });
      expect(find.text('https://new.example/ 70%'), findsOneWidget);
      expect(requested.last, 'override');
      await render({});
      expect(find.text('https://original.example/ 70%'), findsOneWidget);
      expect(requested.last, 'bound');
    },
  );
}

class _MacroRpc extends EditorRpc {
  _MacroRpc() : super(HostConnection(ClientRole.editor));
  Object? saved;

  @override
  Future<JsonObject> request(String name, [JsonObject args = const {}]) async {
    if (name == 'editor.action.get') {
      return {
        'ok': true,
        'action': {
          'type': 'shortcut',
          'keys': ['CTRL', 'F2'],
        },
      };
    }
    if (name == 'editor.action.save') {
      saved = args['action'];
      return {'ok': true};
    }
    throw StateError(name);
  }
}
