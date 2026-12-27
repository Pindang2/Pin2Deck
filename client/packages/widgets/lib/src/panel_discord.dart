import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'dashboard_palette.dart';
import 'discord_status.dart';
import 'discord_voice_shortcuts.dart';
import 'panel_volume_slider.dart';

part 'panel_discord_members.dart';

abstract final class DiscordMemberLayout {
  static const viewKey = 'memberView';
  static const fieldsKey = 'memberFields';
  static const sliderWidthKey = 'memberSliderWidthPercent';
  static const minSliderWidth = 30.0;
  static const maxSliderWidth = 75.0;
  static const defaultSliderWidth = 55.0;

  static double sliderWidthPercent(JsonObject style) {
    final value = style[sliderWidthKey];
    if (value is! num || !value.isFinite) return defaultSliderWidth;
    return value.toDouble().clamp(minSliderWidth, maxSliderWidth);
  }

  static DiscordMemberView view(JsonObject style) =>
      VolumeListView.fromStorage(style[viewKey]);

  static Set<DiscordMemberField> fields(JsonObject style) {
    final fields = style[fieldsKey];
    if (fields is! List)
      return const {
        DiscordMemberField.name,
        DiscordMemberField.status,
        DiscordMemberField.fader,
        DiscordMemberField.volume,
      };
    return {
      for (final field in DiscordMemberField.values)
        if (fields.contains(field.name)) field,
    };
  }
}

typedef DiscordMemberView = VolumeListView;

extension DiscordMemberViewFields on VolumeListView {
  bool allows(DiscordMemberField field) =>
      allowsName || field != DiscordMemberField.name;
}

enum DiscordMemberField {
  avatar('Avatar'),
  name('Name'),
  status('Status'),
  fader('Volume fader'),
  volume('Volume value');

  const DiscordMemberField(this._label);
  final String _label;
  String get label => tr(_label);
}

class PanelDiscord extends StatelessWidget {
  const PanelDiscord({
    super.key,
    required this.type,
    required this.fields,
    required this.scale,
    required this.send,
    this.panelId,
    this.widgetId,
    this.style = const {},
    this.colorScheme,
    this.labelColor,
  });

  final String type;
  final JsonObject fields;
  final double scale;
  final bool Function(Command)? send;
  final String? panelId;
  final String? widgetId;
  final JsonObject style;
  final ColorScheme? colorScheme;
  final Color? labelColor;

  ColorScheme get _colors => colorScheme ?? DashboardPalette.classic.scheme;

  bool get _connected => fields['status'] == 'connected';
  bool get _canSend => _connected && send != null;
  String? get _favoriteName => switch (fields['favoriteSound']) {
    {'name': final String name} when name.isNotEmpty => name,
    _ => null,
  };

  void _action(String name, JsonObject args) =>
      send?.call(Command(name: 'discord.$name', args: args));

  TextStyle _style(num size, {Color? color, bool bold = false}) => TextStyle(
    color: color ?? _colors.onSurface,
    fontSize: size * scale,
    fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
  );

  @override
  Widget build(BuildContext context) {
    if (DiscordVoiceWidget.fromType(type) case final voice?) {
      return _voice(context, voice);
    }
    return switch (type) {
      DiscordTriggerAction.widgetType => _trigger(context),
      'discordControls' => _controls(context),
      'discordLevels' => Column(
        children: [
          for (final level in DiscordVoiceWidget.sliders)
            Expanded(child: _volume(level)),
        ],
      ),
      'discordMembers' => _DiscordMembers(
        fields: fields,
        style: style,
        colors: _colors,
        scale: scale,
        onVolume: _canSend
            ? (id, value) => _action('participantVolume', {
                'userId': id,
                'volume': value.round(),
              })
            : null,
      ),
      _ => _summary(),
    };
  }

