import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_image_source.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_editor/editor_rpc.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  testWidgets('the image dialog validates URLs and restores the interval', (
    tester,
  ) async {
    ImageSourceSelection? source;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('열기'),
              onPressed: () async {
                source = await showDialog<ImageSourceSelection>(
                  context: context,
                  builder: (_) =>
                      EditorImageSourceDialog(remote: source?.remote),
                );
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    expect(find.text('파일 선택'), findsOneWidget);
    expect(find.text('새로고침 간격'), findsNothing);
    await tester.enterText(fields.first, 'ftp://example.test/frame.png');
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(find.text('HTTP 또는 HTTPS 이미지 주소를 입력하세요.'), findsOneWidget);

    await tester.enterText(fields.first, 'https://example.test/frame?size=2');
    await tester.pumpAndSettle();
    await tester.enterText(fields.last, '-2');
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(find.textContaining('사이로 입력하세요.'), findsOneWidget);
    await tester.enterText(fields.last, '5');
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(source?.remote?.url.toString(), 'https://example.test/frame?size=2');
    expect(source?.remote?.refreshSeconds, 5);

    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(find.text('https://example.test/frame?size=2'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    await tester.tap(find.text('소스 지우기'));
    await tester.pumpAndSettle();
    expect(source?.path, isEmpty);
    expect(source?.remote, isNull);
  });

  test('image source uses one-shot loading by default', () {
    final source = ImageUrlSource.of({
      ImageUrlSource.urlKey: 'http://host.test:8080/frame.png',
    });
    expect(source?.url.port, 8080);
    expect(source?.refreshSeconds, 0);
    expect(ImageUrlSource.parseUrl('https://user:pass@example.test/a'), isNull);
  });

  test(
    'replacing an image preserves its geometry, layer and visual options',
    () {
      const item = WidgetLayout(
        id: 'existing',
        type: 'image',
        bounds: Bounds(x: 16, y: 24, width: 240, height: 120),
        layer: WidgetLayer(groupId: 'group'),
        binding: {'feature': 'media', 'field': 'artHash'},
        style: {
          'fit': 'cover',
          'alt': 'Cover',
          'cornerRadius': 16,
          'imageUrl': 'https://example.test/frame.png',
          'imageRefreshSeconds': 5,
        },
      );
      final replaced = withEditorImage(item, hash: 'dropped-file');
      expect(replaced.id, item.id);
      expect(replaced.bounds, same(item.bounds));
      expect(replaced.layer, same(item.layer));
      expect(replaced.binding, isNull);
      expect(replaced.style, {
        'fit': 'cover',
        'alt': 'Cover',
        'cornerRadius': 16,
        'hash': 'dropped-file',
      });
    },
  );

  testWidgets('an SVG from a file or clipboard retains its original bytes', (
    tester,
  ) async {
    final rpc = _ImageRpc();
    addTearDown(rpc.connection.dispose);
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('pin2deck-svg-');
      final file = File('${directory.path}/art.SVG');
      try {
        final svg = utf8.encode('''
<?xml version="1.0" encoding="UTF-8"?>
<!-- Fixture with the XML preamble used by vector tools. -->
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 20">
  <rect x="10" y="5" width="20" height="10" fill="#ff0000" />
</svg>
''');
        await file.writeAsBytes(svg);
        expect(await uploadEditorImage(rpc, file.path), 'stored');
        expect(base64Decode(rpc.data!), svg);
        expect(isSvgImage(svg), isTrue);
        expect(await uploadEditorImageBytes(rpc, svg), 'stored');
        expect(base64Decode(rpc.data!), svg);
      } finally {
        if (await file.exists()) await file.delete();
        await directory.delete();
      }
    });
  });

  testWidgets('album art radius is adjustable, serializable and resettable', (
    tester,
  ) async {
    var item = const WidgetLayout(
      id: 'art',
      type: 'image',
      bounds: Bounds(x: 0, y: 0, width: 200, height: 140),
      style: {'fit': 'contain', 'tint': '#DEDEDE'},
      binding: {'feature': 'media', 'field': 'artHash'},
    );
    expect(templateFor('image', null).cornerRadius(null), 0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => EditorInspector(
              item: item,
              onChanged: (next) => setState(() => item = next),
              onImage: () {},
              onAction: () {},
            ),
          ),
        ),
      ),
    );
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).value, 24);
    expect(tester.widget<Slider>(slider).max, 70);
    await tester.ensureVisible(slider);
    await tester.drag(slider, const Offset(-500, 0));
    await tester.pumpAndSettle();
    final saved = WidgetLayout.fromJson(
      jsonDecode(jsonEncode(item)) as JsonObject,
    );
    expect(saved.cornerRadius(null), 0);
    expect(saved.binding?['field'], 'artHash');
    expect(saved.style['tint'], '#DEDEDE');
    await tester.tap(find.byTooltip('모서리 반경 초기화'));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 24);
  });

  testWidgets('rounded corners follow fitted artwork, not letterbox edges', (
    tester,
  ) async {
    final boundary = GlobalKey();
    final svg = utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20">'
      '<rect width="40" height="20" fill="red"/></svg>',
    );
    final png = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFFFF0000), BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(40, 20);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return data!.buffer.asUint8List();
    }))!;
    Future<Uint8List> load(String hash) async => hash == 'svg' ? svg : png;
    for (final source in ['png', 'svg']) {
      for (final fit in ['contain', 'cover', 'fill']) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: boundary,
                child: SizedBox.square(
                  dimension: 100,
                  child: PanelCanvas(
                    canvas: const CanvasSize(width: 200, height: 200),
                    panel: Panel(
                      id: 'media',
                      title: 'Media',
                      widgets: [
                        WidgetLayout(
                          id: 'art',
                          type: 'image',
                          bounds: const Bounds(
                            x: 0,
                            y: 0,
                            width: 200,
                            height: 200,
                          ),
                          binding: const {
                            'feature': 'media',
                            'field': 'artHash',
                          },
                          style: {
                            'fit': fit,
                            'background': '#0000FF',
                            'tint': '#00FF00',
                          },
                        ),
                      ],
                    ),
                    loadImage: load,
                    states: {
                      'media': {'artHash': source},
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (source == 'png') {
          final raster = find.byType(Image);
          final provider = tester.widget<Image>(raster).image;
          await tester.runAsync(
            () => precacheImage(provider, tester.element(raster)),
          );
          await tester.pumpAndSettle();
        }
        final pixels = (await tester.runAsync(() async {
          final box =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await box.toImage();
          final data = await image.toByteData();
          image.dispose();
          return data!;
        }))!;
        int pixel(int x, int y) => pixels.getUint32((100 * y + x) * 4);
        final top = fit == 'contain' ? 25 : 0;
        expect(pixel(0, 0), 0x15231FFF, reason: '$source $fit background');
        if (fit == 'contain') expect(pixel(0, top), 0x0000FFFF, reason: source);
        expect(pixel(12, top + 1), 0x00FF00FF, reason: '$source $fit top edge');
        expect(pixel(50, 50), 0x00FF00FF, reason: '$source $fit center');
      }
    }
  });

  testWidgets('image tint can be set and reset to the original colors', (
    tester,
  ) async {
    var item = templateFor('image', null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => EditorInspector(
              item: item,
              onChanged: (next) => setState(() => item = next),
              onImage: () {},
              onAction: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('이미지 틴트'));
    await tester.pumpAndSettle();
    final modal = find.byType(AlertDialog);
    final color = find.descendant(of: modal, matching: find.byType(TextField));
    final sliders = find.descendant(of: modal, matching: find.byType(Slider));
    expect(sliders, findsNWidgets(3));
    final brightness = sliders.last;
    final previousValue = tester.widget<Slider>(brightness).value;
    expect(
      tester.getSemantics(brightness).value,
      '밝기 ${previousValue.round()}',
    );
    await tester.drag(brightness, const Offset(-60, 0));
    await tester.pumpAndSettle();
    final newValue = tester.widget<Slider>(brightness).value;
    expect(newValue, lessThan(previousValue));
    expect(tester.getSemantics(brightness).value, '밝기 ${newValue.round()}');
    await tester.enterText(color, '#FF2266');
    await tester.pumpAndSettle();
    expect(item.style, isNot(contains('tint')));
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(item.style['tint'], '#FF2266');
    await tester.tap(find.text('이미지 틴트'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: modal, matching: find.text('원본 색상')));
    await tester.pumpAndSettle();
    expect(item.style, isNot(contains('tint')));
  });
}

class _ImageRpc extends EditorRpc {
  _ImageRpc() : super(HostConnection(ClientRole.editor));

  String? data;

  @override
  Future<JsonObject> request(String name, [JsonObject args = const {}]) async {
    expect(name, 'editor.asset.put');
    data = args['data'] as String;
    return {'hash': 'stored'};
  }
}
