import 'localization.dart';
part 'layout_audio_devices.dart';

typedef JsonObject = Map<String, Object?>;

const numericTextFormats = {'number', 'percent', 'ghz', 'gib', 'network'};

String? defaultTextFormat(String? feature, String? field) =>
    switch ((feature, field)) {
      ('sysinfo', 'cpuPercent' || 'memoryPercent' || 'gpuPercent') ||
      ('discord', 'inputVolume' || 'outputVolume') ||
      ('obs', 'cpu') => 'percent',
      ('obs', 'fps' || 'droppedFrames') => 'number',
      ('obs', 'status') => 'obsStatus',
      (
        'obs',
        'recording' ||
            'recordPaused' ||
            'streaming' ||
            'studio' ||
            'virtualCamera' ||
            'replayBuffer',
      ) =>
        'obsToggle',
      ('obs', 'recordTime' || 'streamTime') => 'obsTime',
      ('sysinfo', 'cpuClockMhz') => 'ghz',
      ('sysinfo', 'memoryUsedBytes' || 'memoryTotalBytes') => 'gib',
      ('sysinfo', 'networkRxBytesPerSecond' || 'networkTxBytesPerSecond') =>
        'network',
      ('media', 'timeline') => 'mediaStatus',
      ('discord', 'status') => 'discordStatus',
      ('discord', 'channel') => 'discordChannel',
      ('discord', 'ping') => 'milliseconds',
      ('discord', 'hostname') => 'discordVoiceServer',
      _ => null,
    };

final class Layout {
  const Layout({
    required this.canvas,
    required this.panels,
    this.theme,
    this.audioDevices = const AudioDeviceLayout(),
  });

  factory Layout.fromJson(JsonObject json) => Layout(
    canvas: CanvasSize.fromJson(json['canvas'] as JsonObject),
    panels: (json['panels'] as List<Object?>)
        .map((panel) => Panel.fromJson(panel as JsonObject))
        .toList(),
    theme: switch (json['theme']) {
      final JsonObject theme => LayoutTheme.fromJson(theme),
      _ => null,
    },
    audioDevices: AudioDeviceLayout.fromJson(json['audioDevices']),
  );

  final CanvasSize canvas;
  final List<Panel> panels;
  final LayoutTheme? theme;
  final AudioDeviceLayout audioDevices;