  Widget _trigger(BuildContext context) {
    final action = DiscordTriggerAction.fromJson(
      style[DiscordTriggerAction.styleKey],
    );
    final channel = fields['channelId'] as String?;
    final enabled =
        _canSend &&
        action != null &&
        (action.kind != DiscordTriggerKind.sound ||
            (channel != null && fields['pushToTalkActive'] != true));
    return _control(
      icon: switch (action?.kind) {
        DiscordTriggerKind.voice => Icons.call_outlined,
        DiscordTriggerKind.text => Icons.tag,
        DiscordTriggerKind.sound => Icons.volume_up_outlined,
        null => Icons.bolt_outlined,
      },
      label: action?.name ?? DiscordTriggerAction.widgetTitle,
      onTap: enabled ? () => _runTrigger(context, action, channel) : null,
    );
  }

  Future<void> _runTrigger(
    BuildContext context,
    DiscordTriggerAction action,
    String? channel,
  ) async {
    String? fromChannel;
    if (action.kind == DiscordTriggerKind.voice &&
        channel != null &&
        channel != action.id) {
      final move = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Switch voice channel')),
          content: Text(
            tr('Leave the current call and join “{p0}”?', [action.name]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Switch')),
            ),
          ],
        ),
      );
      if (move != true || !context.mounted) return;
      fromChannel = channel;
    }
    _action('trigger', {
      'panelId': panelId,
      'widgetId': widgetId,
      if (action.kind == DiscordTriggerKind.sound) 'channelId': channel,
      'fromChannelId': ?fromChannel,
    });
  }

  Widget _summary() {
    final channel = fields['channel'] as String?;
    final guild = fields['guild'] as String?;
    final ping = fields['ping'];
    final region = fields['region'] as String?;
    final host = fields['hostname'] as String?;
    return LayoutBuilder(
      builder: (context, constraints) {
        return Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _connected
                        ? channel ?? tr('No voice channel connected')
                        : discordStatusText(fields['status']),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _style(35, bold: true),
                  ),
                  if (guild != null)
                    Text(
                      guild,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _style(24, color: _colors.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            if (ping is num || region != null || host != null)
              Flexible(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (ping is num)
                      Text(
                        '${ping.round()} ms',
                        style: _style(29, color: _colors.primary, bold: true),
                      ),
                    if (region != null || host != null)
                      Text(
                        region ?? host!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _style(21, color: _colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _controls(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Expanded(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final control in DiscordVoiceWidget.buttons.take(3))
              Expanded(child: _voice(context, control, showError: false)),
          ],
        ),
      ),
      Expanded(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _voice(context, DiscordVoiceWidget.pushToTalk)),
            Expanded(
              flex: _favoriteName == null ? 2 : 1,
              child: _voice(context, DiscordVoiceWidget.soundboard),
            ),
            if (_favoriteName != null)
              Expanded(
                child: _voice(context, DiscordVoiceWidget.favoriteSound),
              ),
          ],
        ),
      ),
      if (fields['commandError'] == true)
        Text(
          tr('Discord did not apply the change.'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _style(20, color: _colors.error),
        ),
    ],
  );

  Widget _voice(
    BuildContext context,
    DiscordVoiceWidget voice, {
    bool showError = true,
  }) {
    final channel = fields['channelId'] as String?;
    final soundEnabled = _canSend && fields['pushToTalkActive'] != true;
    switch (voice) {
      case DiscordVoiceWidget.microphone:
        final muted = fields['microphoneMuted'];
        final button = _control(
          icon: muted == true
              ? Icons.mic_off_outlined
              : Icons.mic_none_outlined,
          label: muted == true ? tr('Unmute mic') : tr('Mute mic'),
          onTap: _canSend && muted is bool
              ? () => _action('microphone', {'muted': !muted})
              : null,
        );
        if (!showError || fields['commandError'] != true) return button;
        return Column(
          children: [
            Expanded(child: button),
            Text(
              tr('Action failed'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _style(18, color: _colors.error),
            ),
          ],
        );
      case DiscordVoiceWidget.headphones:
        final muted = fields['headphonesMuted'];
        return _control(
          icon: muted == true
              ? Icons.headset_off_outlined
              : Icons.headset_outlined,
          label: muted == true ? tr('Undeafen') : tr('Deafen'),
          onTap: _canSend && muted is bool
              ? () => _action('headphones', {'muted': !muted})
              : null,
        );
      case DiscordVoiceWidget.leaveChannel:
        return _control(
          icon: Icons.call_end_outlined,
          label: tr('Leave channel'),
          onTap: _canSend && channel != null
              ? () => _leave(context, channel)
              : null,
        );
      case DiscordVoiceWidget.pushToTalk:
        return PushToTalkButton(
          channel: channel,
          enabled: _canSend && fields['pushToTalkEnabled'] == true,
          active: fields['pushToTalkActive'] == true,
          scale: scale,
          send: send,
        );
      case DiscordVoiceWidget.soundboard:
        return DiscordSoundboardButton(
          channel: channel,
          enabled: soundEnabled,
          favorite: fields['favoriteSound'],
          page: fields['soundboardPage'],
          scale: scale,
          send: send,
        );
      case DiscordVoiceWidget.favoriteSound:
        return DiscordFavoriteSoundButton(
          name: _favoriteName,
          scale: scale,
          onPlay: soundEnabled && channel != null
              ? () => _action('playFavorite', {'channelId': channel})
              : null,
        );
      case DiscordVoiceWidget.inputVolume:
      case DiscordVoiceWidget.outputVolume:
        return _volume(voice);
    }
  }

  Widget _control({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
  }) => TextButton(
    onPressed: onTap,
    style: discordControlButtonStyle.merge(
      TextButton.styleFrom(
        foregroundColor: _colors.primary,
        disabledForegroundColor: _colors.onSurfaceVariant.withValues(alpha: .4),
      ),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 43 * scale),
          Text(
            label,
            style: TextStyle(
              fontSize: 23 * scale,
              color: onTap == null ? null : labelColor,
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _leave(BuildContext context, String channel) async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Leave the voice channel?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Leave')),
          ),
        ],
      ),
    );
    if (leave == true && context.mounted)
      _action('leave', {'channelId': channel});
  }

  Widget _volume(DiscordVoiceWidget voice) {
    final input = voice == DiscordVoiceWidget.inputVolume;
    final label = input ? tr('Input volume') : tr('Output volume');
    final field = voice.field;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          SizedBox(
            width: math.min(130 * scale, constraints.maxWidth * .36),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _style(23),
            ),
          ),
          Expanded(
            child: _VoiceSlider(
              value: fields[field] as num?,
              maximum: input ? 100 : 200,
              label: label,
              scale: scale,
              valueWidth: math.min(55 * scale, constraints.maxWidth * .2),
              onSet: _canSend
                  ? (level) => _action(field, {'volume': level})
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _VoiceSlider extends StatefulWidget {
  const _VoiceSlider({
    required this.value,
    required this.maximum,
    required this.label,
    required this.scale,
    required this.onSet,
    this.valueWidth,
    this.showValue = true,
    this.vertical = false,
  });
  final num? value;
  final double maximum;
  final String label;
  final double scale;
  final ValueChanged<double>? onSet;
  final double? valueWidth;
  final bool showValue;
  final bool vertical;

  @override
  State<_VoiceSlider> createState() => _VoiceSliderState();
}

class _VoiceSliderState extends State<_VoiceSlider> {
  double? _local;
  Timer? _settle;

  @override
  void didUpdateWidget(_VoiceSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onSet == null ||
        (widget.value != null &&
            _local != null &&
            (widget.value! - _local!).abs() < 1)) {
      _local = null;
      _settle?.cancel();
    }
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = (_local ?? widget.value?.toDouble() ?? 0).clamp(
      0.0,
      widget.maximum,
    );
    return PanelVolumeSlider(
      value: widget.value == null ? null : value,
      maximum: widget.maximum,
      percentFactor: 1,
      label: widget.label,
      scale: widget.scale,
      valueWidth: widget.valueWidth,
      showValue: widget.showValue,
      vertical: widget.vertical,
      onChanged: widget.onSet == null || widget.value == null
          ? null
          : (value) {
              _settle?.cancel();
              setState(() => _local = value);
            },
      onChangeEnd: (value) {
        widget.onSet?.call(value);
        _settle = Timer(
          const Duration(seconds: 2),
          () => setState(() => _local = null),
        );
      },
    );
  }
}
