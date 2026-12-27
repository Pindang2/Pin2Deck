import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_geometry.dart';
import 'package:pin2deck_editor/editor_layers.dart';

void main() {
  test(
    'snapping aligns the selection envelope and moves all items together',
    () {
      const first = Bounds(x: 20, y: 30, width: 40, height: 40);
      const second = Bounds(x: 110, y: 50, width: 70, height: 20);
      const start = Rect.fromLTRB(20, 30, 180, 70);
      final result = dragBounds(
        start: start,
        offset: const Offset(44, 19),
        canvas: const CanvasSize(width: 400, height: 300),
        neighbors: [const Rect.fromLTRB(227, 55, 270, 140)],
        resize: false,
        grid: true,
        alignmentTolerance: 8,
        minimumSize: const Size(1, 1),
      );
      expect(result.guides, (x: 227.0, y: 55.0));
      expect(
        widgetRect(transformWidget(first, start, result.bounds, resize: false)),
        const Rect.fromLTWH(67, 55, 40, 40),
      );
      expect(
        widgetRect(
          transformWidget(second, start, result.bounds, resize: false),
        ),
        const Rect.fromLTWH(157, 75, 70, 20),
      );
    },
  );

  test('resize snaps the moving edges and scales every selection member', () {
    const start = Rect.fromLTWH(20, 30, 100, 60);
    final result = dragBounds(
      start: start,
      offset: const Offset(97, 61),
      canvas: const CanvasSize(width: 400, height: 300),
      neighbors: const [],
      resize: true,
      grid: true,
      alignmentTolerance: 28,
      minimumSize: const Size(1, 1),
    );
    expect(result.guides, (x: 200.0, y: 150.0));
    expect(result.bounds, const Rect.fromLTRB(20, 30, 200, 150));
    final item = transformWidget(
      const Bounds(x: 70, y: 60, width: 50, height: 30),
      start,
      result.bounds,
      resize: true,
    );
    expect(widgetRect(item), const Rect.fromLTWH(110, 90, 90, 60));
  });

  test('groups select together and locked members protect group geometry', () {
    final items = [
      _item('a', const WidgetLayer(groupId: 'pair')),
      _item(
        'b',
        const WidgetLayer(groupId: 'pair', hidden: true, locked: true),
      ),
      _item('c'),
    ];
    final selected = expandGroupSelection(items, {'a', 'c'});
    expect(selected, {'a', 'b', 'c'});
    expect(movableLayers(items, selected).map((item) => item.id), ['c']);
    final individual = selectLayer(
      items,
      selected,
      'a',
      toggle: true,
      individual: true,
    );
    expect(individual, {'a', 'c'});
    expect(movableLayers(items, individual).map((item) => item.id), ['a', 'c']);
    expect(
      selectLayer(items, individual, 'a', toggle: true, individual: true),
      {'c'},
    );
    expect(selectLayer(items, {'c'}, 'a', toggle: true, individual: true), {
      'a',
      'c',
    });
    expect(
      selectLayer(items, individual, 'a', toggle: true, individual: false),
      selected,
    );
  });

  test(
    'layer groups appear at the frontmost member and can reorder as blocks',
    () {
      final items = [
        _item('back'),
        _item('group-back', const WidgetLayer(groupId: 'pair')),
        _item('middle'),
        _item('group-front', const WidgetLayer(groupId: 'pair')),
        _item('front'),
      ];
      final rows = layerListEntries(items);
      expect(rows.map((row) => row.groupId), [null, 'pair', null, null]);
      expect(rows[1].members.map((item) => item.id), [
        'group-front',
        'group-back',
      ]);
      expect(reorderLayerEntries(items, rows, 1, 4).map((item) => item.id), [
        'group-back',
        'group-front',
        'back',
        'middle',
        'front',
      ]);
      expect(reorderLayerEntries(items, rows, 1, 0).map((item) => item.id), [
        'back',
        'middle',
        'front',
        'group-back',
        'group-front',
      ]);
      expect(reorderGroupMembers(items, 'pair', 0, 2).map((item) => item.id), [
        'back',
        'group-front',
        'middle',
        'group-back',
        'front',
      ]);
    },
  );

  test(
    'layer reordering preserves selection order and layer metadata through a save',
    () {
      final items = [
        _item('a', const WidgetLayer(groupId: 'pair')),
        _item('b'),
        _item('c', const WidgetLayer(groupId: 'pair', hidden: true)),
        _item('d', const WidgetLayer(locked: true)),
      ];
      final selected = expandGroupSelection(items, {'c'});
      final moved = moveLayers(items, selected, LayerMove.forward);
      expect(moved.map((item) => item.id), ['b', 'a', 'd', 'c']);
      expect(moveLayers(moved, selected, LayerMove.backward), items);
      expect(
        moveLayers(items, selected, LayerMove.front).map((item) => item.id),
        ['b', 'd', 'a', 'c'],
      );
      expect(
        moveLayers(items, selected, LayerMove.back).map((item) => item.id),
        ['a', 'c', 'b', 'd'],
      );
      final draft = Layout(
        canvas: const CanvasSize(width: 400, height: 300),
        panels: [Panel(id: 'test', title: 'Test', widgets: moved)],
      );
      final reloaded = Layout.fromJson(
        draft.toJson(),
      ).resizeCanvas(const CanvasSize(width: 800, height: 600));
      final layers = reloaded.panels.single.widgets;
      expect(expandGroupSelection(layers, {'a'}), {'a', 'c'});
      expect(layers[2].layer.locked, true);
      expect(layers[3].layer.hidden, true);
    },
  );
}

WidgetLayout _item(String id, [WidgetLayer layer = const WidgetLayer()]) =>
    WidgetLayout(
      id: id,
      type: 'text',
      bounds: const Bounds(x: 20, y: 30, width: 40, height: 40),
      style: const {},
      layer: layer,
    );
