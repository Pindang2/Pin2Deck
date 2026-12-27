import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_colors.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets(
    'theme defaults recolor the canvas while explicit widget colors stay fixed',
    (tester) async {
      final palette = DashboardPalette.fromTheme(
        const LayoutTheme(seedColor: '#6750A4', dark: false),
      );
      const legacyMint = Color(0xff74d9b3);
      final fixed = withCustomWidgetColor(
        {'color': '#74D9B3'},
        'color',
        legacyMint,
      );
      final panel = Panel(
        id: 'panel',
        title: 'Test',
        widgets: [
          const WidgetLayout(
            id: 'card',
            type: 'shape',
            bounds: Bounds(x: 0, y: 0, width: 200, height: 100),
            style: {'fill': '#21332D'},
          ),
          const WidgetLayout(
            id: 'default',
            type: 'text',
            bounds: Bounds(x: 5, y: 5, width: 190, height: 40),
            style: {'text': 'Theme text', 'color': '#74D9B3'},
          ),
          WidgetLayout(
            id: 'fixed',
            type: 'text',
            bounds: const Bounds(x: 5, y: 45, width: 190, height: 40),
            style: {...fixed, 'text': 'Fixed text'},
          ),
          const WidgetLayout(
            id: 'output',
            type: 'audioOutputs',
            bounds: Bounds(x: 5, y: 102, width: 190, height: 70),
            style: {
              'customColors': {
                'color': '#FF00FF',
                'accent': '#0050FF',
                'background': '#AACCEE',
              },
            },
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PanelCanvas(
              canvas: const CanvasSize(width: 200, height: 180),
              panel: panel,
              palette: palette,
              loadImage: (_) async => null,
            ),
          ),
        ),
      );
      final boxes = tester.widgetList<ColoredBox>(find.byType(ColoredBox));
      expect(
        boxes.map((box) => box.color),
        containsAll([palette.scheme.surface, palette.scheme.surfaceContainer]),
      );
      expect(
        tester.widget<Text>(find.text('Theme text')).style!.color,
        palette.scheme.primary,
      );
      expect(
        tester.widget<Text>(find.text('Fixed text')).style!.color,
        legacyMint,
      );
      final outputs = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );
      expect(outputs.style!.color, const Color(0xffff00ff));
      expect(outputs.iconEnabledColor, const Color(0xff0050ff));
      expect(outputs.dropdownColor, const Color(0xffaaccee));
    },
  );

  testWidgets('theme presets and entered seed colors can be applied', (
    tester,
  ) async {
    ({LayoutTheme? theme})? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<({LayoutTheme? theme})>(
                context: context,
                builder: (_) => ClientThemeDialog(initial: result?.theme),
              );
            },
            child: const Text('Open theme'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '보라'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(result?.theme?.toJson(), {'seedColor': '#6750A4', 'dark': false});

    await tester.tap(find.text('Open theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('메인 컬러'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '#E2AB58');
    await tester.tap(find.text('적용').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(result?.theme?.toJson(), {'seedColor': '#E2AB58', 'dark': false});
  });
}
