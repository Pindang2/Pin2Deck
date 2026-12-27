import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

const _canvas = CanvasSize(width: 400, height: 200);
const _card = WidgetLayout(
  id: 'card',
  type: 'shape',
  bounds: Bounds(x: 10, y: 10, width: 240, height: 120),
  style: {'fill': '#21332D'},
);

void main() {
  test('default, full-bleed and resized rectangles resolve safe radii', () {
    const background = WidgetLayout(
      id: 'base',
      type: 'background',
      bounds: Bounds(x: 0, y: 0, width: 400, height: 200),
      style: {},
    );
    expect(background.cornerRadius(_canvas), 0);
    expect(background.copyWith(bounds: _card.bounds).cornerRadius(_canvas), 24);
    expect(
      background.copyWith(style: {'cornerRadius': 42}).cornerRadius(_canvas),
      42,
    );
    expect(_card.cornerRadius(_canvas), 24);
    expect(
      _card.copyWith(style: {'cornerRadius': -15}).cornerRadius(_canvas),
      0,
    );
    expect(
      _card.copyWith(style: {'cornerRadius': 'bad'}).cornerRadius(_canvas),
      24,
    );
    final resized = _card.copyWith(
      bounds: const Bounds(x: 0, y: 0, width: 30, height: 60),
      style: {'cornerRadius': 52},
    );
    expect(resized.cornerRadius(_canvas), 15);
    expect(resized.copyWith(bounds: _card.bounds).cornerRadius(_canvas), 52);
  });

  testWidgets('corners scale with the canvas and survive ellipse and save', (
    tester,
  ) async {
    var item = _card;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Row(
              children: [
                SizedBox(
                  width: 240,
                  child: EditorInspector(
                    item: item,
                    canvas: _canvas,
                    onChanged: (next) => setState(() => item = next),
                    onImage: () {},
                    onAction: () {},
                  ),
                ),
                SizedBox(
                  width: 200,
                  height: 100,
                  child: PanelCanvas(
                    canvas: _canvas,
                    panel: Panel(id: 'panel', title: 'Test', widgets: [item]),
                    loadImage: (_) async => null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final slider = find.byType(Slider);
    final card = find.byKey(const ValueKey('card'));
    final clip = find.descendant(of: card, matching: find.byType(ClipRRect));
    BorderRadiusGeometry corners() =>
        tester.widget<ClipRRect>(clip).borderRadius;
    expect(corners(), BorderRadius.circular(12));
    expect(tester.widget<Slider>(slider).max, 60);
    await tester.drag(slider, const Offset(220, 0));
    await tester.pumpAndSettle();
    expect(corners(), BorderRadius.circular(30));
    Future<void> choose(String shape) async {
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(shape).last);
      await tester.pumpAndSettle();
    }

    await choose('타원');
    expect(slider, findsNothing);
    expect(
      find.descendant(of: card, matching: find.byType(ClipOval)),
      findsOneWidget,
    );
    await choose('사각형');
    expect(corners(), BorderRadius.circular(30));
    await tester.drag(slider, const Offset(-220, 0));
    await tester.pumpAndSettle();
    expect(clip, findsNothing);
    final saved = WidgetLayout.fromJson(
      jsonDecode(jsonEncode(item)) as JsonObject,
    );
    expect(saved.cornerRadius(_canvas), 0);
    expect(saved.style['fill'], '#21332D');
  });
}
