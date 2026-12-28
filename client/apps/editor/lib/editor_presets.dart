import 'package:pin2deck_core/pin2deck_core.dart';
import 'dart:io';

import 'editor_archive.dart';
import 'editor_data.dart';

const _prefix = 'preset-';
const _extension = '.json';
const _exportPrefix = 'Pin2Deck - ';
const _exportExtension = '.pin2deck-preset.json';
final _invalidName = RegExp(r'[<>:"/\\|?*\x00-\x1f]');

class PanelPreset {
  const PanelPreset(this.name, this.file);

  final String name;
  final File file;

  String get exportName => '$_exportPrefix$name$_exportExtension';

  Future<EditorArchive> read() async =>
      EditorArchive.decode(await file.readAsString(), ArchiveKind.preset);
}

class PanelPresetStore {
  const PanelPresetStore(this.directory);

  factory PanelPresetStore.local() {
    final data = editorDataPath;
    if (data == null) {
      throw FileSystemException(tr('Windows app data folder not found.'));
    }
    return PanelPresetStore(Directory('$data/presets'));
  }

  final Directory directory;

  static String? nameError(String name) =>
      name.isEmpty || _invalidName.hasMatch(name)
      ? tr('Enter a preset name that is a valid Windows file name.')
      : null;

  static String suggestedName(String filename) {
    final stem =
        filename.startsWith(_exportPrefix) &&
            filename.toLowerCase().endsWith(_exportExtension)
        ? filename.substring(
            _exportPrefix.length,
            filename.length - _exportExtension.length,
          )
        : filename.replaceFirst(
            RegExp(r'(?:\.pin2deck-preset)?\.json$', caseSensitive: false),
            '',
          );
    final safe = stem.replaceAll(_invalidName, '').trim();
    return safe.isEmpty
        ? tr('Imported preset')
        : String.fromCharCodes(safe.runes.take(48));
  }

  Future<List<PanelPreset>> list() async {
    if (!await directory.exists()) return [];
    final presets = <PanelPreset>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      final filename = entry.uri.pathSegments.last;
      if (!filename.startsWith(_prefix) || !filename.endsWith(_extension)) {
        continue;
      }
      final name = filename.substring(
        _prefix.length,
        filename.length - _extension.length,
      );
      if (name.isNotEmpty) presets.add(PanelPreset(name, entry));
    }
    presets.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return presets;
  }

  Future<PanelPreset?> find(String name) async => (await list())
      .where((preset) => preset.name.toLowerCase() == name.toLowerCase())
      .firstOrNull;

  Future<void> save(
    String name,
    EditorArchive archive, {
    bool replace = false,
  }) async {
    final destination = _file(name);
    await directory.create(recursive: true);
    final existing = await find(name);
    if (existing != null && !replace) {
      throw FormatException(tr('A preset with this name already exists.'));
    }
    await writeEditorArchive(existing?.file ?? destination, archive);
  }

  Future<void> rename(PanelPreset preset, String name) async {
    if (name == preset.name) return;
    final destination = _file(name);
    final existing = await find(name);
    if (existing != null && existing.name != preset.name) {
      throw FormatException(tr('A preset with this name already exists.'));
    }
    await preset.file.rename(destination.path);
  }

  Future<void> delete(PanelPreset preset) => preset.file.delete();

  File _file(String name) {
    if (nameError(name) case final message?) throw FormatException(message);
    return File('${directory.path}/$_prefix$name$_extension');
  }
}
