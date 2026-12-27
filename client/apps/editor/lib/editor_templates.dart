import 'package:pin2deck_core/pin2deck_core.dart';

Map<String, String> get _discordFieldTitles => {
  'channel': tr('Discord channel name'),
  'guild': tr('Discord server name'),
  'ping': tr('Discord ping'),
  'hostname': tr('Discord voice server address'),
};

Map<String, Map<String, String>> get widgetCategories => {
  tr('Basic'): {
    'text': tr('Text'),
    'shape': tr('Shape'),
    'background': tr('Background'),
    'image': tr('Image'),
    'webView': tr('Web view'),
    'slider': tr('Slider'),
    'button': tr('Custom button'),
  },
  tr('PC info'): {
    'gauge': tr('Gauge'),
    'graph': tr('Graph'),
    'diskList': tr('Disk list'),
  },
  tr('Media'): {
    'mediaSessions': tr('Media sessions'),
    'mediaTransport': tr('Playback controls'),
    'mediaProgress': tr('Media progress bar'),
  },
  tr('Volume'): {
    'audioOutputs': tr('Windows output selector'),
    'audioInputs': tr('Windows input selector'),
    'audioMixer': tr('Windows app volume'),
  },
  'Discord': {
    'discordMicrophone': tr('Discord microphone'),
    'discordHeadphones': tr('Discord headphones'),
    'discordLeaveChannel': tr('Leave Discord channel'),
    'discordPushToTalk': 'Discord PTT',
    'discordSoundboard': tr('Discord soundboard'),
    DiscordTriggerAction.widgetType: DiscordTriggerAction.widgetTitle,
    'discordMembers': tr('Discord participants'),
  },
  'OBS': ObsWidget.titles,
};

Map<String, String> get widgetTitles => Map<String, String>.unmodifiable({
  for (final widgets in widgetCategories.values) ...widgets,
  'discordFavoriteSound': DiscordTriggerAction.widgetTitle,
});

String widgetTypeTitle(WidgetLayout item) => switch (item) {
  WidgetLayout(
    type: 'text' || 'slider',
    binding: {'feature': 'discord', 'field': final String field},
  ) =>
    _discordFieldTitles[field] ??
        bindingLabels['discord']?[field] ??
        widgetTitles[item.type]!,
  WidgetLayout(type: 'value') => tr('Text'),
  WidgetLayout(type: 'discordInputVolume') => tr('Discord input volume'),
  WidgetLayout(type: 'discordOutputVolume') => tr('Discord output volume'),
  WidgetLayout(type: ObsWidget.button, :final style) =>
    obsString(style['text']) ??
        ObsAction.fromJson(style[ObsAction.styleKey])?.kind.label ??
        ObsWidget.titles[ObsWidget.button]!,
  _ => widgetTitles[item.type] ?? item.type,
};

Map<String, Map<String, String>> get bindingLabels => {
  'sysinfo': {
    'cpuPercent': tr('CPU usage'),
    'cpuClockMhz': tr('CPU clock'),
    'memoryUsedBytes': tr('Used memory'),
    'memoryTotalBytes': tr('Total memory'),
    'memoryPercent': tr('Memory usage'),
    'gpuPercent': tr('GPU usage'),
    'disks': tr('Disk list'),
    'networkRxBytesPerSecond': tr('Download speed'),
    'networkTxBytesPerSecond': tr('Upload speed'),
  },
  'media': {
    'title': tr('Media title'),
    'artist': tr('Artist'),
    'artHash': tr('Album art'),
    'timeline': tr('Playback status'),
    'controls': tr('Media controls'),
    'sessions': tr('Media apps'),
  },
  'audio': {
    'outputs': tr('Output endpoint'),
    'inputs': tr('Input endpoint'),
    'sessions': tr('App volume'),
  },
  'discord': {
    'status': tr('Discord connection'),
    'channel': tr('Voice channel'),
    'guild': tr('Server name'),
    'hostname': tr('Voice server address'),
    'ping': tr('Ping'),
    'microphoneMuted': tr('Mute microphone'),
    'headphonesMuted': tr('Deafen headphones'),
    'channelId': tr('Current voice channel'),
    'pushToTalkEnabled': 'Discord PTT',
    'soundboardPage': tr('Discord soundboard'),
    'inputVolume': tr('Discord input volume'),
    'outputVolume': tr('Discord output volume'),
    'members': tr('Discord participants'),
  },
  ObsWidget.feature: {
    'status': tr('OBS connection'),
    'program': tr('Program scene'),
    'preview': tr('Preview scene'),
    'profile': tr('OBS profile'),
    'collection': tr('Scene collection'),
    'transition': tr('Current transition'),
    'recording': tr('Recording status'),
    'recordPaused': tr('Recording paused'),
    'recordTime': tr('Recording duration'),
    'streaming': tr('Stream status'),
    'streamTime': tr('Stream duration'),
    'studio': tr('Studio mode'),
    'virtualCamera': tr('Virtual camera'),
    'replayBuffer': tr('Replay buffer'),
    'cpu': tr('OBS CPU usage'),
    'fps': 'OBS FPS',
    'droppedFrames': tr('Dropped frames'),
  },
  ObsWidget.previewFeature: {'image': tr('OBS program view')},
};

