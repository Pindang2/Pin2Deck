part of 'editor_workspace.dart';

extension _EditorWorkspaceHelp on _EditorWorkspaceState {
  Future<void> _showAbout() async {
    String? version;
    try {
      version = await _editorWindow.invokeMethod<String>('appVersion');
    } on MissingPluginException {
      // Older Windows runners do not expose their version.
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _Pin2DeckAboutDialog(version: version),
    );
  }

  void _selectWorkspaceMenu(_WorkspaceMenu item) {
    switch (item) {
      case _WorkspaceMenu.language:
        widget.onLanguage?.call();
      case _WorkspaceMenu.appearance:
        widget.onAppearance?.call();
      case _WorkspaceMenu.theme:
        unawaited(_changeClientTheme());
      case _WorkspaceMenu.audioDevices:
        unawaited(_editAudioDevices());
      case _WorkspaceMenu.exportBackup:
        unawaited(_exportBackup());
      case _WorkspaceMenu.importBackup:
        unawaited(_importBackup());
      case _WorkspaceMenu.discord:
        widget.onSettings?.call();
      case _WorkspaceMenu.obs:
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => ObsSettingsDialog(rpc: widget.rpc),
          ),
        );
      case _WorkspaceMenu.revert:
        _revert();
      case _WorkspaceMenu.about:
        unawaited(_showAbout());
      case _WorkspaceMenu.shortcuts:
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => const _ShortcutsDialog(),
          ),
        );
    }
  }
}

class _Pin2DeckAboutDialog extends StatelessWidget {
  const _Pin2DeckAboutDialog({required this.version});

  final String? version;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Pin2DeckWordmark(
          color: Theme.of(context).colorScheme.onSurface,
          height: 24,
        ),
        if (version case final value?) ...[
          const SizedBox(height: 8),
          Text(
            tr('Version {p0}', [value]),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ],
    ),
    scrollable: true,
    content: SizedBox(
      width: 360,
      child: Text(
        tr(
          'Pin2Deck turns your Android device into a dashboard for your Windows PC. Monitor system performance and control media, volume and Discord. Arrange panels and widgets and assign frequent actions to buttons.',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => showPin2DeckLicenses(context),
        child: Text(tr('Open source licenses')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Close')),
      ),
    ],
  );
}

class _ShortcutsDialog extends StatelessWidget {
  const _ShortcutsDialog();

  static Map<String, List<(String, String)>> get _sections => {
    tr('Canvas'): [
      (tr('Pan canvas'), tr('Middle drag / Space + left drag')),
      (tr('Zoom'), tr('Ctrl + wheel')),
      (tr('Fit to screen'), 'Alt+/'),
    ],
    tr('Edit'): [
      (tr('Save'), 'Ctrl+S'),
      (tr('Undo'), 'Ctrl+Z'),
      (tr('Redo'), 'Ctrl+Y / Ctrl+Shift+Z'),
      (tr('New panel'), 'Ctrl+N'),
      (tr('Select all'), 'Ctrl+A'),
      (tr('Deselect'), 'Esc'),
      (tr('Select a widget inside a group'), tr('Ctrl + click')),
      (tr('Toggle widget or group selection'), tr('Shift + click')),
      (tr('Select area'), tr('Drag on empty canvas / Shift + drag')),
      (tr('Cut / copy widgets'), 'Ctrl+X / Ctrl+C'),
      (tr('Paste widgets or clipboard image'), 'Ctrl+V'),
      (tr('Duplicate'), 'Ctrl+D'),
      (tr('Delete'), 'Delete'),
      (tr('Move 1 pixel'), tr('Arrow keys')),
      (tr('Move 10 pixels'), tr('Shift + arrow keys')),
    ],
    tr('Layers'): [
      (tr('Group / ungroup'), 'Ctrl+G / Ctrl+Shift+G'),
      (tr('Lock / unlock'), 'Ctrl+L'),
      (tr('Bring forward / send backward'), 'Ctrl+] / Ctrl+['),
      (tr('Bring to front / send to back'), 'Ctrl+Shift+] / Ctrl+Shift+['),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(tr('Shortcuts')),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final section in _sections.entries) ...[
              if (section.key != _sections.keys.first)
                const Divider(height: 24),
              Text(section.key, style: theme.textTheme.titleSmall),
              const SizedBox(height: 5),
              for (final (action, keys) in section.value)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(action)),
                      const SizedBox(width: 16),
                      Flexible(
                        flex: 2,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            keys,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}
