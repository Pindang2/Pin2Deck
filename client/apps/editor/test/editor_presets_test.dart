import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_archive.dart';
import 'package:pin2deck_editor/editor_presets.dart';

const _archive = EditorArchive(
  kind: ArchiveKind.preset,
  layout: Layout(
    canvas: CanvasSize(width: 1280, height: 632),
    panels: [
      Panel(
        id: 'source',
        title: '원본 패널',
        widgets: [
          WidgetLayout(
            id: 'button',
            type: 'button',
            bounds: Bounds(x: 0, y: 0, width: 80, height: 40),
            style: {},
            layer: WidgetLayer(groupId: 'source-group'),
          ),
        ],
      ),
    ],
  ),
  actions: {
    'button': {
      'type': 'shortcut',
      'keys': ['CTRL', 'F2'],
    },
  },
  images: {},
);

void main() {
  test(
    'existing presets can be renamed without overwriting another preset',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'pin2deck-presets-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = PanelPresetStore(directory);
      await writeEditorArchive(
        File('${directory.path}/preset-원본.json'),
        _archive,
      );
      final original = (await store.list()).single;
      await store.save('Other', _archive);

      await expectLater(store.rename(original, 'other'), throwsFormatException);
      await expectLater(store.rename(original, 'a/b'), throwsFormatException);
      expect(await original.file.exists(), isTrue);
      await store.rename(original, 'Renamed');
      expect(await original.file.exists(), isFalse);
      final renamed = (await store.find('renamed'))!;
      expect((await renamed.read()).encode(), _archive.encode());

      await store.rename(renamed, 'RENAMED');
      final updated = (await store.find('renamed'))!;
      expect(updated.name, 'RENAMED');
      await store.delete(updated);
      expect((await store.list()).map((preset) => preset.name), ['Other']);
    },
  );

  test(
    'an exported preset can be imported with the same name and data',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'pin2deck-preset-transfer-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final origin = PanelPresetStore(Directory('${directory.path}/origin'));
      final target = PanelPresetStore(Directory('${directory.path}/target'));
      await origin.save('공유 설정', _archive);
      final original = (await origin.list()).single;
      final exported = File('${directory.path}/${original.exportName}');
      await writeEditorArchive(exported, await original.read());

      final imported = EditorArchive.decode(
        await exported.readAsString(),
        ArchiveKind.preset,
      );
      final name = PanelPresetStore.suggestedName(
        exported.uri.pathSegments.last,
      );
      expect(name, '공유 설정');
      await target.save(name, imported);
      await expectLater(target.save(name, imported), throwsFormatException);
      expect(
        (await (await target.list()).single.read()).encode(),
        _archive.encode(),
      );
      expect(PanelPresetStore.suggestedName('다른 이름.json'), '다른 이름');
    },
  );
}
