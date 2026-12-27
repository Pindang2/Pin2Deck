import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pin2deck_mobile/src/dashboard_web_view.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('WebView gives startup scripts the zoomed viewport on Android', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentType = ContentType.html;
      request.response.write('''
<!doctype html>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  body { margin: 0; background: transparent; }
  #page { position: absolute; left: 0; top: 0; box-sizing: border-box;
          border-right: 24px solid #c2657a; border-bottom: 24px solid #c2657a; }
</style>
<div id="page"></div>
<script>
  window.viewportAtStartup = [innerWidth, innerHeight];
  const page = document.getElementById('page');
  page.style.width = innerWidth + 'px';
  page.style.height = innerHeight + 'px';
</script>
''');
      await request.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/');
    const slot = Size(240, 160);
    final view = find.byType(WebViewWidget);
    final dashboard = find.byType(DashboardWebView);

    Future<(num, num)> open(int percent) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xff4057d2),
            body: Center(
              child: SizedBox.fromSize(
                size: slot,
                child: DashboardWebView(
                  WebViewSource(url, transparent: true, zoomPercent: percent),
                ),
              ),
            ),
          ),
        ),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 12));
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 180));
        if (view.evaluate().isEmpty) continue;
        final controller = tester
            .widget<WebViewWidget>(view)
            .platform
            .params
            .controller;
        final raw = await controller.runJavaScriptReturningResult(
          'window.viewportAtStartup || null',
        );
        final viewport = raw is String && raw.isNotEmpty
            ? jsonDecode(raw)
            : raw;
        if (viewport case [final num w, final num h]) {
          expect(tester.getSize(dashboard), slot);
          debugPrint('$percent% startup viewport: $w x $h');
          return (w, h);
        }
      }
      fail('Could not read the startup viewport at $percent%');
    }

    final (baseW, baseH) = await open(100);
    expect(baseW, closeTo(slot.width, 2));
    expect(baseH, closeTo(slot.height, 2));
    final (halfW, halfH) = await open(50);
    expect(halfW, closeTo(baseW * 2, 3));
    expect(halfH, closeTo(baseH * 2, 3));

    final (quarterW, quarterH) = await open(25);
    expect(quarterW, closeTo(baseW * 4, 5));
    expect(quarterH, closeTo(baseH * 4, 5));
    final (largeW, largeH) = await open(150);
    expect(largeW, closeTo(baseW / 1.5, 3));
    expect(largeH, closeTo(baseH / 1.5, 3));
  });
}