Panel obsPanelTemplate(CanvasSize canvas) {
  WidgetLayout entry(
    String id,
    String type,
    Bounds bounds, [
    JsonObject style = const {},
  ]) => WidgetLayout(
    id: id,
    type: type,
    bounds: bounds,
    style: style,
    binding: type == ObsWidget.preview
        ? ObsWidget.previewBinding
        : ObsWidget.binding,
  );
  final panel = Panel(
    id: 'obs-template',
    title: 'OBS',
    widgets: [
      entry(
        'preview',
        ObsWidget.preview,
        const Bounds(x: 20, y: 20, width: 680, height: 382),
      ),
      entry(
        'status',
        ObsWidget.status,
        const Bounds(x: 718, y: 20, width: 542, height: 250),
      ),
      entry(
        'mixer',
        ObsWidget.mixer,
        const Bounds(x: 718, y: 288, width: 542, height: 324),
      ),
      entry(
        'scenes',
        ObsWidget.scenes,
        const Bounds(x: 20, y: 420, width: 280, height: 192),
      ),
      for (final (index, kind) in const [
        ObsActionKind.record,
        ObsActionKind.stream,
        ObsActionKind.studio,
        ObsActionKind.previewToProgram,
        ObsActionKind.virtualCamera,
        ObsActionKind.screenshot,
      ].indexed)
        entry(
          kind.name,
          ObsWidget.button,
          Bounds(
            x: 310 + (index % 3) * 132,
            y: 420 + (index ~/ 3) * 98,
            width: 126,
            height: 94,
          ),
          {
            ObsAction.styleKey: ObsAction(
              kind: kind,
              hold: kind.supportsHold,
            ).toJson(),
          },
        ),
    ],
  );
  return Layout(
    canvas: const CanvasSize(width: 1280, height: 632),
    panels: [panel],
  ).resizeCanvas(canvas).panels.single;
}

WidgetLayout templateFor(String type, Layout? defaults) {
  if (ObsWidget.titles.containsKey(type)) {
    final (width, height) = switch (type) {
      ObsWidget.button => (200, 114),
      ObsWidget.scenes => (300, 320),
      ObsWidget.mixer => (550, 310),
      ObsWidget.preview => (560, 315),
      _ => (450, 390),
    };
    return WidgetLayout(
      id: '',
      type: type,
      bounds: Bounds(x: 0, y: 0, width: width, height: height),
      style: const {},
      binding: type == ObsWidget.preview
          ? ObsWidget.previewBinding
          : ObsWidget.binding,
    );
  }
  switch (type) {
    case 'text':
      return WidgetLayout(
        id: '',
        type: 'text',
        bounds: Bounds(x: 0, y: 0, width: 310, height: 55),
        style: {'text': tr('New text'), 'fontSize': 30, 'color': '#E8F8F0'},
      );
    case 'button':
      return WidgetLayout(
        id: '',
        type: 'button',
        bounds: Bounds(x: 0, y: 0, width: 290, height: 185),
        style: {
          'text': tr('New button'),
          'icon': 'launch',
          'background': '#25483E',
          'color': '#E8F8F0',
          'fontSize': 32,
        },
      );
    case 'background':
      return const WidgetLayout(
        id: '',
        type: 'background',
        bounds: Bounds(x: 0, y: 0, width: 1208, height: 648),
        style: {'fill': '#21332D'},
      );
    case 'image':
      return const WidgetLayout(
        id: '',
        type: 'image',
        bounds: Bounds(x: 0, y: 0, width: 260, height: 260),
        style: {'fit': 'contain'},
      );
    case 'webView':
      return const WidgetLayout(
        id: '',
        type: 'webView',
        bounds: Bounds(x: 0, y: 0, width: 480, height: 280),
        style: {},
      );
    case 'slider':
      return DiscordVoiceWidget.inputVolume.toWidget(
        id: '',
        bounds: const Bounds(x: 0, y: 0, width: 435, height: 84),
      );
    case DiscordTriggerAction.widgetType:
      return const WidgetLayout(
        id: '',
        type: DiscordTriggerAction.widgetType,
        bounds: Bounds(x: 0, y: 0, width: 150, height: 84),
        style: {},
        binding: DiscordTriggerAction.binding,
      );
  }
  if (defaults != null) {
    for (final panel in defaults.panels) {
      for (final widget in panel.widgets) {
        if (widget.type == type) return widget;
      }
    }
  }

  if (DiscordVoiceWidget.fromType(type) case final voice?) {
    return voice.toWidget(
      id: '',
      bounds: const Bounds(x: 0, y: 0, width: 150, height: 84),
    );
  }
  if (type == 'audioInputs' || type == 'audioOutputs' || type == 'audioMixer') {
    final (field, bounds) = switch (type) {
      'audioMixer' => (
        'sessions',
        const Bounds(x: 0, y: 0, width: 720, height: 360),
      ),
      'audioInputs' => (
        'inputs',
        const Bounds(x: 0, y: 0, width: 360, height: 92),
      ),
      _ => ('outputs', const Bounds(x: 0, y: 0, width: 360, height: 92)),
    };
    return WidgetLayout(
      id: '',
      type: type,
      bounds: bounds,
      style: const {},
      binding: {'feature': 'audio', 'field': field},
    );
  }
  return WidgetLayout(
    id: '',
    type: type,
    bounds: const Bounds(x: 0, y: 0, width: 260, height: 150),
    style: const {'fill': '#21332D'},
  );
}
