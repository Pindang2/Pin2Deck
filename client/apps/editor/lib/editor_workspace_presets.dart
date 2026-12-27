part of 'editor_workspace.dart';

List<XTypeGroup> get _presetFiles => [
  XTypeGroup(label: tr('Pin2Deck panel preset'), extensions: ['json']),
];

extension _EditorWorkspacePresets on _EditorWorkspaceState {
  Future<void> _savePanelPreset() => _withArchive(() async {
    final panel = _active;
    if (panel == null) return;
    final canvas = _draft!.canvas;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _TextPrompt(
        title: tr('Save panel preset'),
        label: tr('Preset name'),
        initial: panel.displayTitle,
        maxLength: 48,
        validator: PanelPresetStore.nameError,
        confirmLabel: tr('Save'),
      ),
    );
    if (!mounted || name == null) return;
    final store = PanelPresetStore.local();
    final existing = await store.find(name);
    if (!mounted) return;
    if (existing != null) {
      final replace = await _confirmPresetChange(
        context,
        title: tr('Overwrite preset'),
        message: tr('Replace the preset “{p0}” with the current panel?', [
          name,
        ]),
        confirmLabel: tr('Overwrite'),
      );
      if (!mounted || !replace) return;
    }
    final archive = await _archiveTransfer.capture(
      Layout(canvas: canvas, panels: [panel]),
      ArchiveKind.preset,
    );
    if (!mounted) return;
    final include = await reviewArchiveActions(
      context,
      archive.reviewedActions,
    );
    if (!mounted || include == null) return;
    await store.save(
      name,
      include ? archive : archive.withoutActions(),
      replace: existing != null,
    );
    if (mounted) _notice(tr('Preset “{p0}” saved.', [name]));
  });

  Future<void> _showPanelPresets() async {
    final panel = _active;
    if (_busy || panel == null) return;
    final chosen = await _pickPanelPreset(
      context,
      description: tr('Ready to apply to panel “{p0}”.', [panel.displayTitle]),
      selectLabel: tr('Apply'),
    );
    if (!mounted || chosen == null || _active?.id != panel.id) return;
    await _usePanelPreset(chosen, (widgets) {
      if (_active?.id != panel.id) return;
      _changeWidgets(widgets, selection: const {});
      _notice(
        tr('Preset “{p0}” applied. Press Ctrl+S to update the host.', [
          chosen.name,
        ]),
      );
    });
  }

  Future<PanelPreset?> _pickPanelPreset(
    BuildContext dialogContext, {
    required String description,
    required String selectLabel,
  }) async {
    try {
      final store = PanelPresetStore.local();
      return await showDialog<PanelPreset>(
        context: dialogContext,
        barrierDismissible: false,
        builder: (_) => _PanelPresetDialog(
          store: store,
          description: _canArchive
              ? description
              : tr('Connect to the host to use presets.'),
          selectLabel: selectLabel,
          canSelect: _canArchive,
        ),
      );
    } on FileSystemException {
      if (mounted) _notice(tr('Could not open the presets folder.'));
      return null;
    }
  }

  Future<void> _usePanelPreset(
    PanelPreset preset,
    void Function(List<WidgetLayout>) apply,
  ) async {
    if (!_canArchive) {
      _notice(tr('Connect to the host before using presets.'));
      return;
    }
    await _withArchive(() async {
      final archive = await preset.read();
      if (!mounted) return;
      final include = await reviewArchiveActions(
        context,
        archive.reviewedActions,
      );
      if (!mounted || include == null) return;
      final restored = await _archiveTransfer.restore(
        include ? archive : archive.withoutActions(),
        _newId,
        canvas: _draft!.canvas,
      );
      if (!mounted) return;
      apply(restored.resizeCanvas(_draft!.canvas).panels.single.widgets);
    });
  }
}

enum _PresetAction { rename, export, delete }

class _PanelPresetDialog extends StatefulWidget {
  const _PanelPresetDialog({
    required this.store,
    required this.description,
    required this.selectLabel,
    required this.canSelect,
  });

  final PanelPresetStore store;
  final String description;
  final String selectLabel;
  final bool canSelect;

  @override
  State<_PanelPresetDialog> createState() => _PanelPresetDialogState();
}

