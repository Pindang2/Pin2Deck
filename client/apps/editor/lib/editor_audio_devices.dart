import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

typedef AudioMixerId = ({String panelId, String widgetId});
typedef AudioMixerVisibility = ({
  AudioMixerId id,
  String title,
  Map<String, String> hidden,
});
typedef AudioDeviceEdits = ({
  AudioDeviceLayout devices,
  Map<AudioMixerId, Map<String, String>> hidden,
});

List<AudioMixerVisibility> audioMixers(Layout layout) {
  final targets = <AudioMixerVisibility>[];
  for (final panel in layout.panels) {
    final mixers = panel.widgets
        .where((item) => item.type == 'audioMixer')
        .toList();
    for (final (index, item) in mixers.indexed) {
      targets.add((
        id: (panelId: panel.id, widgetId: item.id),
        title: tr('{p0} · App volume{p1}', [
          panel.displayTitle,
          mixers.length > 1 ? ' ${index + 1}' : '',
        ]),
        hidden: AudioMixerLayout.hiddenOutputs(item.style),
      ));
    }
  }
  return targets;
}

Layout applyAudioDeviceEdits(Layout layout, AudioDeviceEdits edits) {
  WidgetLayout edit(String panelId, WidgetLayout item) {
    final hidden = edits.hidden[(panelId: panelId, widgetId: item.id)];
    if (item.type != 'audioMixer' || hidden == null) return item;
    final style = {...item.style}..remove(AudioMixerLayout.hiddenOutputsKey);
    if (hidden.isNotEmpty) style[AudioMixerLayout.hiddenOutputsKey] = hidden;
    return item.copyWith(style: style);
  }

  final panelIds = {for (final id in edits.hidden.keys) id.panelId};
  return Layout(
    canvas: layout.canvas,
    panels: [
      for (final panel in layout.panels)
        if (panelIds.contains(panel.id))
          Panel(
            id: panel.id,
            title: panel.title,
            customTitle: panel.customTitle,
            widgets: [for (final item in panel.widgets) edit(panel.id, item)],
          )
        else
          panel,
    ],
    theme: layout.theme,
    audioDevices: edits.devices,
  );
}

class EditorAudioDevicesDialog extends StatefulWidget {
  const EditorAudioDevicesDialog({
    super.key,
    required this.initial,
    required this.catalog,
    this.initialKind = AudioDeviceKind.output,
    this.mixers = const [],
    this.initialMixer,
  });

  final AudioDeviceLayout initial;
  final ValueListenable<JsonObject?> catalog;
  final AudioDeviceKind initialKind;
  final List<AudioMixerVisibility> mixers;
  final AudioMixerId? initialMixer;

  @override
  State<EditorAudioDevicesDialog> createState() =>
      _EditorAudioDevicesDialogState();
}

