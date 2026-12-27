import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_editor/editor_preview.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  test(
    'an optional WebView origin uses the scheme, host and effective port',
    () {
      final source = WebViewSource.of({
        WebViewSource.urlKey: 'https://example.com/start',
        WebViewSource.originKey: 'https://EXAMPLE.com:443/',
      })!;
      expect(source.allows(Uri.parse('https://example.com/another')), isTrue);
      expect(source.allows(Uri.parse('https://example.com:444/')), isFalse);
      expect(source.allows(Uri.parse('http://example.com/')), isFalse);
      expect(
        source.allows(Uri.parse('https://example.com.example.org/')),
        isFalse,
      );
      expect(
        WebViewSource.of({
          WebViewSource.urlKey: 'https://example.org/',
          WebViewSource.originKey: 'https://example.com/',
        }),
        isNull,
      );
    },
  );

  testWidgets('webview preserves the URL, transparency and page zoom', (
    tester,
  ) async {
    var item = templateFor('webView', null);
    expect(widgetCategories['기본']!['webView'], '웹뷰');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, update) => EditorInspector(
              item: item,
              onChanged: (next) => update(() => item = next),
              onImage: () {},
              onAction: () {},
            ),
          ),
        ),
      ),
    );

    final input = find.byKey(const ValueKey(WebViewSource.urlKey));
    await tester.enterText(input, 'file:///page.html');
    await tester.pumpAndSettle();
    expect(find.text('HTTP 또는 HTTPS 주소를 입력해 주세요.'), findsOneWidget);
    expect(WebViewSource.of(item.style), isNull);

    const url = 'https://example.com/dashboard#/rooms';
    await tester.enterText(input, url);
    await tester.pumpAndSettle();
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).value, 100);
    final bounds = item.bounds;
    tester.widget<Slider>(slider).onChanged!(65);
    await tester.pumpAndSettle();
    expect(find.text('65%'), findsOneWidget);
    await tester.tap(find.text('배경 투명하게'));
    await tester.pumpAndSettle();

    final restored = WidgetLayout.fromJson(item.toJson());
    final source = WebViewSource.of(restored.style)!;
    expect(source.url.toString(), url);
    expect(source.transparent, isTrue);
    expect(source.zoomPercent, 65);
    expect(item.bounds, same(bounds));

    tester.widget<Slider>(slider).onChanged!(100);
    await tester.pumpAndSettle();
    expect(item.style, isNot(contains(WebViewSource.zoomKey)));
  });

  testWidgets('live preview only renders the explicitly opened webview', (
    tester,
  ) async {
    String? opened;
    var live = true;
    const first = WidgetLayout(
      id: 'first',
      type: 'webView',
      bounds: Bounds(x: 0, y: 0, width: 500, height: 300),
      style: {WebViewSource.urlKey: 'https://example.com/'},
    );
    const second = WidgetLayout(
      id: 'second',
      type: 'webView',
      bounds: Bounds(x: 570, y: 0, width: 500, height: 300),
      style: {WebViewSource.urlKey: 'https://example.org/'},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) => Row(
              children: [
                Expanded(
                  child: EditorPreview(
                    canvas: const CanvasSize(width: 1100, height: 700),
                    panel: const Panel(
                      id: 'test',
                      title: 'Test',
                      widgets: [first, second],
                    ),
                    selected: const {},
                    transformBounds: null,
                    guides: (x: null, y: null),
                    phoneSize: const Size(1100, 700),
                    loadImage: (_) async => null,
                    states: const {},
                    history: const {},
                    onSelect: (_) {},
                    onMarquee: (_, _) {},
                    onDragStart: (_) {},
                    onDrag: (_, _, _) {},
                    onDragEnd: () {},
                    webViewPreview: live && opened != null
                        ? (
                            id: opened!,
                            build: (source) => Text('Live ${source.url.host}'),
                          )
                        : null,
                  ),
                ),
                SizedBox(
                  width: 260,
                  child: EditorInspector(
                    item: first,
                    onChanged: (_) {},
                    onImage: () {},
                    onAction: () {},
                    livePreviewEnabled: live,
                    webViewPreviewActive: opened == first.id,
                    onWebViewPreview: () => setState(
                      () => opened = opened == first.id ? null : first.id,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() {
                    live = !live;
                    opened = null;
                  }),
                  icon: const Icon(Icons.power_settings_new),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final open = find.widgetWithText(OutlinedButton, '미리보기');
    final close = find.widgetWithText(OutlinedButton, '미리보기 닫기');
    expect(find.text('Live example.com'), findsNothing);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Live example.com'), findsOneWidget);
    expect(find.text('Live example.org'), findsNothing);
    expect(find.text('example.org · 웹뷰'), findsOneWidget);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.text('Live example.com'), findsNothing);

    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.power_settings_new));
    await tester.pumpAndSettle();
    expect(find.text('Live example.com'), findsNothing);
    expect(tester.widget<OutlinedButton>(open).onPressed, isNull);
  });
}
