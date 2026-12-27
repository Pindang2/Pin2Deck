part of 'editor_workspace.dart';

extension _EditorWorkspaceProfiles on _EditorWorkspaceState {
  // The host sends the catalog immediately before the new layout. Never let a
  // second editor's switch attach a local draft to a different profile.
  void _receiveProfiles(EditorProfiles profiles) {
    final previous = _profiles?.active;
    _profiles = profiles;
    if (previous == null) {
      widget.rpc.profileId = profiles.active;
    } else if (previous != profiles.active) {
      _saved = null;
      if (!_dirty || _expectSwitch) {
        _resetForProfile(profiles.active);
      } else if (_staleProfile) {
        _notice(
          tr(
            'The profile changed in another window. Return to the original profile or discard changes.',
          ),
        );
      }
      _expectSwitch = false;
    }
  }

  void _resetForProfile(String id) {
    widget.rpc.profileId = id;
    _dirty = false;
    _draft = null;
    _panel = 0;
    _undoSteps.clear();
    _redoSteps.clear();
    _selection = const {};
    _clipboard = null;
    _nudgeRun = null;
    _dragStart = null;
    _webViewPreview = null;
    _previewSize = null;
    _clearLayerSearch();
    _stageKey.currentState?.fitToScreen();
  }

  Widget _profileButton(EditorProfiles profiles) => Tooltip(
    message: tr('Manage profiles'),
    child: SizedBox(
      height: 30,
      child: OutlinedButton(
        onPressed:
            !_busy && _connection.status == HostConnectionStatus.connected
            ? _manageProfiles
            : null,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          textStyle: const TextStyle(fontSize: 12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.dashboard_outlined, size: 15),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                _staleProfile
                    ? tr('Profile changed')
                    : profiles.displayName(profiles.active),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
    ),
  );

  Future<void> _manageProfiles() async {
    final profiles = _profiles!;
    final change = await showDialog<JsonObject>(
      context: context,
      builder: (context) =>
          _ProfilesDialog(profiles, allowCreate: !_staleProfile),
    );
    if (!mounted || change == null || _busy || profiles != _profiles) return;
    final switching =
        change['operation'] == 'switch' || change['operation'] == 'create';
    if (switching && _dirty && change['id'] != widget.rpc.profileId) {
      if (_staleProfile) {
        _notice(
          tr(
            'Return to the original profile and save, or discard changes first.',
          ),
        );
        return;
      }
      final copying = change['source'] == 'current';
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Save the current profile?')),
          content: Text(
            copying
                ? tr(
                    'If you skip saving, the last saved layout will be copied and current changes will be lost.',
                  )
                : tr('Switching without saving will discard current changes.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Don’t save')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Save')),
            ),
          ],
        ),
      );
      if (!mounted || save == null || profiles != _profiles) return;
      if (save) {
        await _save();
        if (!mounted || _dirty || profiles != _profiles) return;
      }
    }
    _updateView(() {
      _changingProfile = true;
      _expectSwitch = switching && !_staleProfile;
    });
    try {
      await widget.rpc.changeProfile(profiles.active, change);
    } on Exception {
      _expectSwitch = false;
      if (mounted) {
        _notice(
          tr(
            'Could not change profile. Check the connection and profile file.',
          ),
        );
      }
    } finally {
      if (mounted) _updateView(() => _changingProfile = false);
    }
  }
}

class _ProfilesDialog extends StatelessWidget {
  const _ProfilesDialog(this.profiles, {required this.allowCreate});
  final EditorProfiles profiles;
  final bool allowCreate;

  Future<void> _name(BuildContext context, {String? id, String? source}) async {
    final oldName = id == null ? null : profiles.displayName(id);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _TextPrompt(
        title: id == null ? tr('New profile') : tr('Rename profile'),
        label: tr('Profile name'),
        initial: oldName ?? '',
        maxLength: 48,
        confirmLabel: id == null ? tr('Create and switch') : tr('Rename'),
        validator: (name) {
          if (name.isEmpty) return tr('Enter a name.');
          if (profiles.names.entries.any(
            (entry) =>
                entry.key != id &&
                (entry.value.toLowerCase() == name.toLowerCase() ||
                    profiles.displayName(entry.key).toLowerCase() ==
                        name.toLowerCase()),
          )) {
            return tr('A profile with this name already exists.');
          }
          return null;
        },
      ),
    );
    if (!context.mounted || name == null || name == oldName) return;
    Navigator.pop<JsonObject>(context, {
      'operation': id == null ? 'create' : 'rename',
      'name': name,
      'id': ?id,
      'source': ?source,
    });
  }

  Future<void> _delete(BuildContext context, String id) async {
    final confirmed = await _confirmPresetChange(
      context,
      title: tr('Delete profile'),
      message: tr(
        'Delete all panels and button actions in “{p0}”? This cannot be undone.',
        [profiles.displayName(id)],
      ),
      confirmLabel: tr('Delete'),
    );
    if (confirmed && context.mounted) {
      Navigator.pop<JsonObject>(context, {'operation': 'delete', 'id': id});
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Profiles')),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'Switching profiles changes the panels on all connected devices.',
            ),
          ),
          const SizedBox(height: 16),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final entry in profiles.names.entries)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    selected: entry.key == profiles.active,
                    selectedTileColor: Theme.of(
                      context,
                    ).colorScheme.secondaryContainer,
                    leading: Icon(
                      entry.key == profiles.active
                          ? Icons.check_circle_outline
                          : Icons.dashboard_outlined,
                    ),
                    title: Text(
                      profiles.displayName(entry.key),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: entry.key == profiles.active
                        ? null
                        : () => Navigator.pop<JsonObject>(context, {
                            'operation': 'switch',
                            'id': entry.key,
                          }),
                    trailing: PopupMenuButton<String>(
                      tooltip: tr('Options for profile {p0}', [
                        profiles.displayName(entry.key),
                      ]),
                      onSelected: (value) => value == 'rename'
                          ? _name(context, id: entry.key)
                          : _delete(context, entry.key),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'rename',
                          child: Text(tr('Rename')),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          enabled: entry.key != profiles.active && allowCreate,
                          child: Text(tr('Delete')),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Close')),
      ),
      MenuAnchor(
        menuChildren: [
          for (final source in {
            'current': tr('Duplicate current profile'),
            'landscape': tr('Start with landscape'),
            'portrait': tr('Start with portrait'),
          }.entries)
            MenuItemButton(
              onPressed: () => _name(context, source: source.key),
              child: Text(source.value),
            ),
        ],
        builder: (context, controller, _) => FilledButton.icon(
          onPressed: allowCreate
              ? () => controller.isOpen ? controller.close() : controller.open()
              : null,
          icon: const Icon(Icons.add),
          label: Text(tr('New profile')),
        ),
      ),
    ],
  );
}