  Layout resizeCanvas(CanvasSize size) {
    if (canvas.width == size.width && canvas.height == size.height) return this;
    final horizontal = canvas.width > 0 ? size.width / canvas.width : 1;
    final vertical = canvas.height > 0 ? size.height / canvas.height : 1;
    return Layout(
      canvas: size,
      theme: theme,
      audioDevices: audioDevices,
      panels: [
        for (final panel in panels)
          Panel(
            id: panel.id,
            title: panel.title,
            customTitle: panel.customTitle,
            widgets: [
              for (final item in panel.widgets)
                item.copyWith(
                  bounds: Bounds(
                    x: item.bounds.x * horizontal,
                    y: item.bounds.y * vertical,
                    width: item.bounds.width * horizontal,
                    height: item.bounds.height * vertical,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  JsonObject toJson() => {
    'canvas': canvas.toJson(),
    'panels': panels.map((panel) => panel.toJson()).toList(),
    'theme': ?theme?.toJson(),
    if (!audioDevices.isEmpty) 'audioDevices': audioDevices.toJson(),
  };
}

final class LayoutTheme {
  const LayoutTheme({required this.seedColor, this.dark = true});

  factory LayoutTheme.fromJson(JsonObject json) {
    final seed = json['seedColor'];
    if (seed is! String || !_hexSeed.hasMatch(seed)) {
      throw FormatException(tr('Invalid primary theme color.'));
    }
    return LayoutTheme(seedColor: seed, dark: json['dark'] as bool? ?? true);
  }

  static final _hexSeed = RegExp(r'^#[A-Fa-f0-9]{6}$');

  final String seedColor;
  final bool dark;

  JsonObject toJson() => {'seedColor': seedColor, 'dark': dark};

  @override
  bool operator ==(Object other) =>
      other is LayoutTheme &&
      seedColor == other.seedColor &&
      dark == other.dark;

  @override
  int get hashCode => Object.hash(seedColor, dark);
}

final class CanvasSize {
  const CanvasSize({required this.width, required this.height});

  factory CanvasSize.fromJson(JsonObject json) =>
      CanvasSize(width: json['width'] as num, height: json['height'] as num);

  final num width;
  final num height;

  JsonObject toJson() => {'width': width, 'height': height};
}

final class Panel {
  const Panel({
    required this.id,
    required this.title,
    this.customTitle = false,
    required this.widgets,
  });

  factory Panel.fromJson(JsonObject json) => Panel(
    id: json['id'] as String,
    title: json['title'] as String,
    customTitle: json['customTitle'] == true,
    widgets: (json['widgets'] as List<Object?>)
        .map((widget) => WidgetLayout.fromJson(widget as JsonObject))
        .toList(),
  );

  final String id;
  final String title;
  final bool customTitle;
  final List<WidgetLayout> widgets;

  JsonObject toJson() => {
    'id': id,
    'title': title,
    if (customTitle) 'customTitle': true,
    'widgets': widgets.map((widget) => widget.toJson()).toList(),
  };
}

final class WidgetLayout {
  const WidgetLayout({
    required this.id,
    required this.type,
    required this.bounds,
    required this.style,
    this.binding,
    this.layer = const WidgetLayer(),
  });

  factory WidgetLayout.fromJson(JsonObject json) {
    var type = json['type'] as String;
    var style = json['style'] as JsonObject;
    var binding = json['binding'] as JsonObject?;
    final legacySliderField = switch (type) {
      'discordInputVolume' => 'inputVolume',
      'discordOutputVolume' => 'outputVolume',
      _ => null,
    };
    if (type == 'value') {
      type = 'text';
      if (!numericTextFormats.contains(style['format'])) {
        style = {...style, 'format': 'number'};
      }
    } else if (legacySliderField != null && binding?['feature'] == 'discord') {
      type = 'slider';
      binding = {...binding!, 'field': legacySliderField};
    }
    return WidgetLayout(
      id: json['id'] as String,
      type: type,
      bounds: Bounds.fromJson(json['bounds'] as JsonObject),
      style: style,
      binding: binding,
      layer: switch (json['layer']) {
        final JsonObject layer => WidgetLayer.fromJson(layer),
        _ => const WidgetLayer(),
      },
    );
  }

  final String id;
  final String type;
  final Bounds bounds;
  final JsonObject style;
  final JsonObject? binding;
  final WidgetLayer layer;

  WidgetLayout copyWith({
    String? id,
    Bounds? bounds,
    JsonObject? style,
    WidgetLayer? layer,
  }) => WidgetLayout(
    id: id ?? this.id,
    type: type,
    bounds: bounds ?? this.bounds,
    style:
        style ??
        (id != null && id != this.id && stockText != null
            ? {
                ...this.style,
                'stockTextId': this.style['stockTextId'] ?? this.id,
              }
            : this.style),
    binding: binding,
    layer: layer ?? this.layer,
  );

  JsonObject toJson() => {
    'id': id,
    'type': type,
    'bounds': bounds.toJson(),
    'style': style,
    'binding': ?binding,
    if (!layer.isDefault) 'layer': layer.toJson(),
  };
}

final class WidgetLayer {
  const WidgetLayer({this.groupId, this.hidden = false, this.locked = false});

  factory WidgetLayer.fromJson(JsonObject json) => WidgetLayer(
    groupId: json['groupId'] as String?,
    hidden: json['hidden'] == true,
    locked: json['locked'] == true,
  );

  final String? groupId;
  final bool hidden;
  final bool locked;

  bool get isDefault => groupId == null && !hidden && !locked;

  JsonObject toJson() => {
    'groupId': ?groupId,
    if (hidden) 'hidden': true,
    if (locked) 'locked': true,
  };
}

final class Bounds {
  const Bounds({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  factory Bounds.fromJson(JsonObject json) => Bounds(
    x: json['x'] as num,
    y: json['y'] as num,
    width: json['width'] as num,
    height: json['height'] as num,
  );

  final num x;
  final num y;
  final num width;
  final num height;

  JsonObject toJson() => {'x': x, 'y': y, 'width': width, 'height': height};
}

/// Stock names are stored in the original language. Only an exact match on
/// both the built-in ID and the original field qualifies. Never write a
/// translated value back to a profile when rendering or saving other edits.
extension PanelDisplayName on Panel {
  String get displayTitle => titleFor(tr);

  String titleFor(String Function(String) translate) => customTitle
      ? title
      : switch ((id, title)) {
          ('overview', 'PC 정보') => translate('PC info'),
          ('media', '미디어') => translate('Media'),
          ('audio', '음량') => translate('Volume'),
          ('buttons', '버튼') => translate('Buttons'),
          _ => title,
        };
}

extension WidgetDisplayText on WidgetLayout {
  JsonObject get displayStyle => styleFor(tr);

  JsonObject styleFor(String Function(String) translate) {
    final replacement = stockText;
    if (replacement == null) return style;
    return {...style, replacement.$1: translate(replacement.$2)};
  }

  (String, String)? get stockText {
    final field = style.containsKey('text')
        ? 'text'
        : style.containsKey('label')
        ? 'label'
        : 'alt';
    if (style['customText'] == true) return null;
    return switch ((style['stockTextId'] ?? id, field, style[field])) {
      ('heading', 'text', '시스템 성능') => ('text', 'System performance'),
      ('cpu-clock', 'label', '클럭') => ('label', 'Clock'),
      ('memory-gauge', 'label', 'RAM 사용률') => ('label', 'RAM usage'),
      ('gpu-gauge', 'label', 'GPU 사용률') => ('label', 'GPU usage'),
      ('disk-heading', 'text', '디스크') => ('text', 'Disks'),
      ('network-heading', 'text', '유선·무선 네트워크') => ('text', 'Network'),
      ('network-receive', 'label', '수신') => ('label', 'Receive'),
      ('network-send', 'label', '송신') => ('label', 'Send'),
      ('album-art', 'alt', '앨범 아트') => ('alt', 'Album art'),
      ('media-title', 'text', '재생 중인 미디어가 없습니다') => (
        'text',
        'No media playing',
      ),
      ('audio-output-label', 'text', '출력 기기') => ('text', 'Output device'),
      ('audio-mixer-label', 'text', '앱별 음량') => ('text', 'App volume'),
      ('text-1795928567281748-0', 'text', '입력 기기') => ('text', 'Input device'),
      ('startup-calc', 'text', '계산기') => ('text', 'Calculator'),
      ('startup-explorer', 'text', '파일 탐색기') => ('text', 'File Explorer'),
      _ => null,
    };
  }
}
