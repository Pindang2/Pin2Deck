import 'dart:convert';
import 'dart:io';

import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:test/test.dart';

Object? readFixture(String name) =>
    jsonDecode(File('../../../protocol/examples/$name').readAsStringSync());

void main() {
  test('레이아웃을 읽고 다시 써도 내용이 같다', () {
    final expected = readFixture('layout.json') as JsonObject;
    final layout = Layout.fromJson(expected);
    expect(jsonDecode(jsonEncode(layout.toJson())), expected);
  });

  test('모든 예시 메시지를 읽고 다시 써도 내용이 같다', () {
    final messages = readFixture('messages.json') as List<Object?>;
    for (final expected in messages.cast<JsonObject>()) {
      final message = Message.fromJson(expected);
      expect(jsonDecode(jsonEncode(message.toJson())), expected);
    }
  });

  test('테마는 역직렬화와 캔버스 크기 조정 후 유지된다', () {
    final source = readFixture('layout.json') as JsonObject;
    const theme = LayoutTheme(seedColor: '#6750A4', dark: false);
    final decoded = Layout.fromJson({...source, 'theme': theme.toJson()});
    final resized = decoded.splitDiscordWidgets().resizeCanvas(
      const CanvasSize(width: 960, height: 480),
    );
    expect(resized.theme, theme);
    expect(resized.toJson()['theme'], theme.toJson());
    expect(Layout.fromJson(source).toJson(), isNot(contains('theme')));
  });
}
