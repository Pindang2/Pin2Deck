import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'editor_macro.dart';
import 'editor_rpc.dart';

enum ArchiveKind { backup, preset }

class EditorArchive {
  const EditorArchive({
    required this.kind,
    required this.layout,
    required this.actions,
    required this.images,
  });

  final ArchiveKind kind;
  final Layout layout;
  final Map<String, JsonObject> actions;
  final Map<String, String> images;

  EditorArchive withoutActions() => EditorArchive(
    kind: kind,
    layout: layout,
    actions: const {},
    images: {
      for (final hash in _imageHashes(layout, const []))
        if (images[hash] case final String data) hash: data,
    },
  );

  List<({String label, JsonObject action})> get reviewedActions => [
    for (final panel in layout.panels)
      for (final item in panel.widgets)
        if (actions[item.id] case final JsonObject action
            when item.type == 'button')
          (
            label:
                '${panel.displayTitle} · ${item.displayStyle['text'] ?? item.displayStyle['label'] ?? item.id}',
            action: action,
          ),
  ];

  static const _format = 'pin2deck';
  static const _version = 1;
  static const _maxImageBytes = 1024 * 1024;
  static final _actionId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final _assetHash = RegExp(r'^[0-9a-f]{64}$');

  static EditorArchive decode(String text, ArchiveKind kind) {
    try {
      final json = jsonDecode(text) as JsonObject;
      if (json['format'] != _format ||
          json['version'] != _version ||
          json['kind'] != kind.name) {
        throw FormatException(tr('Unsupported Pin2Deck file format.'));
      }
      final layout = Layout.fromJson(
        json['layout'] as JsonObject,
      ).splitDiscordWidgets();
      final panels = layout.panels;
      bool dimension(num value) => value.isFinite && value > 0;
      if ((kind == ArchiveKind.preset && panels.length != 1) ||
          !dimension(layout.canvas.width) ||
          !dimension(layout.canvas.height) ||
          panels.map((panel) => panel.id).toSet().length != panels.length ||
          panels.any(
            (panel) =>
                panel.widgets.map((item) => item.id).toSet().length !=
                panel.widgets.length,
          ) ||
          _widgets(layout).any(
            (item) =>
                !item.bounds.x.isFinite ||
                !item.bounds.y.isFinite ||
                !dimension(item.bounds.width) ||
                !dimension(item.bounds.height),
          )) {
        throw FormatException(tr('Invalid layout dimensions or identifiers.'));
      }

      final buttonIds = _buttonIds(layout);
      final actions = <String, JsonObject>{};
      for (final entry in (json['actions'] as JsonObject).entries) {
        final action = entry.value as JsonObject;
        if (!buttonIds.contains(entry.key) || !validButtonAction(action)) {
          throw FormatException(tr('Invalid button action settings.'));
        }
        actions[entry.key] = action;
      }
      final hashes = _imageHashes(layout, actions.values);
      final images = <String, String>{};
      for (final entry in (json['images'] as JsonObject).entries) {
        final data = entry.value as String;
        if (!hashes.contains(entry.key) ||
            data.length > ((_maxImageBytes + 2) ~/ 3) * 4) {
          throw FormatException(tr('Invalid image data.'));
        }
        final bytes = base64Decode(data);
        if (bytes.isEmpty ||
            bytes.length > _maxImageBytes ||
            sha256.convert(bytes).toString() != entry.key) {
          throw FormatException(tr('Image data does not match the original.'));
        }
        images[entry.key] = data;
      }
      if (images.length != hashes.length) {
        throw FormatException(tr('A required image is missing from the file.'));
      }
      return EditorArchive(
        kind: kind,
        layout: layout,
        actions: actions,
        images: images,
      );
    } on TypeError {
      throw FormatException(tr('Invalid Pin2Deck file data.'));
    }
  }

  String encode() => jsonEncode({
    'format': _format,
    'version': _version,
    'kind': kind.name,
    'layout': layout.toJson(),
    'actions': actions,
    'images': images,
  });

  static Iterable<WidgetLayout> _widgets(Layout layout) =>
      layout.panels.expand((panel) => panel.widgets);

  static Set<String> _buttonIds(Layout layout) => {
    for (final item in _widgets(layout))
      if (item.type == 'button') item.id,
  };

