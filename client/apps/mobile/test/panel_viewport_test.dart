import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_widgets/src/panel_viewport.dart';

void main() {
  testWidgets('패널 배율을 레이아웃에 적용하고 확대 영역을 이동한다', (tester) async {
    const panel = Key('panel');
    var taps = 0;
    Future<void> render(double zoom, {bool panOnly = false}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 400,
              height: 240,
              child: PanelViewport(
                canvasSize: const Size(1000, 600),
                zoom: zoom,
                panOnly: panOnly,
                child: GestureDetector(
                  key: panel,
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    final body = find.byKey(panel);
    void expectSize(Size expected) {
      final actual = tester.getSize(body);
      expect(actual.width, closeTo(expected.width, .001));
      expect(actual.height, closeTo(expected.height, .001));
    }

    void expectCenter(Offset expected) {
      final actual = tester.getCenter(body);
      expect((actual - expected).distance, lessThan(.001));
    }

    await render(.75);
    expectSize(const Size(300, 180));
    expect(find.byType(InteractiveViewer), findsNothing);
    final center = tester.getCenter(body);
    await render(1.5);
    expectSize(const Size(600, 360));
    expectCenter(center);
    await tester.tapAt(center);
    expect(taps, 1);

    await render(1.5, panOnly: true);
    await tester.tapAt(center);
    expect(taps, 1);
    await tester.dragFrom(center, const Offset(-130, -95));
    await tester.pumpAndSettle();
    expectCenter(center - const Offset(100, 60));
    await tester.dragFrom(center, const Offset(250, 155));
    await tester.pumpAndSettle();
    expectCenter(center + const Offset(100, 60));

    await render(1);
    expectSize(const Size(400, 240));
    expectCenter(center);
  });
}
