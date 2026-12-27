import 'localization.dart';
import 'layout.dart';

enum DiscordTriggerKind {
  voice('Join voice channel'),
  text('Show channel'),
  sound('Play soundboard sound');

  const DiscordTriggerKind(this._label);

  final String _label;
  String get label => tr(_label);
}

class DiscordTriggerAction {
  const DiscordTriggerAction({
    required this.kind,
    required this.id,
    required this.name,
    this.guildName,
  });

  static const widgetType = 'discordTrigger';
  static const styleKey = 'discordAction';
  static String get widgetTitle => tr('Discord trigger');
  static const binding = {'feature': 'discord', 'field': 'status'};

  final DiscordTriggerKind kind;
  final String id;
  final String name;
  final String? guildName;

  static bool supports(String type) =>
      type == widgetType || type == DiscordVoiceWidget.favoriteSound.type;

  static DiscordTriggerAction? fromJson(Object? data) {
    if (data case final JsonObject fields) {
      final id = fields['id'];
      final name = fields['name'];
      final kind = fields['kind'];
      if (id is! String ||
          id.isEmpty ||
          name is! String ||
          name.isEmpty ||
          kind is! String) {
        return null;
      }
      final action = DiscordTriggerKind.values.asNameMap()[kind];
      if (action != null) {
        return DiscordTriggerAction(
          kind: action,
          id: id,
          name: name,
          guildName: fields['guildName'] is String
              ? fields['guildName'] as String
              : null,
        );
      }
    }
    return null;
  }

  JsonObject toJson() => {
    'kind': kind.name,
    'id': id,
    'name': name,
    'guildName': ?guildName,
  };
}

enum DiscordSummaryField {
  channel,
  guild,
  ping,
  hostname;

  WidgetLayout toWidget({
    required String id,
    required Bounds bounds,
    String feature = 'discord',
  }) => WidgetLayout(
    id: id,
    type: 'text',
    bounds: bounds,
    style: switch (this) {
      channel => const {
        'fontSize': 35,
        'color': '#EFF8F2',
        'bold': true,
        'format': 'discordChannel',
      },
      guild => const {'fontSize': 24, 'color': '#ADC2B8'},
      ping => const {
        'fontSize': 29,
        'color': '#74D9B3',
        'bold': true,
        'align': 'right',
        'format': 'milliseconds',
      },
      hostname => const {
        'fontSize': 21,
        'color': '#ADC2B8',
        'align': 'right',
        'format': 'discordVoiceServer',
      },
    },
    binding: {'feature': feature, 'field': name},
  );

  Bounds _placement(Bounds summary) {
    final top = this == channel || this == ping;
    final right = this == ping || this == hostname;
    final upperHeight = summary.height * .56;
    return Bounds(
      x: summary.x + (right ? summary.width / 2 : 0),
      y: summary.y + (top ? 0 : upperHeight),
      width: summary.width * (right ? .32 : .5),
      height: top ? upperHeight : summary.height - upperHeight,
    );
  }
}

enum DiscordVoiceWidget {
  microphone('discordMicrophone', 'microphoneMuted'),
  headphones('discordHeadphones', 'headphonesMuted'),
  leaveChannel('discordLeaveChannel', 'channelId'),
  pushToTalk('discordPushToTalk', 'pushToTalkEnabled'),
  soundboard('discordSoundboard', 'soundboardPage'),
  favoriteSound('discordFavoriteSound', 'favoriteSound'),
  inputVolume('discordInputVolume', 'inputVolume'),
  outputVolume('discordOutputVolume', 'outputVolume');

  const DiscordVoiceWidget(this.type, this.field);

  final String type;
  final String field;

  static const buttons = [
    microphone,
    headphones,
    leaveChannel,
    pushToTalk,
    soundboard,
    favoriteSound,
  ];
  static const sliders = [inputVolume, outputVolume];
  static final _byType = {for (final widget in values) widget.type: widget};

  static DiscordVoiceWidget? fromType(String type) => _byType[type];

  static DiscordVoiceWidget? sliderFor(String? feature, String? field) =>
      switch ((feature, field)) {
        ('discord', 'inputVolume') => inputVolume,
        ('discord', 'outputVolume') => outputVolume,
        _ => null,
      };

  WidgetLayout toWidget({
    required String id,
    required Bounds bounds,
    String feature = 'discord',
  }) => WidgetLayout(
    id: id,
    type: sliders.contains(this) && feature == 'discord' ? 'slider' : type,
    bounds: bounds,
    style: const {},
    binding: {'feature': feature, 'field': field},
  );
}

extension DiscordLayout on Layout {
  Layout splitDiscordWidgets() {
    final panels = this.panels.map(_splitPanel).toList();
    for (var i = 0; i < panels.length; i++) {
      if (!identical(panels[i], this.panels[i])) {
        return Layout(
          canvas: canvas,
          panels: panels,
          theme: theme,
          audioDevices: audioDevices,
        );
      }
    }
    return this;
  }
}

const _groupedTypes = {'discordSummary', 'discordControls', 'discordLevels'};

Panel _splitPanel(Panel panel) {
  if (!panel.widgets.any((item) => _groupedTypes.contains(item.type)))
    return panel;

  final ids = {for (final item in panel.widgets) item.id};
  final widgets = <WidgetLayout>[];
  for (final item in panel.widgets) {
    if (!_groupedTypes.contains(item.type)) {
      widgets.add(item);
      continue;
    }
    final binding = item.binding?['feature'];
    final feature = binding is String && binding.isNotEmpty
        ? binding
        : 'discord';
    if (item.type == 'discordSummary') {
      for (final field in DiscordSummaryField.values) {
        final id = field == DiscordSummaryField.channel
            ? item.id
            : _uniqueId('${item.id}-${field.name}', ids);
        widgets.add(
          field
              .toWidget(
                id: id,
                bounds: field._placement(item.bounds),
                feature: feature,
              )
              .copyWith(layer: item.layer),
        );
      }
      continue;
    }
    final buttons = item.type == 'discordControls';
    final entries = buttons
        ? DiscordVoiceWidget.buttons
        : DiscordVoiceWidget.sliders;
    final columns = buttons ? 3 : 1;
    final width = item.bounds.width / columns;
    final height = item.bounds.height / 2;
    for (final (index, entry) in entries.indexed) {
      widgets.add(
        entry
            .toWidget(
              id: index == 0
                  ? item.id
                  : _uniqueId('${item.id}-${entry.name}', ids),
              bounds: Bounds(
                x: item.bounds.x + (index % columns) * width,
                y: item.bounds.y + (index ~/ columns) * height,
                width: width,
                height: height,
              ),
              feature: feature,
            )
            .copyWith(layer: item.layer),
      );
    }
  }
  return Panel(
    id: panel.id,
    title: panel.title,
    customTitle: panel.customTitle,
    widgets: widgets,
  );
}

String _uniqueId(String base, Set<String> ids) {
  var candidate = base;
  var index = 2;
  while (!ids.add(candidate)) {
    candidate = '$base-${index++}';
  }
  return candidate;
}
