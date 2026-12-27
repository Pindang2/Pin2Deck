import 'dart:convert';
import 'dart:io';

import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() => installDeckLanguage('en', null));

  test('system locale resolution and English fallback', () {
    expect(deckLanguageTags.toSet(), hasLength(16));
    for (final tag in deckLanguageTags) {
      expect(resolveDeckLanguage(tag), tag);
    }
    for (final entry in {
      'ko-KR': 'ko',
      'en-GB': 'en',
      'ja_JP': 'ja',
      'es-MX': 'es',
      'zh': 'zh-Hans',
      'zh-TW': 'zh-Hant',
      'zh_MO': 'zh-Hant',
      'zh-HK': 'zh-Hant',
      'zh-Hans-TW': 'zh-Hans',
      'zh-Hant-CN': 'zh-Hant',
      'pt_PT': 'pt-BR',
      'in-ID': 'id',
      'xx-YY': 'en',
      '': 'en',
    }.entries) {
      expect(resolveDeckLanguage(entry.key), entry.value);
    }
  });

  test('arguments are opaque and missing translations stay readable', () {
    installDeckLanguage(
      'ko',
      jsonEncode({'A {p0} B {p1}': '{p1} 그리고 {p0}', 'Empty': ''}),
    );
    expect(tr('A {p0} B {p1}', ['{p1}', 'ABC']), 'ABC 그리고 {p1}');
    expect(tr('Empty'), 'Empty');
    expect(tr('Connected to {p0}', ['demo']), 'Connected to demo');
    installDeckLanguage('sv-SE', '{"Save": "Spara"}');
    expect(tr('Save'), 'Save');
  });

  test(
    'explicit stock-looking edits survive copy, resize and save in both profiles',
    () {
      for (final name in ['landscape', 'portrait']) {
        final layout = Layout.fromJson(
          jsonDecode(
                File(
                  '../../../host/crates/server/assets/profiles/$name.json',
                ).readAsStringSync(),
              )
              as JsonObject,
        );
        final panel = layout.panels.first;
        final heading = panel.widgets.first;
        final copy = heading.copyWith(id: 'copy-heading');
        expect(copy.displayStyle['text'], 'System performance');
        final edited = Panel(
          id: panel.id,
          title: panel.title,
          customTitle: true,
          widgets: [
            heading.copyWith(style: {...heading.style, 'customText': true}),
            copy,
          ],
        );
        final resized = Layout(
          canvas: layout.canvas,
          panels: [edited],
        ).resizeCanvas(const CanvasSize(width: 800, height: 1280));
        final restored = Layout.fromJson(resized.toJson()).panels.single;
        expect(restored.displayTitle, 'PC 정보');
        expect(restored.widgets.first.displayStyle['text'], '시스템 성능');
        expect(
          restored.widgets.last.displayStyle['text'],
          'System performance',
        );
        for (final p in layout.panels) {
          expect(p.displayTitle, isNot(matches(RegExp('[가-힣]'))));
          for (final item in p.widgets) {
            for (final key in ['text', 'label', 'alt']) {
              expect(
                item.displayStyle[key] ?? '',
                isNot(matches(RegExp('[가-힣]'))),
              );
            }
          }
        }
      }
    },
  );

  test('only shipped identifiers with unchanged labels are localized', () {
    final layout = Layout.fromJson(
      jsonDecode(
            File(
              '../../../host/crates/server/assets/profiles/portrait.json',
            ).readAsStringSync(),
          )
          as JsonObject,
    );
    final snapshot = jsonEncode(layout.toJson());
    final first = layout.panels.first;
    expect(first.displayTitle, 'PC info');
    expect(first.widgets.first.displayStyle['text'], 'System performance');
    expect(
      Panel(id: 'mine', title: first.title, widgets: const []).displayTitle,
      first.title,
    );
    expect(
      Panel(id: first.id, title: '내 PC', widgets: const []).displayTitle,
      '내 PC',
    );
    final custom = WidgetLayout.fromJson({
      ...first.widgets.first.toJson(),
      'style': {'text': '사용자 제목'},
    });
    expect(custom.displayStyle['text'], '사용자 제목');
    expect(jsonEncode(layout.toJson()), snapshot);
  });
}
