import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_mobile/src/performance/performance_app.dart';

void main() {
  testWidgets('수치가 갱신되고 패널 넘기기와 슬라이더 드래그가 구분된다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const PerformanceApp(preparePanels: false));

    String? cpuText() =>
        tester.widget<Text>(find.textContaining(RegExp(r'^CPU  '))).data;
    final initial = cpuText();
    await tester.pump(const Duration(seconds: 1));
    expect(cpuText(), isNot(initial));

    await tester.drag(find.byType(IndexedStack).first, const Offset(-520, 0));
    await tester.pumpAndSettle();
    final sliders = find.byType(Slider);
    expect(sliders, findsWidgets);

    final slider = sliders.first;
    final before = tester.widget<Slider>(slider).value;
    await tester.drag(slider, const Offset(170, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, greaterThan(before));
    final panels = tester.widget<IndexedStack>(find.byType(IndexedStack).first);
    expect(panels.index, 1);

    await tester.tap(find.text('참여자'));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
