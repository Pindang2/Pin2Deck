import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  test('saved values and Discord volumes keep identity and placement', () {
    const bounds = Bounds(x: 11, y: 22, width: 210, height: 70);
    const layer = WidgetLayer(groupId: 'group', locked: true);
    final value = WidgetLayout.fromJson({
      'id': 'memory',
      'type': 'value',
      'bounds': bounds.toJson(),
      'layer': layer.toJson(),
      'style': {
        'label': 'RAM',
        'format': 'gib',
        'totalField': 'memoryTotalBytes',
      },
      'binding': {'feature': 'sysinfo', 'field': 'memoryUsedBytes'},
    });
    expect(value.type, 'text');
    expect(value.id, 'memory');
    expect(value.style['totalField'], 'memoryTotalBytes');
    expect(value.style['format'], 'gib');
    expect(value.bounds.toJson(), bounds.toJson());
    expect(value.layer.toJson(), layer.toJson());
    final output = WidgetLayout.fromJson({
      ...value.toJson(),
      'id': 'output',
      'type': 'discordOutputVolume',
      'style': {'accent': '#FF0000'},
      'binding': {'feature': 'discord', 'field': 'outputVolume'},
    });
    expect(output.type, 'slider');
    expect(output.binding?['field'], 'outputVolume');
    expect(output.bounds.toJson(), bounds.toJson());
    expect(output.layer.toJson(), layer.toJson());
    expect(output.style['accent'], '#FF0000');
  });

  testWidgets('text connects through tabs and displays the selected format', (
    tester,
  ) async {
    var item = templateFor('text', null);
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
                    onChanged: (value) => setState(() => item = value),
                    onImage: () {},
                    onAction: () {},
                  ),
                ),
                Expanded(
                  child: PanelCanvas(
                    canvas: const CanvasSize(width: 400, height: 250),
                    panel: Panel(id: 'p', title: 'P', widgets: [item]),
                    loadImage: (_) async => null,
                    states: const {
                      'sysinfo': {'cpuPercent': 42.3},
                      'discord': {'ping': 38.4},
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('연결 없음'));
    await tester.pumpAndSettle();
    expect(find.text('PC 정보'), findsOneWidget);
    expect(find.text('미디어'), findsOneWidget);
    expect(find.text('Discord'), findsOneWidget);
    expect(find.text('디스크 목록'), findsNothing);
    await tester.tap(find.text('CPU 사용률'));
    await tester.pumpAndSettle();
    expect(item.binding?['field'], 'cpuPercent');
    expect(find.text('42.3%'), findsOneWidget);

    await tester.tap(find.text('CPU 사용률'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discord'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('핑'));
    await tester.pumpAndSettle();
    expect(item.binding, {'feature': 'discord', 'field': 'ping'});
    expect(find.text('38 ms'), findsOneWidget);
  });

  testWidgets('sliders and images only offer compatible connections', (
    tester,
  ) async {
    WidgetLayout? saved;
    Future<void> show(String type) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EditorInspector(
            key: ValueKey(type),
            item: templateFor(type, null),
            onChanged: (item) => saved = item,
            onImage: () {},
            onAction: () {},
          ),
        ),
      ),
    );

    await show('slider');
    await tester.tap(find.text('Discord 입력 음량'));
    await tester.pumpAndSettle();
    expect(find.text('PC 정보'), findsNothing);
    await tester.tap(find.text('Discord 출력 음량'));
    await tester.pumpAndSettle();
    expect(saved?.type, 'slider');
    expect(saved?.binding?['field'], 'outputVolume');

    await show('image');
    await tester.tap(find.text('연결 없음'));
    await tester.pumpAndSettle();
    expect(find.text('Discord'), findsNothing);
    await tester.tap(find.text('앨범 아트'));
    await tester.pumpAndSettle();
    expect(saved?.type, 'image');
    expect(saved?.binding, {'feature': 'media', 'field': 'artHash'});
  });
}