  static Set<String> _imageHashes(
    Layout layout,
    Iterable<JsonObject> actions,
  ) => {
    for (final item in _widgets(layout))
      if (item.style['hash'] case final String hash
          when item.type == 'image' && _assetHash.hasMatch(hash))
        hash,
    for (final action in actions) ...macroImageHashes(action),
  };
}

class EditorArchiveTransfer {
  const EditorArchiveTransfer(this.rpc, this.loadImage);

  final EditorRpc rpc;
  final Future<Uint8List?> Function(String hash) loadImage;

  Future<EditorArchive> capture(
    Layout layout,
    ArchiveKind kind, {
    bool includeActions = true,
  }) async {
    final actions = <String, JsonObject>{};
    final ids = includeActions ? EditorArchive._buttonIds(layout) : <String>{};
    for (final id in ids.where(EditorArchive._actionId.hasMatch)) {
      final reply = await rpc.request('editor.action.get', {'buttonId': id});
      if (reply['ok'] != true) {
        throw FormatException(tr('Could not read button actions.'));
      }
      if (reply['action'] case final JsonObject action) actions[id] = action;
    }
    final images = <String, String>{};
    for (final hash in EditorArchive._imageHashes(layout, actions.values)) {
      final bytes = await loadImage(hash);
      if (bytes == null || bytes.isEmpty) {
        throw FormatException(tr('Could not read the image for backup.'));
      }
      images[hash] = base64Encode(bytes);
    }
    return EditorArchive(
      kind: kind,
      layout: layout,
      actions: actions,
      images: images,
    );
  }

  Future<Layout> restore(
    EditorArchive archive,
    String Function(String) newId, {
    CanvasSize? canvas,
  }) async {
    final layout = canvas == null
        ? archive.layout
        : archive.layout.resizeCanvas(canvas);
    final buttonIds = <String, String>{};
    final targetIds = <String, String>{};
    final ambiguousTargets = <String>{};
    WidgetLayout restoreWidget(WidgetLayout item) {
      final id = switch (item.type) {
        'button' => buttonIds.putIfAbsent(item.id, () => newId('button')),
        _ when archive.kind == ArchiveKind.preset => newId(item.type),
        _ => item.id,
      };
      if (targetIds.containsKey(item.id)) ambiguousTargets.add(item.id);
      targetIds[item.id] = id;
      return id == item.id ? item : item.copyWith(id: id);
    }

    final restored = Layout(
      canvas: layout.canvas,
      theme: layout.theme,
      audioDevices: layout.audioDevices,
      panels: [
        for (final panel in layout.panels)
          Panel(
            id: panel.id,
            title: panel.title,
            customTitle: panel.customTitle,
            widgets: panel.widgets.map(restoreWidget).toList(),
          ),
      ],
    );
    targetIds.removeWhere((id, _) => ambiguousTargets.contains(id));

    for (final entry in archive.images.entries) {
      final reply = await rpc.request('editor.asset.put', {
        'data': entry.value,
      });
      if (reply['ok'] != true || reply['hash'] != entry.key) {
        throw FormatException(tr('Could not restore images to the host.'));
      }
    }

    // Keep the current layout's actions intact until the restored draft is saved.
    final attempted = <String>[];
    try {
      for (final entry in archive.actions.entries) {
        final copy = buttonIds[entry.key]!;
        final reply = await rpc.request('editor.action.import', {
          'buttonId': copy,
          'action': remapMacroTargets(entry.value, targetIds),
        });
        if (reply['ok'] != true) {
          throw FormatException(
            tr('Could not restore button actions to the host.'),
          );
        }
        attempted.add(copy);
      }
    } on Exception {
      for (final id in attempted) {
        try {
          await rpc.request('editor.action.save', {
            'buttonId': id,
            'action': null,
          });
        } on Exception {
          // Fresh IDs are unreachable from the current layout if the host disconnects.
        }
      }
      rethrow;
    }
    return restored;
  }
}

Future<void> writeEditorArchive(File file, EditorArchive archive) async {
  final staging = await file.parent.createTemp('.pin2deck-');
  try {
    final copy = await File(
      '${staging.path}/archive.json',
    ).writeAsString(archive.encode(), flush: true);
    await copy.rename(file.path);
  } finally {
    final remaining = File('${staging.path}/archive.json');
    if (await remaining.exists()) await remaining.delete();
    await staging.delete();
  }
}
