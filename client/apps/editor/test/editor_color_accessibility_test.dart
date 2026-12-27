import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_colors.dart';
import 'package:pin2deck_editor/editor_preview.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  final binding = _AccessibilityTestBinding();

  testWidgets(
    'live panel switches keep preview overlays in the semantics tree',
    (tester) async {
      final layout = Layout.fromJson(
        jsonDecode(
              File(
                '../../../host/crates/server/assets/profiles/portrait.json',
              ).readAsStringSync(),
            )
            as JsonObject,
      );
      const size = Size(800, 1137);
      const display = PreviewDisplay(
        size,
        devicePixelRatio: 1.625,
        textScale: 1.15,
      );
      String? selected;
      Future<void> show(Panel panel, double zoom, {bool live = false}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: TargetPlatform.windows),
            home: Scaffold(
              body: Center(
                child: SizedBox.fromSize(
                  size: size * zoom,
                  child: EditorPreview(
                    key: ValueKey(panel.id),
                    canvas: layout.canvas,
                    panel: panel,
                    selected: const {},
                    transformBounds: null,
                    guides: (x: null, y: null),
                    phoneSize: size,
                    display: display,
                    loadImage: (_) async => null,
                    states: live
                        ? const {
                            'discord': {
                              'status': 'connected',
                              'microphoneMuted': true,
                              'headphonesMuted': false,
                              'channelId': 'channel',
                              'inputVolume': 100,
                              'outputVolume': 100,
                            },
                          }
                        : const {},
                    history: const {},
                    onSelect: (id) => selected = id,
                    onMarquee: (_, _) {},
                    onDragStart: (_) {},
                    onDrag: (_, _, _) {},
                    onDragEnd: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      binding.detachedUpdates.clear();
      final discord = layout.panels.singleWhere(
        (panel) => panel.id == 'discord',
      );
      await show(layout.panels.first, .4);
      await show(discord, .4);
      expect(
        tester.widget<Slider>(find.byType(Slider).first).onChanged,
        isNull,
      );
      for (final zoom in [.4, .5]) {
        await show(discord, zoom, live: true);
        final slider = find.byType(Slider).first;
        expect(tester.widget<Slider>(slider).onChanged, isNotNull);
        final context = tester.element(slider);
        expect(Theme.of(context).platform, TargetPlatform.android);
        expect(MediaQuery.textScalerOf(context).scale(16), closeTo(18.4, .001));
        expect(tester.getSize(find.byType(PanelCanvas)), size / 1.625);
        expect(
          tester.getTopLeft(find.byType(PanelCanvas)).dx,
          closeTo((800 - 800 * zoom) / 2, .001),
        );
        selected = null;
        await tester.tapAt(tester.getCenter(slider));
        expect(selected, isNotNull);
      }
      await show(layout.panels.first, .4);
      expect(binding.detachedUpdates, isEmpty);
    },
  );

  testWidgets('color dialog updates stay attached to the semantics tree', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: EditorColorControl(
                label: 'Image tint',
                color: const Color(0xff5588cc),
                palette: DashboardPalette.classic,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    binding.detachedUpdates.clear();
    await tester.tap(find.text('Image tint'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpAndSettle();

    final hue = find.byType(Slider).first;
    await tester.drag(hue, const Offset(60, 0));
    await tester.pumpAndSettle();
    final hex = find.byType(TextField);
    await tester.enterText(hex, '#12');
    await tester.pumpAndSettle();
    await tester.enterText(hex, '#AA2255');
    await tester.pumpAndSettle();
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(binding.detachedUpdates, isEmpty);
  });
}

class _AccessibilityTestBinding extends AutomatedTestWidgetsFlutterBinding {
  final nodes = <int, List<int>>{};
  final detachedUpdates = <int>[];

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() =>
      _SemanticsUpdateRecorder(this);
}

class _SemanticsUpdateRecorder extends Fake
    implements ui.SemanticsUpdateBuilder {
  _SemanticsUpdateRecorder(this.binding);

  final _AccessibilityTestBinding binding;
  final updated = <int, List<int>>{};

  // Record the node IDs and child lists Flutter would send to the engine.
  @override
  Object? noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #updateCustomAction) return null;
    if (invocation.memberName != #updateNode) {
      return super.noSuchMethod(invocation);
    }
    final args = invocation.namedArguments;
    updated[args[#id] as int] = (args[#childrenInTraversalOrder] as List<int>)
        .toList();
    return null;
  }

  @override
  ui.SemanticsUpdate build() {
    binding.nodes.addAll(updated);
    final reachable = <int>{};
    void visit(int id) {
      if (!reachable.add(id)) return;
      for (final child in binding.nodes[id] ?? <int>[]) {
        visit(child);
      }
    }

    visit(0);
    binding.detachedUpdates.addAll(
      updated.keys.where((id) => !reachable.contains(id)),
    );
    return ui.SemanticsUpdateBuilder().build();
  }
}
