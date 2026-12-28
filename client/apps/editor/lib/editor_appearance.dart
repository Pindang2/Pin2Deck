import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'editor_data.dart';

ThemeData editorTheme(Brightness brightness) {
  final seed = ColorScheme.fromSeed(
    seedColor: const Color(0xff006552),
    brightness: brightness,
  );
  final colors = brightness == Brightness.light
      ? seed.copyWith(
          surface: const Color(0xfff3f8f5),
          surfaceContainerLowest: const Color(0xfff9fcfa),
          surfaceContainerLow: const Color(0xffedf4f0),
          surfaceContainer: const Color(0xffeaf2ed),
          surfaceContainerHigh: const Color(0xffe4ede8),
          surfaceContainerHighest: const Color(0xffe2ece7),
          onSurface: const Color(0xff172d26),
          onSurfaceVariant: const Color(0xff506a60),
          outlineVariant: const Color(0xffcfddd5),
          primary: const Color(0xff006552),
          primaryContainer: const Color(0xffc8e7dc),
          onPrimaryContainer: const Color(0xff006552),
        )
      : seed;
  return ThemeData(
    colorScheme: colors,
    fontFamily: AppFonts.family,
    fontFamilyFallback: AppFonts.fallback,
  );
}

class EditorAppearanceStore {
  const EditorAppearanceStore(File? file) : _file = file, _local = false;

  const EditorAppearanceStore.local() : _file = null, _local = true;

  final File? _file;
  final bool _local;

  File? get file {
    if (!_local) return _file;
    final root = editorDataPath;
    return root == null ? null : File('$root/editor-theme');
  }

  Future<ThemeMode> load() async {
    final target = file;
    if (target == null) return ThemeMode.system;
    try {
      return switch ((await target.readAsString()).trim()) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } on FileSystemException {
      return ThemeMode.system;
    }
  }

  File? get _languageFile {
    final folder = file?.parent;
    return folder == null ? null : File('${folder.path}/editor-language');
  }

  Future<String?> loadLanguage() async {
    final target = _languageFile;
    if (target == null) return null;
    try {
      final value = (await target.readAsString()).trim();
      return deckLanguageTags.contains(value) ? value : null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> saveLanguage(String? tag) {
    if (tag != null && !deckLanguageTags.contains(tag)) {
      throw ArgumentError.value(tag, 'tag');
    }
    return _write(_languageFile, tag ?? 'system');
  }

  Future<void> save(ThemeMode mode) => _write(file, mode.name);

  Future<void> _write(File? target, String value) async {
    if (target == null) {
      throw FileSystemException(tr('Windows app data folder not found.'));
    }
    await target.parent.create(recursive: true);
    final staging = await target.parent.createTemp('.editor-setting-');
    final entry = File('${staging.path}/value');
    try {
      await entry.writeAsString(value, flush: true);
      await entry.rename(target.path);
    } finally {
      if (await entry.exists()) await entry.delete();
      await staging.delete();
    }
  }
}

class EditorAppearanceDialog extends StatelessWidget {
  const EditorAppearanceDialog({super.key, required this.mode});

  final ThemeMode mode;

  @override
  Widget build(BuildContext context) => SimpleDialog(
    title: Text(tr('Editor theme')),
    children: [
      RadioGroup<ThemeMode>(
        groupValue: mode,
        onChanged: (value) => Navigator.pop(context, value),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RadioListTile(
              value: ThemeMode.system,
              title: Text(tr('System default')),
            ),
            RadioListTile(value: ThemeMode.light, title: Text(tr('Light'))),
            RadioListTile(value: ThemeMode.dark, title: Text(tr('Dark'))),
          ],
        ),
      ),
    ],
  );
}
