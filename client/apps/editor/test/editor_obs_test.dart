import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_obs_action.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  test('OBS template scales to the shared canvas and guards outputs', () {
    final template = obsPanelTemplate(
      const CanvasSize(width: 640, height: 316),
    );
    final preview = template.widgets.firstWhere(
      (item) => item.type == ObsWidget.preview,
    );
    expect(preview.bounds.width, 340);
    expect(metricBindingOf(preview)?.feature, ObsWidget.previewFeature);
    final actions = template.widgets
        .map((item) => ObsAction.fromJson(item.style[ObsAction.styleKey]))
        .whereType<ObsAction>();
    expect(
      actions.where((action) => action.hold).map((action) => action.kind),
      [ObsActionKind.record, ObsActionKind.stream],
    );
  });

  testWidgets('OBS picker preserves a scene item and its collection', (
    tester,
  ) async {
    ObsAction? saved;
    const target = ObsAction(
      kind: ObsActionKind.visibility,
      target: 'Camera',
      scene: 'Scene B',
      itemId: 42,
      group: true,
      collection: 'Test collection',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = (await showDialog<ObsActionSelection>(
                    context: context,
                    builder: (_) => EditorObsActionDialog(
                      current: target,
                      catalog: () async => {
                        'status': 'connected',
                        'capabilities': ['visibility'],
                        'collection': 'Different collection',
                        'items': [
                          {
                            'target': 'Camera',
                            'scene': 'Scene B',
                            'itemId': 52,
                            'group': true,
                          },
                        ],
                      },
                    ),
                  ))?.action;
                },
                child: const Text('Open'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(saved?.toJson(), target.toJson());
  });

  testWidgets(
    'recording requires a complete hold and sends a saved widget reference',
    (tester) async {
      final commands = <Command>[];
      final widget = WidgetLayout(
        id: 'record',
        type: ObsWidget.button,
        bounds: const Bounds(x: 0, y: 0, width: 240, height: 120),
        style: {
          ObsAction.styleKey: const ObsAction(
            kind: ObsActionKind.record,
            hold: true,
          ).toJson(),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                height: 120,
                child: PanelCanvas(
                  canvas: const CanvasSize(width: 240, height: 120),
                  panel: Panel(id: 'obs', title: 'OBS', widgets: [widget]),
                  states: const {
                    'obs': {
                      'status': 'connected',
                      'capabilities': ['record'],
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
          ),
        ),
      );
      final record = find.byIcon(Icons.fiber_manual_record);
      await tester.tap(record);
      await tester.pump(const Duration(seconds: 6));
      expect(commands, isEmpty);

      final gesture = await tester.startGesture(tester.getCenter(record));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 4900));
      expect(commands, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      expect(commands.single.name, 'obs.run');
      expect(commands.single.args, {
        'panelId': 'obs',
        'widgetId': 'record',
        'heldMs': 5000,
      });
      await gesture.up();
      await tester.pumpAndSettle();
    },
  );
}
