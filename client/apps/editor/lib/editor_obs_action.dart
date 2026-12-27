import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

typedef ObsCatalog = Future<JsonObject> Function();
typedef ObsActionSelection = ({ObsAction? action});
typedef _Target = ({String name, String? owner, int? id, bool? group});

class EditorObsActionDialog extends StatefulWidget {
  const EditorObsActionDialog({super.key, required this.catalog, this.current});

  final ObsCatalog catalog;
  final ObsAction? current;

  @override
  State<EditorObsActionDialog> createState() => _EditorObsActionDialogState();
}

class _EditorObsActionDialogState extends State<EditorObsActionDialog> {
  late ObsActionKind _kind = widget.current?.kind ?? ObsActionKind.record;
  late ObsActionGroup _group = _kind.group;
  late _Target? _target = widget.current?.target == null
      ? null
      : (
          name: widget.current!.target!,
          owner: _kind == ObsActionKind.sceneTransition
              ? null
              : widget.current!.scene,
          id: widget.current!.itemId,
          group: widget.current!.group,
        );
  late String? _scene = widget.current?.scene;
  late String? _mode = widget.current?.mode;
  late bool _hold = widget.current?.hold ?? true;
  late final _time = TextEditingController(
    text: widget.current?.durationMs?.toString(),
  );
  late final _chapter = TextEditingController(
    text: widget.current?.chapterName,
  );
  JsonObject _data = const {};
  bool _loading = true;
  bool _requesting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_requesting) return;
    _requesting = true;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var data = await widget.catalog();
      if (data['status'] == 'connected' && !data.containsKey('scenes')) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (mounted) data = await widget.catalog();
      }
      if (mounted) setState(() => _data = data);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = tr('Could not load the OBS list from the host.'),
        );
      }
    } finally {
      _requesting = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _time.dispose();
    _chapter.dispose();
    super.dispose();
  }

  void _selectKind(ObsActionKind kind) {
    if (_kind == kind) return;
    _kind = kind;
    _target = null;
    _scene = null;
    _mode = null;
    _hold = true;
    _time.clear();
    _chapter.clear();
    _error = null;
  }

  void _submit() {
    final durationText = _time.text.trim();
    final duration = int.tryParse(durationText);
    if (durationText.isNotEmpty &&
        (duration == null || duration < 50 || duration > 20000)) {
      setState(
        () => _error = tr(
          'Enter a transition duration between 50 and 20,000 ms.',
        ),
      );
      return;
    }
    final chapter = _chapter.text.trim();
    final selected = _target;
    final current = widget.current;
    // An existing selection retains its collection when opening the editor on another collection.
    final collection = _kind.requiresCollection
        ? (current?.kind == _kind &&
                  current?.target == selected?.name &&
                  current?.scene ==
                      (_kind == ObsActionKind.sceneTransition
                          ? _scene
                          : selected?.owner) &&
                  current?.itemId == selected?.id
              ? current?.collection ?? obsString(_data['collection'])
              : obsString(_data['collection']))
        : null;
    Navigator.pop<ObsActionSelection>(context, (
      action: ObsAction(
        kind: _kind,
        target: _mode == 'clear' ? null : selected?.name,
        scene: _kind == ObsActionKind.sceneTransition
            ? _scene
            : selected?.owner,
        itemId: selected?.id,
        group: selected?.group,
        collection: collection,
        mode: _mode,
        durationMs: _mode == 'clear' ? null : duration,
        hold: _kind.supportsHold && _hold,
        chapterName: chapter.isEmpty ? null : chapter,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final capabilities = obsStrings(_data['capabilities']);
    final connected = _data['status'] == 'connected';
    final supported = !connected || capabilities.contains(_kind.name);
    final needsTarget =
        _kind.targetType != ObsTarget.none &&
        !(_kind == ObsActionKind.sceneTransition && _mode == 'clear');
    final needsScene = _kind == ObsActionKind.sceneTransition;
    final choices = _choices(_kind.targetType);
    final sceneNames = obsStrings(_data['scenes']);
    final canSubmit =
        supported &&
        (!needsTarget || _target != null) &&
        (!needsScene || _scene != null);
    return AlertDialog(
      title: Text(tr('Choose OBS action')),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<ObsActionGroup>(
              segments: [
                for (final group in ObsActionGroup.values)
                  ButtonSegment(value: group, label: Text(group.label)),
              ],
              selected: {_group},
              showSelectedIcon: false,
              onSelectionChanged: (groups) => setState(() {
                _group = groups.single;
                _selectKind(
                  ObsActionKind.values.firstWhere(
                    (kind) => kind.group == _group,
                  ),
                );
              }),
            ),
            const SizedBox(height: 14),
            DropdownMenu<ObsActionKind>(
              key: ValueKey(_group),
              expandedInsets: EdgeInsets.zero,
              initialSelection: _kind,
              label: Text(tr('Action')),
              onSelected: (kind) {
                if (kind != null) setState(() => _selectKind(kind));
              },
              dropdownMenuEntries: [
                for (final kind in ObsActionKind.values.where(
                  (kind) => kind.group == _group,
                ))
                  DropdownMenuEntry(value: kind, label: kind.label),
              ],
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (!_loading && (!connected || !supported))
              Row(
                children: [
                  Expanded(
                    child: Text(
                      connected
                          ? tr(
                              'The connected OBS instance does not support this action.',
                            )
                          : obsConnectionLabel(_data['status']),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                  IconButton(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    tooltip: tr('Refresh OBS list'),
                  ),
                ],
              ),
            if (_kind == ObsActionKind.scene ||
                _kind == ObsActionKind.media ||
                needsScene) ...[
              const SizedBox(height: 12),
              _modeMenu(),
            ],
            if (needsScene) ...[
              const SizedBox(height: 12),
              _picker<String>(
                label: tr('Target scene'),
                selection: _scene,
                items: {for (final name in sceneNames) name: name},
                onChange: (value) => setState(() => _scene = value),
              ),
            ],
            if (needsTarget) ...[
              const SizedBox(height: 12),
              _picker<_Target>(
                label: switch (_kind.targetType) {
                  ObsTarget.items => tr('Scene and source'),
                  ObsTarget.filters => tr('Source and filter'),
                  ObsTarget.transitions ||
                  ObsTarget.sceneTransition => tr('Transition'),
                  _ => tr('Target'),
                },
                selection: _target,
                items: {
                  for (final target in choices) target: _targetLabel(target),
                },
                onChange: (value) => setState(() => _target = value),
              ),
              if (connected && !_loading && choices.isEmpty)
                Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(tr('No targets available in OBS.')),
                ),
            ],
            if (_kind == ObsActionKind.chapter)
              TextField(
                controller: _chapter,
                maxLength: 128,
                decoration: InputDecoration(
                  labelText: tr('Chapter name (optional)'),
                ),
              ),
            if ((_kind == ObsActionKind.transition || needsScene) &&
                _mode != 'clear')
              TextField(
                controller: _time,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: tr('Transition duration (ms, optional)'),
                ),
              ),
            if (_kind.supportsHold)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _hold,
                title: Text(tr('Hold for 5 seconds to run')),
                onChanged: (value) => setState(() => _hold = value),
              ),
            if (_error case final error?)
              Text(error, style: TextStyle(color: colors.error)),
          ],
        ),
      ),
      actions: [
        IconButton(
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
          tooltip: tr('Refresh OBS list'),
        ),
        if (widget.current != null)
          TextButton(
            onPressed: () =>
                Navigator.pop<ObsActionSelection>(context, (action: null)),
            child: Text(tr('Clear action')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: canSubmit ? _submit : null,
          child: Text(tr('Apply')),
        ),
      ],
    );
  }

  Widget _picker<T>({
    required String label,
    required T? selection,
    required Map<T, String> items,
    required ValueChanged<T?> onChange,
  }) {
    final entries = {
      ...items,
      if (selection != null && !items.containsKey(selection))
        selection: switch (selection) {
          final String name => name,
          final _Target target => _targetLabel(target),
          _ => label,
        },
    };
    return DropdownMenu<T>(
      key: ValueKey((_kind, label, entries.length)),
      expandedInsets: EdgeInsets.zero,
      enableFilter: true,
      requestFocusOnTap: true,
      initialSelection: selection,
      label: Text(label),
      onSelected: onChange,
      dropdownMenuEntries: [
        for (final entry in entries.entries)
          DropdownMenuEntry(value: entry.key, label: entry.value),
      ],
    );
  }

  Widget _modeMenu() {
    final (label, items) = switch (_kind) {
      ObsActionKind.scene => (
        tr('Scene destination'),
        {'program': tr('Program'), 'preview': tr('Preview')},
      ),
      ObsActionKind.media => (
        tr('When pressed during playback'),
        {
          'pause': tr('Pause'),
          'stop': tr('Stop'),
          'restart': tr('Play from start'),
        },
      ),
      _ => (
        tr('Scene transitions'),
        {'set': tr('Choose transition'), 'clear': tr('Use default transition')},
      ),
    };
    return DropdownMenu<String>(
      key: ValueKey(_kind),
      expandedInsets: EdgeInsets.zero,
      label: Text(label),
      initialSelection: _mode ?? items.keys.first,
      onSelected: (value) => setState(() => _mode = value),
      dropdownMenuEntries: [
        for (final item in items.entries)
          DropdownMenuEntry(value: item.key, label: item.value),
      ],
    );
  }

  List<_Target> _choices(ObsTarget targetType) {
    switch (targetType) {
      case ObsTarget.none:
        return const [];
      case ObsTarget.audio:
      case ObsTarget.media:
      case ObsTarget.items:
      case ObsTarget.filters:
        return [
          for (final entry in obsEntries(_data[targetType.name]))
            if (obsString(entry['name'] ?? entry['target']) case final name?)
              (
                name: name,
                owner: obsString(entry['scene']),
                id: entry['itemId'] is int ? entry['itemId'] as int : null,
                group: entry['group'] is bool ? entry['group'] as bool : null,
              ),
        ];
      case ObsTarget.profiles:
      case ObsTarget.scenes:
      case ObsTarget.collections:
      case ObsTarget.transitions:
      case ObsTarget.sceneTransition:
        return [
          for (final name in obsStrings(
            _data[targetType == ObsTarget.sceneTransition
                ? 'transitions'
                : targetType.name],
          ))
            (name: name, owner: null, id: null, group: null),
        ];
    }
  }

  String _targetLabel(_Target target) => [
    if (target.owner != null) target.owner,
    target.name,
    if (target.id != null) '#${target.id}',
  ].join(' · ');
}
