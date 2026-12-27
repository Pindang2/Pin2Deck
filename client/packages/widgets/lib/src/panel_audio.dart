import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'dashboard_palette.dart';
import 'panel_volume_slider.dart';

part 'panel_audio_mixer.dart';

Map<String, String> audioDeviceNames(Object? devices) => {
  if (devices is List)
    for (final entry in devices)
      if (entry case {'id': final String id, 'name': final String name})
        id: name,
};

enum AudioDeviceView {
  dropdown('Dropdown'),
  radio('Radio buttons');

  const AudioDeviceView(this._label);
  final String _label;
  String get label => tr(_label);

  static const styleKey = 'audioDeviceView';
  static AudioDeviceView of(JsonObject style) =>
      style[styleKey] == radio.name ? radio : dropdown;
}

class PanelAudio extends StatelessWidget {
  const PanelAudio({
    super.key,
    required this.type,
    required this.data,
    required this.scale,
    required this.command,
    required this.icon,
    this.style = const {},
    this.audioDevices = const AudioDeviceLayout(),
  });

  final String type;
  final JsonObject data;
  final double scale;
  final bool Function(Command)? command;
  final Widget Function(String hash) icon;
  final JsonObject style;
  final AudioDeviceLayout audioDevices;

  @override
  Widget build(BuildContext context) {
    final colors = PanelControlColors.of(context);
    if (type == 'audioMixer') {
      return _AudioMixer(
        outputs: audioDevices.displayNames(
          AudioDeviceKind.output,
          audioDeviceNames(data['outputs']),
        ),
        sessions: data['sessions'],
        style: style,
        scale: scale,
        colors: colors,
        command: command,
        icon: icon,
      );
    }
    final input = type == 'audioInputs';
    final kind = input ? 'input' : 'output';
    final choices = audioDevices.displayNames(
      input ? AudioDeviceKind.input : AudioDeviceKind.output,
      audioDeviceNames(data['${kind}s']),
    );
    final selected = data['${kind}Id'];
    final error = data['${kind}Error'];
    final text = TextStyle(color: colors.onSurface, fontSize: 23 * scale);
    final hint = Text(
      input
          ? tr('No input devices available')
          : tr('No output devices available'),
      style: text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final enabled = choices.isNotEmpty && command != null;
    final current = choices.containsKey(selected) ? selected as String : null;

    void select(String? id) {
      if (id != null && id != selected) {
        command?.call(Command(name: 'audio.$kind', args: {'id': id}));
      }
    }

    final radio = AudioDeviceView.of(style) == AudioDeviceView.radio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (radio)
          Expanded(
            child: choices.isEmpty
                ? Align(alignment: Alignment.centerLeft, child: hint)
                : RadioGroup<String>(
                    groupValue: current,
                    onChanged: select,
                    child: ListView(
                      padding: EdgeInsets.zero,
                      children: [
                        for (final entry in choices.entries)
                          RadioListTile<String>(
                            value: entry.key,
                            enabled: enabled,
                            activeColor: colors.primary,
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            title: Text(
                              entry.value,
                              style: text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                  ),
          )
        else
          Flexible(
            child: Center(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isDense: true,
                  isExpanded: true,
                  value: current,
                  hint: hint,
                  dropdownColor: colors.surfaceContainerHighest,
                  iconEnabledColor: colors.primary,
                  style: text,
                  items: [
                    for (final entry in choices.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(
                          entry.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: enabled ? select : null,
                ),
              ),
            ),
          ),
        if (error is String)
          Flexible(
            child: Text(
              error,
              style: TextStyle(color: colors.error, fontSize: 19 * scale),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }
}
