import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_appearance.dart';
import 'package:pin2deck_editor/editor_rpc.dart';
import 'package:pin2deck_editor/editor_workspace.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  test('display language is saved independently of the editor theme', () async {
    final root = await Directory.systemTemp.createTemp('pin2deck-language-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/editor-theme');
    final store = EditorAppearanceStore(file);
    expect(deckLanguageNames.keys, orderedEquals(deckLanguageTags));
    expect(await store.loadLanguage(), isNull);
    await store.save(ThemeMode.dark);
    for (final tag in deckLanguageTags) {
      await store.saveLanguage(tag);
      expect(await EditorAppearanceStore(file).loadLanguage(), tag);
    }
    await store.saveLanguage(null);
    expect(await EditorAppearanceStore(file).loadLanguage(), isNull);
    expect(await store.load(), ThemeMode.dark);
    await File('${root.path}/editor-language').writeAsString('invalid');
    expect(await store.loadLanguage(), isNull);
    expect(() => store.saveLanguage('../invalid'), throwsArgumentError);
  });

  test(
    'appearance defaults to system and survives reopening the editor',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'pin2deck-theme-test-',
      );
      addTearDown(() async => directory.delete(recursive: true));
      final file = File('${directory.path}/editor-theme');
      final store = EditorAppearanceStore(file);
      expect(await store.load(), ThemeMode.system);

      await store.save(ThemeMode.dark);
      expect(await EditorAppearanceStore(file).load(), ThemeMode.dark);
      await store.save(ThemeMode.light);
      expect(await EditorAppearanceStore(file).load(), ThemeMode.light);
      await store.save(ThemeMode.system);
      expect(await EditorAppearanceStore(file).load(), ThemeMode.system);
      await file.writeAsString('invalid');
      expect(await store.load(), ThemeMode.system);
    },
  );

  testWidgets('the workspace offers manual appearance modes and system mode', (
    tester,
  ) async {
    final connection = HostConnection(ClientRole.editor);
    addTearDown(connection.dispose);
    final platform = tester.binding.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    platform.platformBrightnessTestValue = Brightness.dark;
    final rpc = EditorRpc(connection);
    var mode = ThemeMode.system;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (_, update) => MaterialApp(
          theme: editorTheme(Brightness.light),
          darkTheme: editorTheme(Brightness.dark),
          themeMode: mode,
          home: Scaffold(
            body: Builder(
              builder: (context) => EditorWorkspace(
                rpc: rpc,
                onAppearance: () async {
                  final selected = await showDialog<ThemeMode>(
                    context: context,
                    builder: (_) => EditorAppearanceDialog(mode: mode),
                  );
                  if (selected != null) update(() => mode = selected);
                },
              ),
            ),
          ),
        ),
      ),
    );

    void checkBrand(Brightness brightness) {
      final wordmark = tester.widget<Pin2DeckWordmark>(
        find.byType(Pin2DeckWordmark),
      );
      expect(wordmark.color, editorTheme(brightness).colorScheme.onSurface);
    }

    Future<void> choose(String label) async {
      await tester.tap(find.byTooltip('설정'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('편집기 테마'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    checkBrand(Brightness.dark);
    await choose('라이트');
    checkBrand(Brightness.light);
    await choose('다크');
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    checkBrand(Brightness.dark);
    await choose('시스템에 따름');
    checkBrand(Brightness.light);
  });
}
