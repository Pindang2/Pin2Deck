import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('dashboard images refresh and retain the last working frame', (
    tester,
  ) async {
    final first = await _png(Colors.orange);
    final next = await _png(Colors.green);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => server.close(force: true));
    var attempts = 0;
    server.listen((request) async {
      attempts++;
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(switch (attempts) {
        1 => first,
        2 => [0, 1, 2],
        _ => next,
      });
      await request.response.close();
    });

    Future<void> render({bool active = true}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelCanvas(
            canvas: const CanvasSize(width: 120, height: 80),
            panel: Panel(
              id: 'images',
              title: 'Images',
              widgets: [
                WidgetLayout(
                  id: 'web-image',
                  type: 'image',
                  bounds: const Bounds(x: 5, y: 5, width: 100, height: 65),
                  style: {
                    ImageUrlSource.urlKey:
                        'http://127.0.0.1:${server.port}/image',
                    ImageUrlSource.refreshKey: 1,
                  },
                ),
              ],
            ),
            loadImage: (_) async => null,
            remoteImagesActive: active,
          ),
        ),
      ),
    );

    final image = find.byType(Image);
    ImageProvider? rendered() =>
        tester.widgetList<Image>(image).firstOrNull?.image;
    await render();
    await _wait(tester, () => rendered() != null);
    final original = rendered();
    await _wait(tester, () => attempts >= 2);
    expect(rendered(), same(original));
    await _wait(tester, () => rendered() != null && rendered() != original);
    expect(attempts, greaterThanOrEqualTo(3));

    await render(active: false);
    final previousAttempts = attempts;
    await tester.pump(const Duration(milliseconds: 1200));
    expect(attempts, previousAttempts);
    expect(rendered(), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dashboard paints the original SVG with optional tint', (
    tester,
  ) async {
    final art = utf8.encode('''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
  <rect x="10" y="10" width="80" height="80" fill="black" />
</svg>
''');
    final boundary = GlobalKey();
    Future<void> render({String? tint}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: boundary,
              child: SizedBox.square(
                dimension: 120,
                child: PanelCanvas(
                  canvas: const CanvasSize(width: 100, height: 100),
                  panel: Panel(
                    id: 'vector',
                    title: 'Vector',
                    widgets: [
                      WidgetLayout(
                        id: 'icon',
                        type: 'image',
                        bounds: const Bounds(
                          x: 0,
                          y: 0,
                          width: 100,
                          height: 100,
                        ),
                        style: {'hash': 'vector', 'tint': ?tint},
                      ),
                    ],
                  ),
                  loadImage: (_) async => art,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    Future<List<int>> readPixel(int x, int y) async {
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage();
      try {
        final rgba = (await image.toByteData())!;
        final offset = (y * image.width + x) * 4;
        return [
          for (var index = 0; index < 4; index++) rgba.getUint8(offset + index),
        ];
      } finally {
        image.dispose();
      }
    }

    await render(tint: '#D12C70');
    const pink = [209, 44, 112, 255];
    var pixel = <int>[];
    for (var frame = 0; frame < 50; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
      pixel = await readPixel(60, 60);
      if (pixel.first == pink.first) break;
    }
    expect(pixel, pink);
    final background = await readPixel(2, 2);
    await render();
    await tester.pumpAndSettle();
    expect(await readPixel(60, 60), [0, 0, 0, 255]);
    expect(await readPixel(2, 2), background);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _wait(WidgetTester tester, bool Function() ready) async {
  for (var frame = 0; frame < 60 && !ready(); frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(ready(), isTrue);
}

Future<Uint8List> _png(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(12, 12);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}