class _PanelPresetDialogState extends State<_PanelPresetDialog> {
  List<PanelPreset> _presets = [];
  bool _working = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_run(() async => null));
  }

  Future<void> _run(Future<String?> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      final message = await action();
      final presets = await widget.store.list();
      if (!mounted) return;
      setState(() {
        _presets = presets;
        _message = message;
      });
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _message = error.source == null
              ? error.message
              : tr('Could not read the preset file.');
        });
      }
    } on Exception {
      if (mounted) {
        setState(
          () => _message = tr('Could not complete the preset file operation.'),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<String?> _askName({
    required String title,
    required String initial,
    required String confirmLabel,
    PanelPreset? renaming,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _TextPrompt(
      title: title,
      label: tr('Preset name'),
      initial: initial,
      maxLength: 48,
      confirmLabel: confirmLabel,
      validator: (name) {
        final error = PanelPresetStore.nameError(name);
        if (error != null) return error;
        if (_presets.any(
          (preset) =>
              preset != renaming &&
              preset.name.toLowerCase() == name.toLowerCase(),
        )) {
          return tr('A preset with this name already exists.');
        }
        return null;
      },
    ),
  );

  Future<String?> _rename(PanelPreset preset) async {
    final name = await _askName(
      title: tr('Rename preset'),
      initial: preset.name,
      confirmLabel: tr('Rename'),
      renaming: preset,
    );
    if (!mounted || name == null || name == preset.name) return null;
    await widget.store.rename(preset, name);
    return tr('Renamed to “{p0}”.', [name]);
  }

  Future<String?> _delete(PanelPreset preset) async {
    final confirmed = await _confirmPresetChange(
      context,
      title: tr('Delete preset'),
      message: tr('Delete preset “{p0}” from the list?', [preset.name]),
      confirmLabel: tr('Delete'),
    );
    if (!mounted || !confirmed) return null;
    await widget.store.delete(preset);
    return tr('Preset “{p0}” deleted.', [preset.name]);
  }

  Future<String?> _export(PanelPreset preset) async {
    final location = await getSaveLocation(
      suggestedName: preset.exportName,
      acceptedTypeGroups: _presetFiles,
    );
    if (!mounted || location == null) return null;
    final archive = await preset.read();
    await writeEditorArchive(File(location.path), archive);
    return tr('Preset “{p0}” exported.', [preset.name]);
  }

  Future<String?> _import() async {
    final file = await openFile(acceptedTypeGroups: _presetFiles);
    if (!mounted || file == null) return null;
    final archive = EditorArchive.decode(
      await file.readAsString(),
      ArchiveKind.preset,
    );
    if (!mounted) return null;
    final include = await reviewArchiveActions(
      context,
      archive.reviewedActions,
    );
    if (!mounted || include == null) return null;
    final name = await _askName(
      title: tr('Import panel preset'),
      initial: PanelPresetStore.suggestedName(file.name),
      confirmLabel: tr('Import'),
    );
    if (!mounted || name == null) return null;
    await widget.store.save(name, include ? archive : archive.withoutActions());
    return tr('Preset “{p0}” added to the list.', [name]);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: AlertDialog(
      title: Text(tr('Panel presets')),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.description),
            const SizedBox(height: 12),
            if (_working) const LinearProgressIndicator(),
            if (_presets.isEmpty && !_working)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(tr('No saved panel presets.')),
              ),
            if (_presets.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.min(
                    320,
                    MediaQuery.sizeOf(context).height * .4,
                  ),
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _presets.length,
                  itemBuilder: (_, index) => _presetRow(_presets[index]),
                ),
              ),
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(liveRegion: true, child: Text(message)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _working ? null : () => _run(_import),
          icon: const Icon(Icons.file_open_outlined),
          label: Text(tr('Import file')),
        ),
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    ),
  );

  Widget _presetRow(PanelPreset preset) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(preset.name, maxLines: 1, overflow: TextOverflow.ellipsis),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          onPressed: _working || !widget.canSelect
              ? null
              : () => Navigator.pop(context, preset),
          child: Text(widget.selectLabel),
        ),
        PopupMenuButton<_PresetAction>(
          tooltip: tr('Options for preset {p0}', [preset.name]),
          enabled: !_working,
          onSelected: (action) => _run(
            () => switch (action) {
              _PresetAction.rename => _rename(preset),
              _PresetAction.export => _export(preset),
              _PresetAction.delete => _delete(preset),
            },
          ),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: _PresetAction.rename,
              child: Text(tr('Rename')),
            ),
            PopupMenuItem(
              value: _PresetAction.export,
              child: Text(tr('Export file')),
            ),
            PopupMenuItem(
              value: _PresetAction.delete,
              child: Text(tr('Delete')),
            ),
          ],
        ),
      ],
    ),
  );
}

Future<bool> _confirmPresetChange(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ) ??
    false;
