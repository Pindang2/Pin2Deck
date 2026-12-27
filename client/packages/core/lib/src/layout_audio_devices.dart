part of 'layout.dart';

enum AudioDeviceKind { output, input }

final class AudioDevicePreference {
  const AudioDevicePreference({
    required this.id,
    required this.systemName,
    this.label,
  });

  final String id;
  final String systemName;
  final String? label;

  String get displayName => switch (label?.trim()) {
    final String value when value.isNotEmpty => value,
    _ => systemName,
  };

  JsonObject toJson() => {
    'id': id,
    'systemName': systemName,
    if (displayName != systemName) 'label': displayName,
  };
}

final class AudioDeviceLayout {
  const AudioDeviceLayout({this.outputs = const [], this.inputs = const []});

  factory AudioDeviceLayout.fromJson(Object? json) => json is JsonObject
      ? AudioDeviceLayout(
          outputs: _parse(json['outputs']),
          inputs: _parse(json['inputs']),
        )
      : const AudioDeviceLayout();

  final List<AudioDevicePreference> outputs;
  final List<AudioDevicePreference> inputs;

  bool get isEmpty => outputs.isEmpty && inputs.isEmpty;

  List<AudioDevicePreference> preferences(AudioDeviceKind kind) =>
      kind == AudioDeviceKind.output ? outputs : inputs;

  AudioDeviceLayout withPreferences(
    AudioDeviceKind kind,
    List<AudioDevicePreference> devices,
  ) => AudioDeviceLayout(
    outputs: kind == AudioDeviceKind.output
        ? List.unmodifiable(devices)
        : outputs,
    inputs: kind == AudioDeviceKind.input ? List.unmodifiable(devices) : inputs,
  );

  List<AudioDevicePreference> devices(
    AudioDeviceKind kind,
    Map<String, String> connected,
  ) {
    final recorded = preferences(kind);
    final ids = {for (final device in recorded) device.id};
    return [
      for (final device in recorded)
        AudioDevicePreference(
          id: device.id,
          systemName: connected[device.id] ?? device.systemName,
          label: device.label,
        ),
      for (final device in connected.entries)
        if (!ids.contains(device.key))
          AudioDevicePreference(id: device.key, systemName: device.value),
    ];
  }

  Map<String, String> displayNames(
    AudioDeviceKind kind,
    Map<String, String> connected,
  ) => {
    for (final device in devices(kind, connected))
      if (connected.containsKey(device.id)) device.id: device.displayName,
  };

  JsonObject toJson() => {
    if (outputs.isNotEmpty)
      'outputs': [for (final device in outputs) device.toJson()],
    if (inputs.isNotEmpty)
      'inputs': [for (final device in inputs) device.toJson()],
  };

  static List<AudioDevicePreference> _parse(Object? data) {
    if (data is! List) return const [];
    final devices = <String, AudioDevicePreference>{};
    for (final value in data) {
      if (value is! JsonObject) continue;
      if (value case {
        'id': final String id,
        'systemName': final String systemName,
      } when id.isNotEmpty && systemName.isNotEmpty) {
        final label = value['label'];
        devices.putIfAbsent(
          id,
          () => AudioDevicePreference(
            id: id,
            systemName: systemName,
            label: label is String ? label : null,
          ),
        );
      }
    }
    return List.unmodifiable(devices.values);
  }
}
