part of 'editor_workspace.dart';

const _editorWindow = MethodChannel('pin2deck/editor-window');

extension _EditorWorkspaceImages on _EditorWorkspaceState {
  bool get _canPaste => _clipboard != null || Platform.isWindows;

  Future<int?> _readClipboardSequence() async {
    if (!Platform.isWindows) return null;
    try {
      return await _editorWindow.invokeMethod<int>('clipboardSequence');
    } on Exception {
      return null;
    }
  }

  Future<void> _paste({Offset? at}) async {
    final panel = _active;
    if (_busy || panel == null) return;
    final point =
        at ?? _stageKey.currentState?.canvasPointer ?? const Offset(32, 32);
    try {
      if (Platform.isWindows) {
        final internal = await _clipboardSequenceAtCopy;
        final system = await _readClipboardSequence();
        if (!mounted || _active?.id != panel.id) return;
        if (_clipboard == null || internal == null || system != internal) {
          final image = await _editorWindow.invokeMapMethod<Object?, Object?>(
            'readImageClipboard',
          );
          if (!mounted || _active?.id != panel.id) return;
          if (image case {'bytes': final Uint8List bytes}) {
            final hash = await uploadEditorImageBytes(
              widget.rpc,
              bytes,
              svg: image['svg'] == true,
            );
            _pasteImageAsset(panel.id, point, hash);
            return;
          }
          if (image case {'paths': final List<Object?> entries}) {
            final paths = entries.whereType<String>().where((path) {
              final lower = path.toLowerCase();
              return lower.endsWith('.svg') || lower.endsWith('.png');
            });
            if (paths.isNotEmpty) {
              await _placeDroppedImages(panel.id, point, null, paths);
              return;
            }
          }
          final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
          if (!mounted || _active?.id != panel.id) return;
          if (text != null && text.isNotEmpty) {
            final bytes = utf8.encode(text);
            if (isSvgImage(bytes)) {
              final hash = await uploadEditorImageBytes(
                widget.rpc,
                bytes,
                svg: true,
              );
              _pasteImageAsset(panel.id, point, hash);
              return;
            }
          }
        }
      }
    } on MissingPluginException {
      // Existing widget paste also works with older runners.
    } on FormatException catch (error) {
      if (mounted) _notice(error.message);
      return;
    } on Exception {
      if (mounted) _notice(tr('Could not import image from clipboard.'));
      return;
    }
    if (!mounted || _active?.id != panel.id) return;
    if (_clipboard != null) {
      await _pasteSelection(at: at);
    } else {
      _notice(tr('No image or widgets to paste.'));
    }
  }

  void _pasteImageAsset(String panelId, Offset point, String hash) {
    if (!mounted || _active?.id != panelId) return;
    final item = withEditorImage(_createWidget('image', at: point), hash: hash);
    _changeWidgets([..._items, item], selection: {item.id});
    _workspaceFocus.requestFocus();
  }

  Future<void> _image(WidgetLayout item) async {
    final panelId = _active?.id;
    final source = await showDialog<ImageSourceSelection>(
      context: context,
      builder: (_) => EditorImageSourceDialog(
        remote: ImageUrlSource.of(item.style),
        hasFile: item.style['hash'] is String,
      ),
    );
    if (!mounted || source == null) return;
    final (path: path, remote: remote) = source;
    try {
      final hash = remote == null && path.isNotEmpty
          ? await uploadEditorImage(widget.rpc, path)
          : null;
      if (!mounted || _active?.id != panelId || _selected?.id != item.id) {
        return;
      }
      _replaceWidget(withEditorImage(_selected!, hash: hash, remote: remote));
    } on FormatException catch (error) {
      if (mounted) _notice(error.message);
    } on Exception {
      if (mounted) _notice(tr('Could not import image.'));
    }
  }

  Future<void> _receiveFileDrop(MethodCall call) async {
    if (call.method != 'dropFiles' ||
        !mounted ||
        _busy ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (call.arguments case {
      'x': final num x,
      'y': final num y,
      'paths': final List<Object?> paths,
    } when x.isFinite && y.isFinite) {
      final panel = _active;
      final ratio = View.of(context).devicePixelRatio;
      final point = _stageKey.currentState?.canvasPointAt(
        Offset(x / ratio, y / ratio),
      );
      if (panel == null || point == null || paths.isEmpty) return;

      final layer = panel.widgets.reversed
          .where(
            (item) =>
                !item.layer.hidden && widgetRect(item.bounds).contains(point),
          )
          .firstOrNull;
      final target = layer?.type == 'image' ? layer : null;
      if (target?.layer.locked == true) {
        _notice(tr('Unlock the layer to replace the image.'));
        return;
      }
      final previous = _lastFileDrop;
      final completed = Completer<void>();
      _lastFileDrop = completed.future;
      try {
        await previous;
        if (mounted) {
          await _placeDroppedImages(
            panel.id,
            point,
            target?.id,
            paths.whereType<String>(),
          );
        }
      } finally {
        completed.complete();
      }
    }
  }

  Future<void> _placeDroppedImages(
    String panelId,
    Offset point,
    String? targetId,
    Iterable<String> paths,
  ) async {
    final hashes = <String>[];
    var failures = 0;
    String? errorMessage;
    for (final path in paths) {
      try {
        hashes.add(await uploadEditorImage(widget.rpc, path));
      } on FormatException catch (error) {
        errorMessage ??= error.message;
        failures++;
      } on Exception {
        failures++;
      }
      if (!mounted) return;
    }
    if (hashes.isEmpty) {
      _notice(errorMessage ?? tr('Could not import image.'));
      return;
    }

    final panels = [...?_draft?.panels];
    final panelIndex = panels.indexWhere((panel) => panel.id == panelId);
    if (panelIndex < 0) return;
    final panel = panels[panelIndex];
    final items = [...panel.widgets];
    final selected = <String>{};
    if (targetId != null) {
      final index = items.indexWhere((item) => item.id == targetId);
      if (index < 0 ||
          items[index].layer.locked ||
          items[index].type != 'image') {
        return;
      }
      items[index] = withEditorImage(items[index], hash: hashes.removeAt(0));
      selected.add(targetId);
    }
    for (final (index, hash) in hashes.indexed) {
      final step = (index + (targetId == null ? 0 : 1)) * 24.0;
      final item = _createWidget('image', at: point + Offset(step, step));
      items.add(withEditorImage(item, hash: hash));
      selected.add(item.id);
    }
    panels[panelIndex] = Panel(
      id: panel.id,
      title: panel.title,
      customTitle: panel.customTitle,
      widgets: items,
    );
    final current = _active?.id == panelId;
    _changePanels(
      panels,
      selection: current ? selected : null,
      refreshBindings: current,
    );
    if (current) _workspaceFocus.requestFocus();
    if (failures > 0) {
      _notice(tr('Images not imported  ·  {p0}', [failures]));
    }
  }
}
