import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'archive_action_review.dart';
import 'editor_macro.dart';
import 'editor_macro_step.dart';
import 'editor_rpc.dart';

class ActionSettings extends StatefulWidget {
  const ActionSettings({
    super.key,
    required this.rpc,
    required this.buttonId,
    this.panels = const [],
  });

  final EditorRpc rpc;
  final String buttonId;
  final List<Panel> panels;

  @override
  State<ActionSettings> createState() => _ActionSettingsState();
}

class _ActionSettingsState extends State<ActionSettings> {
  final _steps = <({int key, JsonObject data})>[];
  int _nextKey = 0;
  bool _busy = true;
  bool _loadFailed = false;
  JsonObject? _pendingApproval;
  bool _edited = false;
  String? _error;

  late final _targets = () {
    final all = <String, MacroTarget>{};
    final seen = <String>{};
    final duplicate = <String>{};
    for (final panel in widget.panels) {
      for (final (index, item) in panel.widgets.indexed) {
        if (!seen.add(item.id)) duplicate.add(item.id);
        if (!validMacroTargetId(item.id) ||
            (item.type != 'webView' && item.type != 'image')) {
          continue;
        }
        final name = item.displayStyle['alt'];
        final url = item.style['webViewUrl'];
        final title = item.type == 'image' ? tr('Image') : tr('Web view');
        final description = name is String && name.isNotEmpty
            ? name
            : url is String
            ? Uri.tryParse(url)?.host
            : null;
        all[item.id] = (
          type: item.type,
          label: [
            panel.displayTitle,
            '$title ${panel.widgets.length - index}',
            if (description?.isNotEmpty == true) description,
          ].join(' · '),
        );
      }
    }
    all.removeWhere((id, _) => duplicate.contains(id));
    return all;
  }();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final reply = await widget.rpc.request('editor.action.get', {
        'buttonId': widget.buttonId,
      });
      if (!mounted) return;
      if (reply['ok'] != true) throw const FormatException();
      if (reply['action'] case final JsonObject action) {
        if (!validButtonAction(action)) throw const FormatException();
        if (reply['approvalRequired'] == true) _pendingApproval = action;
        for (final step in macroSteps(action)) {
          _steps.add((key: _nextKey++, data: step));
        }
      }
    } on Exception {
      if (mounted) {
        _loadFailed = true;
        _error = tr('Could not read the saved actions.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([int? index]) async {
    final step = await showDialog<JsonObject>(
      context: context,
      builder: (_) => MacroStepDialog(
        targets: _targets,
        rpc: widget.rpc,
        initial: index == null ? null : _steps[index].data,
      ),
    );
    if (!mounted || step == null) return;
    setState(() {
      _error = null;
      _edited = true;
      if (index == null) {
        _steps.add((key: _nextKey++, data: step));
      } else {
        _steps[index] = (key: _steps[index].key, data: step);
      }
    });
  }

  Future<void> _approve() async {
    final action = _pendingApproval;
    if (action == null || _edited) return;
    final approved = await reviewArchiveActions(context, [
      (label: tr('Button macro'), action: action),
    ], approving: true);
    if (!mounted || approved != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reply = await widget.rpc.request('editor.action.approve', {
        'buttonId': widget.buttonId,
        'action': action,
      });
      if (!mounted) return;
      if (reply['ok'] == true) {
        Navigator.of(context).pop(true);
        return;
      }
    } on Exception {
      if (!mounted) return;
    }
    setState(() {
      _busy = false;
      _error = tr(
        'Could not approve the actions. Reopen settings and check the current actions.',
      );
    });
  }

  Future<void> _save() async {
    final steps = _steps.map((entry) => entry.data).toList();
    if (macroWaitMilliseconds(steps) > 60000) {
      setState(
        () => _error = tr('Reduce the total delay to 60 seconds or less.'),
      );
      return;
    }
    final action = switch (steps) {
      [] => null,
      [{'type': 'windows', 'action': final JsonObject original}] => original,
      _ => {'type': 'macro', 'steps': steps},
    };
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reply = await widget.rpc.request('editor.action.save', {
        'buttonId': widget.buttonId,
        'action': action,
      });
      if (!mounted) return;
      if (reply['ok'] == true) {
        Navigator.of(context).pop(true);
        return;
      }
    } on Exception {
      if (!mounted) return;
    }
    setState(() {
      _busy = false;
      _error = tr('Could not save the actions.');
    });
  }

  String? _description(JsonObject step) {
    if (hasWidgetTarget(macroStepKind(step))) {
      final target = _targets[step['widgetId']];
      return target?.label ?? tr('Reconnect the target widget.');
    }
    return switch (step) {
      {'type': 'wait', 'milliseconds': final int ms} => tr('{p0} s', [
        ms / 1000,
      ]),
      {
        'type': 'obsScene',
        'scene': final String scene,
        'collection': final String collection,
      } =>
        '$collection · $scene',
      {'action': {'path': final String path}} => path,
      {'action': {'target': final String target}} => target,
      {'action': {'keys': final List keys}} => keys.join(' + '),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Button macro')),
    scrollable: true,
    content: SizedBox(
      width: 540,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.touch_app_outlined),
            title: Text(tr('When the button is pressed')),
            subtitle: Text(tr('Trigger')),
          ),
          const Divider(),
          if (_pendingApproval != null) ...[
            Text(
              _edited
                  ? tr(
                      'Save your changes and reopen this window to approve them.',
                    )
                  : tr(
                      'Imported actions require approval before they can run.',
                    ),
            ),
            OutlinedButton.icon(
              onPressed: _busy || _edited ? null : _approve,
              icon: const Icon(Icons.verified_user_outlined),
              label: Text(tr('Review and approve actions')),
            ),
            const SizedBox(height: 12),
          ],
          if (_busy && _steps.isEmpty)
            const LinearProgressIndicator()
          else if (_steps.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(tr('Add an action to this button.')),
            )
          else
            SizedBox(
              height: (_steps.length * 74).clamp(74, 360).toDouble(),
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: _steps.length,
                onReorder: (from, to) {
                  if (_busy) return;
                  final destination = to > from ? to - 1 : to;
                  setState(() {
                    _edited = true;
                    _steps.insert(destination, _steps.removeAt(from));
                  });
                },
                itemBuilder: (context, index) {
                  final row = _steps[index];
                  final description = _description(row.data);
                  return ListTile(
                    key: ValueKey(row.key),
                    contentPadding: EdgeInsets.zero,
                    leading: ReorderableDragStartListener(
                      index: index,
                      enabled: !_busy,
                      child: const Padding(
                        padding: EdgeInsets.all(8),
                        child: Icon(Icons.drag_indicator),
                      ),
                    ),
                    title: Text(
                      '${index + 1}. ${macroStepLabels[macroStepKind(row.data)] ?? tr('Action')}',
                    ),
                    subtitle: description == null
                        ? null
                        : Text(
                            description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    onTap: _busy ? null : () => _edit(index),
                    trailing: IconButton(
                      tooltip: tr('Remove action'),
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _edited = true;
                              _steps.removeAt(index);
                            }),
                      icon: const Icon(Icons.close),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy || _loadFailed || _steps.length >= macroMaxSteps
                ? null
                : _edit,
            icon: const Icon(Icons.add),
            label: Text(tr('Add action')),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: Text(tr('Cancel')),
      ),
      FilledButton(
        onPressed: _busy || _loadFailed ? null : _save,
        child: Text(tr('Save actions')),
      ),
    ],
  );
}