class _EditorAudioDevicesDialogState extends State<EditorAudioDevicesDialog> {
  late var _draft = widget.initial;
  late var _mixer =
      widget.mixers
          .where((mixer) => mixer.id == widget.initialMixer)
          .firstOrNull ??
      widget.mixers.firstOrNull;
  final _visibility = <AudioMixerId, Map<String, String>>{};
  int _resetVersion = 0;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Edit audio devices')),
    content: SizedBox(
      width: 600,
      height: 390,
      child: DefaultTabController(
        initialIndex: widget.initialKind.index,
        length: AudioDeviceKind.values.length,
        child: Column(
          children: [
            TabBar(
              tabs: [
                Tab(text: tr('Output device')),
                Tab(text: tr('Input device')),
              ],
            ),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: widget.catalog,
                builder: (context, catalog, _) => TabBarView(
                  children: [
                    for (final kind in AudioDeviceKind.values)
                      _list(
                        kind,
                        audioDeviceNames(
                          catalog?[kind == AudioDeviceKind.output
                              ? 'outputs'
                              : 'inputs'],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop<AudioDeviceEdits>(context, (
          devices: _draft,
          hidden: _visibility,
        )),
        child: Text(tr('Apply')),
      ),
    ],
  );

  void _replace(AudioDeviceKind kind, List<AudioDevicePreference> devices) =>
      setState(() => _draft = _draft.withPreferences(kind, devices));

  Widget _list(AudioDeviceKind kind, Map<String, String> connected) {
    final devices = _draft.devices(kind, connected);
    final mixer = kind == AudioDeviceKind.output ? _mixer : null;
    final hidden = mixer == null
        ? const <String, String>{}
        : _visibility[mixer.id] ?? mixer.hidden;
    final listed = {for (final device in devices) device.id};
    devices.addAll([
      for (final entry in hidden.entries)
        if (!listed.contains(entry.key))
          AudioDevicePreference(id: entry.key, systemName: entry.value),
    ]);

    return Column(
      children: [
        if (mixer != null) ...[
          if (widget.mixers.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DropdownButton<AudioMixerId>(
                isExpanded: true,
                value: mixer.id,
                items: [
                  for (final target in widget.mixers)
                    DropdownMenuItem(
                      value: target.id,
                      child: Text(
                        target.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) {
                  if (id == null) return;
                  setState(
                    () => _mixer = widget.mixers.firstWhere(
                      (target) => target.id == id,
                    ),
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8, right: 6),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SizedBox(
                width: 77,
                child: Text(
                  tr('Hidden from mixer'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ),
          ),
        ],
        Expanded(
          child: devices.isEmpty
              ? Center(child: Text(tr('No devices to display.')))
              : ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  itemCount: devices.length,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  onReorderStart: (_) {
                    FocusManager.instance.primaryFocus?.unfocus();
                    Tooltip.dismissAllToolTips();
                  },
                  onReorder: (oldIndex, index) {
                    if (index > oldIndex) index--;
                    if (index == oldIndex) return;
                    final reordered = [...devices];
                    reordered.insert(index, reordered.removeAt(oldIndex));
                    _replace(kind, reordered);
                  },
                  itemBuilder: (context, index) {
                    final device = devices[index];
                    return Padding(
                      key: ValueKey((kind, device.id, _resetVersion)),
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Tooltip(
                              message: device.systemName,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    device.systemName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (!connected.containsKey(device.id))
                                    Text(
                                      tr('Not connected'),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              key: ValueKey(('audio label', device.id)),
                              initialValue: device.label,
                              maxLength: 48,
                              decoration: InputDecoration(
                                labelText: tr('Display name'),
                                hintText: tr('Use default name'),
                                counterText: '',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (label) => _replace(kind, [
                                for (final row in devices)
                                  if (row.id == device.id)
                                    AudioDevicePreference(
                                      id: row.id,
                                      systemName: row.systemName,
                                      label: label,
                                    )
                                  else
                                    row,
                              ]),
                            ),
                          ),
                          Semantics(
                            label: tr('Drag to reorder'),
                            child: ReorderableDragStartListener(
                              key: ValueKey(('audio reorder', device.id)),
                              index: index,
                              child: const MouseRegion(
                                cursor: SystemMouseCursors.grab,
                                child: SizedBox.square(
                                  dimension: 42,
                                  child: Icon(Icons.drag_handle),
                                ),
                              ),
                            ),
                          ),
                          if (mixer != null)
                            SizedBox(
                              width: 77,
                              child: Tooltip(
                                message: tr('Hide from app volume'),
                                child: Checkbox(
                                  key: ValueKey(('audio hide', device.id)),
                                  semanticLabel: tr('Hide {p0}', [
                                    device.displayName,
                                  ]),
                                  value: hidden.containsKey(device.id),
                                  onChanged: (checked) {
                                    final next = {...hidden};
                                    if (checked == true) {
                                      next[device.id] = device.systemName;
                                    } else {
                                      next.remove(device.id);
                                    }
                                    setState(() {
                                      if (mapEquals(next, mixer.hidden)) {
                                        _visibility.remove(mixer.id);
                                      } else {
                                        _visibility[mixer.id] = next;
                                      }
                                    });
                                  },
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.restart_alt),
            label: Text(tr('Reset names and order')),
            onPressed: _draft.preferences(kind).isEmpty
                ? null
                : () {
                    _resetVersion++;
                    _replace(kind, const []);
                  },
          ),
        ),
      ],
    );
  }
}
