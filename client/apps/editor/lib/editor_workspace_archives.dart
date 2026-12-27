part of 'editor_workspace.dart';

List<XTypeGroup> get _backupFiles => [
  XTypeGroup(label: tr('Pin2Deck backup'), extensions: ['json']),
];

extension _EditorWorkspaceArchives on _EditorWorkspaceState {
  Future<void> _withArchive(Future<void> Function() action) async {
    if (!_canArchive) return;
    _updateView(() => _archiving = true);
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) {
        _notice(
          error.source == null
              ? error.message
              : tr('Could not read the Pin2Deck file.'),
        );
      }
    } on Exception {
      if (mounted) {
        _notice(tr('Could not complete the backup or preset operation.'));
      }
    } finally {
      if (mounted) _updateView(() => _archiving = false);
    }
  }

  Future<void> _exportBackup() => _withArchive(() async {
    final suggestedName =
        'Pin2Deck-${DateTime.now().toIso8601String().split('T').first}.pin2deck.json';
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: _backupFiles,
    );
    if (!mounted || location == null) return;
    final archive = await _archiveTransfer.capture(_draft!, ArchiveKind.backup);
    await writeEditorArchive(File(location.path), archive);
    if (mounted) _notice(tr('Backup exported.'));
  });

  Future<void> _importBackup() => _withArchive(() async {
    final file = await openFile(acceptedTypeGroups: _backupFiles);
    if (!mounted || file == null) return;
    final archive = EditorArchive.decode(
      await file.readAsString(),
      ArchiveKind.backup,
    );
    if (!mounted) return;
    final include = await reviewArchiveActions(
      context,
      archive.reviewedActions,
    );
    if (!mounted || include == null) return;
    final restored = await _archiveTransfer.restore(
      include ? archive : archive.withoutActions(),
      _newId,
    );
    if (!mounted) return;
    _updateView(() {
      _rememberDraft();
      _selection = const {};
      _dirty = true;
      _clearLayerSearch();
      _replaceDraft(restored);
    });
    _notice(
      tr(
        'Backup loaded into the editor. Press Ctrl+S to apply it to the host.',
      ),
    );
  });
}
