import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'editor_image_source.dart';
import 'editor_macro.dart';
import 'editor_rpc.dart';

typedef MacroTarget = ({String type, String label});

class MacroStepDialog extends StatefulWidget {
  const MacroStepDialog({
    super.key,
    required this.rpc,
    required this.targets,
    this.initial,
  });

  final EditorRpc rpc;
  final Map<String, MacroTarget> targets;
  final JsonObject? initial;

  @override
  State<MacroStepDialog> createState() => _MacroStepDialogState();
}

class _MacroStepDialogState extends State<MacroStepDialog> {
  final _value = TextEditingController();
  final _args = TextEditingController();
  String _kind = 'launch';
  String? _widgetId;
  String? _imageHash;
  String? _fileName;
  String? _scene;
  String? _collection;
  bool _preview = false;
  bool _picking = false;
  bool _loadingObs = false;
  JsonObject _obs = const {};
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initial case final step?) {
      _kind = macroStepKind(step) ?? 'launch';
      _widgetId = step['widgetId'] as String?;
      _imageHash = step['hash'] as String?;
      _scene = step['scene'] as String?;
      _collection = step['collection'] as String?;
      _preview = step['preview'] == true;
      _value.text = switch (step) {
        {'type': 'wait', 'milliseconds': final int ms} =>
          (ms / 1000).toString(),
        {'url': final String url} => url,
        {'action': {'path': final String path}} => path,
        {'action': {'target': final String target}} => target,
        {'action': {'keys': final List keys}} => keys.join(' + '),
        _ => '',
      };
      if (step case {'action': {'args': final List args}}) {
        _args.text = args.join('\n');
      }
    }
    if (_kind == 'obsScene') unawaited(_loadObs());
  }

  Future<void> _loadObs() async {
    if (_loadingObs) return;
    setState(() => _loadingObs = true);
    try {
      final reply = await widget.rpc.request('editor.obs.catalog');
      if (mounted && _kind == 'obsScene') setState(() => _obs = reply);
    } on Exception {
      if (mounted && _kind == 'obsScene') {
        setState(() => _error = tr('Could not load OBS scenes.'));
      }
    } finally {
      if (mounted) setState(() => _loadingObs = false);
    }
  }

  void _selectKind(String? kind) {
    if (kind == null || kind == _kind) return;
    setState(() {
      _kind = kind;
      _value.clear();
      _args.clear();
      _widgetId = null;
      _imageHash = null;
      _fileName = null;
      _scene = null;
      _collection = null;
      _preview = false;
      _error = null;
    });
    if (kind == 'obsScene') unawaited(_loadObs());
  }

  Future<void> _pickImage() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await pickEditorImageFile();
      if (file == null || !mounted) return;
      final hash = await uploadEditorImage(widget.rpc, file.path);
      if (mounted) {
        setState(() {
          _imageHash = hash;
          _fileName = file.name;
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(() => _error = tr('Could not import the image file.'));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _apply() {
    final value = _value.text.trim();
    final target = widget.targets[_widgetId];
    if (hasWidgetTarget(_kind) &&
        (target == null || !supportsMacroTarget(_kind, target.type))) {
      setState(() => _error = tr('Select a target widget.'));
      return;
    }
    JsonObject? step;
    switch (_kind) {
      case 'launch' || 'shortcut' || 'open':
        if (value.isEmpty) {
          setState(() => _error = tr('Enter a path or keyboard shortcut.'));
          return;
        }
        final action = switch (_kind) {
          'launch' => {
            'type': _kind,
            'path': value,
            'args': _args.text.isEmpty ? <String>[] : _args.text.split('\n'),
          },
          'shortcut' => {
            'type': _kind,
            'keys': value
                .split('+')
                .map((key) => key.trim().toUpperCase())
                .toList(),
          },
          _ => {'type': _kind, 'target': value},
        };
        step = {'type': 'windows', 'action': action};
      case 'webUrl' || 'imageUrl':
        final url = _kind == 'webUrl'
            ? WebViewSource.parseUrl(value)
            : ImageUrlSource.parseUrl(value);
        if (url == null || url.toString().length > 2048) {
          setState(() => _error = tr('Enter a valid HTTP or HTTPS URL.'));
          return;
        }
        step = {'type': _kind, 'widgetId': _widgetId, 'url': url.toString()};
      case 'imageAsset':
        if (_imageHash == null) {
          setState(() => _error = tr('Select an image file.'));
          return;
        }
        step = {'type': _kind, 'widgetId': _widgetId, 'hash': _imageHash};
      case 'resetWidget':
        step = {'type': _kind, 'widgetId': _widgetId};
      case 'obsScene':
        if (_scene == null || _collection == null) {
          setState(
            () =>
                _error = tr('Select a scene from the connected OBS instance.'),
          );
          return;
        }
        step = {
          'type': _kind,
          'scene': _scene,
          'collection': _collection,
          'preview': _preview,
        };
      case 'wait':
        final seconds = double.tryParse(value);
        if (seconds == null ||
            !seconds.isFinite ||
            seconds < .001 ||
            seconds > 30) {
          setState(
            () => _error = tr('Enter a delay between 0.001 and 30 seconds.'),
          );
          return;
        }
        step = {'type': _kind, 'milliseconds': (seconds * 1000).round()};
    }
    if (step != null) Navigator.pop<JsonObject>(context, step);
  }

  @override
  void dispose() {
    _value.dispose();
    _args.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final targets = widget.targets.entries
        .where((entry) => supportsMacroTarget(_kind, entry.value.type))
        .toList();
    final needsValue =
        _kind != 'resetWidget' && _kind != 'imageAsset' && _kind != 'obsScene';
    return AlertDialog(
      title: Text(
        widget.initial == null ? tr('Add action') : tr('Edit action'),
      ),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _kind,
              decoration: InputDecoration(labelText: tr('Action type')),
              items: [
                for (final entry in macroStepLabels.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: _picking ? null : _selectKind,
            ),
            if (hasWidgetTarget(_kind))
              DropdownMenu<String>(
                key: ValueKey(_kind),
                expandedInsets: EdgeInsets.zero,
                enableFilter: true,
                requestFocusOnTap: true,
                initialSelection: targets.any((entry) => entry.key == _widgetId)
                    ? _widgetId
                    : null,
                label: Text(tr('Target widget')),
                dropdownMenuEntries: [
                  for (final entry in targets)
                    DropdownMenuEntry(
                      value: entry.key,
                      label: entry.value.label,
                    ),
                ],
                onSelected: (value) => setState(() => _widgetId = value),
              ),
            if (hasWidgetTarget(_kind) && targets.isEmpty)
              Text(tr('No widgets available. Add a widget to a panel first.')),
            if (needsValue)
              TextField(
                controller: _value,
                keyboardType: _kind == 'wait'
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : TextInputType.text,
                decoration: InputDecoration(
                  labelText: switch (_kind) {
                    'launch' => tr('Absolute program path'),
                    'shortcut' => tr('Shortcuts'),
                    'open' => tr('Absolute file path or URL'),
                    'webUrl' => tr('Page URL'),
                    'imageUrl' => tr('Image URL'),
                    _ => tr('Delay (seconds)'),
                  },
                  hintText: _kind == 'shortcut' ? 'Ctrl + Shift + F2' : null,
                  helperText: _kind == 'open'
                      ? tr(
                          'Local files and HTTP(S) URLs are allowed. Executables, scripts, shortcuts and network paths are blocked.',
                        )
                      : null,
                  helperMaxLines: 3,
                ),
              ),
            if (_kind == 'launch')
              TextField(
                controller: _args,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: tr('Program arguments'),
                  helperText: tr('Enter one argument per line.'),
                ),
              ),
            if (_kind == 'imageAsset') ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _picking ? null : _pickImage,
                icon: const Icon(Icons.folder_open_outlined),
                label: Text(
                  _fileName ??
                      (_imageHash == null
                          ? tr('Choose file')
                          : tr('Replace saved file')),
                ),
              ),
            ],
            if (_kind == 'obsScene') ..._obsOptions(),
            if (_picking || (_kind == 'obsScene' && _loadingObs))
              const LinearProgressIndicator(),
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
          onPressed: _picking ? null : () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _picking ? null : _apply,
          child: Text(tr('Apply')),
        ),
      ],
    );
  }

  List<Widget> _obsOptions() {
    final catalog = obsStrings(_obs['scenes']);
    final scenes = {...catalog, ?_scene};
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              obsString(_obs['collection']) ??
                  obsConnectionLabel(_obs['status']),
            ),
          ),
          IconButton(
            tooltip: tr('Refresh OBS list'),
            onPressed: _loadingObs ? null : _loadObs,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      DropdownMenu<String>(
        key: ValueKey((scenes.length, _obs['collection'])),
        expandedInsets: EdgeInsets.zero,
        enableFilter: true,
        requestFocusOnTap: true,
        label: Text(tr('Scene')),
        initialSelection: _scene,
        dropdownMenuEntries: [
          for (final scene in scenes)
            DropdownMenuEntry(value: scene, label: scene),
        ],
        onSelected: (scene) => setState(() {
          _scene = scene;
          if (catalog.contains(scene)) {
            _collection = obsString(_obs['collection']);
          }
        }),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _preview,
        title: Text(tr('Set as preview')),
        subtitle: Text(tr('Available in OBS Studio Mode.')),
        onChanged: (value) => setState(() => _preview = value),
      ),
    ];
  }
}
