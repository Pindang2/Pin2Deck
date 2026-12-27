import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'dashboard_palette.dart';
import 'panel_volume_slider.dart';

class PanelObs extends StatelessWidget {
  const PanelObs({
    super.key,
    required this.item,
    required this.panelId,
    required this.data,
    required this.scale,
    this.send,
    this.previewImage,
  });

  final WidgetLayout item;
  final String panelId;
  final JsonObject data;
  final double scale;
  final bool Function(Command)? send;
  final Widget? previewImage;

  void _run({String? target, double? volume, bool held = false}) {
    send?.call(
      Command(
        name: 'obs.run',
        args: {
          'panelId': panelId,
          'widgetId': item.id,
          'target': ?target,
          'volume': ?volume,
          if (held) 'heldMs': 5000,
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = PanelControlColors.of(context);
    final connected = data['status'] == 'connected';
    Widget message(String value) => Center(
      child: Padding(
        padding: EdgeInsets.all(8 * scale),
        child: Text(
          value,
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 20 * scale,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    );
    if (item.type == ObsWidget.button) return _button(connected);
    if (!connected) return message(obsConnectionLabel(data['status']));
    return switch (item.type) {
      ObsWidget.status => _status(context),
      ObsWidget.scenes => _scenes(context, message),
      ObsWidget.mixer => _mixer(message),
      ObsWidget.preview =>
        previewImage ?? message(tr('Loading OBS program view…')),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _button(bool connected) {
    final action = ObsAction.fromJson(item.style[ObsAction.styleKey]);
    final supported =
        action != null &&
        obsStrings(data['capabilities']).contains(action.kind.name);
    final label = obsString(item.style['text']) ?? _buttonLabel(action);
    final missing = switch (action?.kind) {
      ObsActionKind.previewToProgram when data['studio'] != true => tr(
        'Enable OBS Studio Mode.',
      ),
      ObsActionKind.scene
          when action?.mode == 'preview' && data['studio'] != true =>
        tr('Enable OBS Studio Mode.'),
      ObsActionKind.recordPause || ObsActionKind.chapter
          when data['recording'] != true =>
        tr('Start recording in OBS.'),
      ObsActionKind.saveReplay when data['replayBuffer'] != true => tr(
        'Start the OBS replay buffer.',
      ),
      _ => null,
    };
    final collection = action?.collection;
    final tooltip = action == null
        ? tr('Choose an OBS action in the editor.')
        : !connected
        ? obsConnectionLabel(data['status'])
        : !supported
        ? tr('The connected OBS instance does not support this action.')
        : collection != null && collection != data['collection']
        ? tr('Open the scene collection “{p0}” in OBS.', [collection])
        : missing;
    return _ObsButton(
      label: label,
      tooltip: tooltip ?? action!.summary,
      active: connected && _active(action, data),
      icon: _icon(action?.kind),
      hold: action?.hold == true,
      scale: scale,
      run: send != null && tooltip == null && action != null
          ? () => _run(held: action.hold)
          : null,
    );
  }

  Widget _status(BuildContext context) {
    final labels = [
      (tr('Program'), obsString(data['program'])),
      if (data['studio'] == true) (tr('Preview'), obsString(data['preview'])),
      (tr('Scene collection'), obsString(data['collection'])),
      (tr('Profiles'), obsString(data['profile'])),
      (
        tr('Stream'),
        _output(
          data['streaming'],
          data['streamTime'],
          data['streamReconnect'] == true ? tr('Reconnecting') : tr('Live'),
        ),
      ),
      (
        tr('Record'),
        _output(
          data['recording'],
          data['recordTime'],
          data['recordPaused'] == true ? tr('Pause') : tr('Recording'),
        ),
      ),
      (tr('Virtual camera'), _output(data['virtualCamera'], null, tr('On'))),
      (
        tr('Replay buffer'),
        _output(data['replayBuffer'], null, tr('Waiting to save')),
      ),
      (tr('Rendering'), _renderStats(data)),
    ];
    final colors = PanelControlColors.of(context);
    return ListView(
      padding: EdgeInsets.all(12 * scale),
      children: [
        Text(
          ['OBS', obsString(data['version'])].whereType<String>().join(' '),
          style: TextStyle(
            fontSize: 27 * scale,
            fontWeight: FontWeight.bold,
            color: colors.primary,
          ),
        ),
        SizedBox(height: 6 * scale),
        for (final (label, value) in labels)
          if (value != null)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 3 * scale),
              child: Row(
                children: [
                  Expanded(
                    child: _label(label, colors.onSurfaceVariant, 20 * scale),
                  ),
                  SizedBox(width: 8 * scale),
                  Expanded(
                    flex: 2,
                    child: _label(value, colors.onSurface, 20 * scale),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _scenes(BuildContext context, Widget Function(String) message) {
    final names = obsStrings(data['scenes']);
    final preview = item.style[ObsWidget.sceneModeKey] == 'preview';
    final selected = data[preview ? 'preview' : 'program'];
    if (preview && data['studio'] != true)
      return message(tr('Enable OBS Studio Mode.'));
    if (names.isEmpty) return message(tr('No OBS scenes.'));
    final colors = PanelControlColors.of(context);
    return ListView.separated(
      padding: EdgeInsets.all(8 * scale),
      itemCount: names.length,
      separatorBuilder: (_, _) => SizedBox(height: 4 * scale),
      itemBuilder: (_, index) {
        final scene = names[index];
        final active = selected == scene;
        return Semantics(
          selected: active,
          child: Material(
            color: active ? colors.secondaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(12 * scale),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: send == null || active ? null : () => _run(target: scene),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 11 * scale,
                  vertical: 9 * scale,
                ),
                child: Row(
                  children: [
                    Icon(
                      active
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 23 * scale,
                      color: colors.primary,
                    ),
                    SizedBox(width: 9 * scale),
                    Expanded(
                      child: _label(
                        scene,
                        active ? colors.onSecondaryContainer : colors.onSurface,
                        23 * scale,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _mixer(Widget Function(String) message) {
    final sources = obsEntries(data['audio']);
    if (sources.isEmpty) return message(tr('No OBS audio sources.'));
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: 8 * scale, vertical: 4 * scale),
      children: [
        for (final source in sources)
          if (obsString(source['name']) case final name?)
            _MixerRow(
              key: ValueKey(name),
              name: name,
              value: source['volume'] is num
                  ? (source['volume'] as num).toDouble()
                  : null,
              muted: source['muted'] == true,
              scale: scale,
              onVolume: send == null
                  ? null
                  : (value) => _run(target: name, volume: value),
              onMute: send == null ? null : () => _run(target: name),
            ),
      ],
    );
  }
}

class _ObsButton extends StatefulWidget {
  const _ObsButton({
    required this.label,
    required this.tooltip,
    required this.active,
    required this.icon,
    required this.hold,
    required this.scale,
    required this.run,
  });

  final String label;
  final String tooltip;
  final bool active;
  final IconData icon;
  final bool hold;
  final double scale;
  final VoidCallback? run;

  @override
  State<_ObsButton> createState() => _ObsButtonState();
}

class _ObsButtonState extends State<_ObsButton>
    with SingleTickerProviderStateMixin {
  late final _progress =
      AnimationController(vsync: this, duration: const Duration(seconds: 5))
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) widget.run?.call();
        });

  @override
  void didUpdateWidget(covariant _ObsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.hold || widget.run == null || oldWidget.label != widget.label)
      _progress.reset();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PanelControlColors.of(context);
    final allowed = widget.run != null;
    final scale = widget.scale;
    final background = widget.active
        ? colors.primary
        : colors.secondaryContainer;
    final foreground =
        PanelControlColors.textOverrideOf(context) ??
        (widget.active ? colors.onPrimary : colors.onSecondaryContainer);
    final radius = BorderRadius.circular(15 * scale);
    final content = FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(widget.icon, size: 34 * scale),
          SizedBox(height: 4 * scale),
          Text(widget.label, style: TextStyle(fontSize: 23 * scale)),
          if (widget.hold)
            Text(
              tr('Hold for 5 seconds'),
              style: TextStyle(fontSize: 16 * scale),
            ),
        ],
      ),
    );
    return Tooltip(
      message: widget.tooltip,
      triggerMode: widget.hold ? TooltipTriggerMode.manual : null,
      child: !widget.hold
          ? FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: Size.zero,
                padding: EdgeInsets.all(7 * scale),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: radius),
                backgroundColor: background,
                foregroundColor: foreground,
              ),
              onPressed: widget.run,
              child: content,
            )
          : Semantics(
              button: true,
              enabled: allowed,
              label: tr('{p0}, hold for 5 seconds', [widget.label]),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPressDown: allowed
                    ? (_) => _progress.forward(from: 0)
                    : null,
                onLongPressCancel: allowed ? _progress.reset : null,
                onLongPressEnd: allowed ? (_) => _progress.reset() : null,
                onLongPressMoveUpdate: allowed
                    ? (details) {
                        if (details.offsetFromOrigin.distance > 24)
                          _progress.reset();
                      }
                    : null,
                child: Material(
                  color: allowed ? background : colors.surfaceContainerHigh,
                  borderRadius: radius,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(
                        child: Padding(
                          padding: EdgeInsets.all(7 * scale),
                          child: DefaultTextStyle.merge(
                            style: TextStyle(
                              color: allowed
                                  ? foreground
                                  : colors.onSurfaceVariant,
                            ),
                            child: IconTheme.merge(
                              data: IconThemeData(
                                color: allowed
                                    ? foreground
                                    : colors.onSurfaceVariant,
                              ),
                              child: content,
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _progress,
                          builder: (_, _) => _progress.value == 0
                              ? const SizedBox.shrink()
                              : Align(
                                  alignment: Alignment.bottomCenter,
                                  child: FractionallySizedBox(
                                    widthFactor: .87,
                                    child: LinearProgressIndicator(
                                      value: _progress.value,
                                      minHeight: 4 * scale,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _MixerRow extends StatefulWidget {
  const _MixerRow({
    super.key,
    required this.name,
    required this.value,
    required this.muted,
    required this.scale,
    required this.onVolume,
    required this.onMute,
  });
  final String name;
  final double? value;
  final bool muted;
  final double scale;
  final ValueChanged<double>? onVolume;
  final VoidCallback? onMute;

  @override
  State<_MixerRow> createState() => _MixerRowState();
}

class _MixerRowState extends State<_MixerRow> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final colors = PanelControlColors.of(context);
    final value = _drag ?? widget.value?.clamp(0, 2).toDouble();
    return SizedBox(
      height: math.max(32, 56 * scale),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: _label(widget.name, colors.onSurface, 22 * scale),
          ),
          Expanded(
            flex: 3,
            child: PanelVolumeSlider(
              value: value,
              label: tr('{p0} volume', [widget.name]),
              scale: scale,
              maximum: 2,
              onChanged: widget.onVolume == null
                  ? null
                  : (value) => setState(() => _drag = value),
              onChangeEnd: widget.onVolume == null
                  ? null
                  : (value) {
                      setState(() => _drag = null);
                      widget.onVolume?.call(value);
                    },
            ),
          ),
          IconButton(
            onPressed: widget.onMute,
            tooltip:
                '${widget.name} ${widget.muted ? tr('Unmute') : tr('Mute')}',
            icon: Icon(
              widget.muted
                  ? Icons.volume_off_outlined
                  : Icons.volume_up_outlined,
              size: 25 * scale,
              color: widget.muted ? colors.onSurfaceVariant : colors.primary,
            ),
          ),
        ],
      ),
    );
  }
}

String _buttonLabel(ObsAction? action) => switch (action?.kind) {
  ObsActionKind.sceneTransition => action!.scene ?? action.kind.label,
  final kind? => action!.target ?? kind.label,
  null => ObsWidget.titles[ObsWidget.button]!,
};

bool _active(ObsAction? action, JsonObject data) {
  if (action == null ||
      (action.collection != null && data['collection'] != action.collection))
    return false;
  final target = action.target;
  return switch (action.kind) {
    ObsActionKind.record => data['recording'] == true,
    ObsActionKind.recordPause => data['recordPaused'] == true,
    ObsActionKind.virtualCamera => data['virtualCamera'] == true,
    ObsActionKind.profile => target == data['profile'],
    ObsActionKind.scene =>
      target == data[action.mode == 'preview' ? 'preview' : 'program'],
    ObsActionKind.mute => obsEntries(
      data['audio'],
    ).any((item) => item['name'] == target && item['muted'] == true),
    ObsActionKind.stream => data['streaming'] == true,
    ObsActionKind.studio => data['studio'] == true,
    ObsActionKind.visibility => obsEntries(data['items']).any(
      (item) =>
          item['scene'] == action.scene &&
          item['itemId'] == action.itemId &&
          item['target'] == target &&
          item['enabled'] == true,
    ),
    ObsActionKind.replayBuffer => data['replayBuffer'] == true,
    ObsActionKind.collection => target == data['collection'],
    ObsActionKind.media => obsEntries(data['media']).any(
      (item) =>
          item['name'] == target && item['state'] == 'OBS_MEDIA_STATE_PLAYING',
    ),
    ObsActionKind.filter => obsEntries(data['filters']).any(
      (item) =>
          item['scene'] == action.scene &&
          item['target'] == target &&
          item['enabled'] == true,
    ),
    ObsActionKind.transition => target == data['transition'],
    ObsActionKind.sceneTransition => obsEntries(data['sceneOverrides']).any(
      (item) =>
          item['scene'] == action.scene &&
          item['target'] == target &&
          (action.durationMs == null ||
              item['durationMs'] == action.durationMs),
    ),
    _ => false,
  };
}

IconData _icon(ObsActionKind? kind) => switch (kind) {
  ObsActionKind.record => Icons.fiber_manual_record,
  ObsActionKind.recordPause => Icons.pause_circle_outline,
  ObsActionKind.chapter => Icons.bookmark_add_outlined,
  ObsActionKind.virtualCamera => Icons.videocam_outlined,
  ObsActionKind.profile => Icons.person_outline,
  ObsActionKind.scene => Icons.dashboard_outlined,
  ObsActionKind.mute => Icons.volume_off_outlined,
  ObsActionKind.stream => Icons.sensors,
  ObsActionKind.studio => Icons.view_week_outlined,
  ObsActionKind.visibility => Icons.visibility_outlined,
  ObsActionKind.replayBuffer => Icons.history,
  ObsActionKind.saveReplay => Icons.save_outlined,
  ObsActionKind.collection => Icons.folder_copy_outlined,
  ObsActionKind.media => Icons.play_arrow,
  ObsActionKind.previewToProgram => Icons.double_arrow,
  ObsActionKind.filter => Icons.filter_alt_outlined,
  ObsActionKind.screenshot => Icons.photo_camera_outlined,
  ObsActionKind.transition || ObsActionKind.sceneTransition => Icons.swap_horiz,
  null => Icons.bolt,
};

String? _output(Object? active, Object? time, String label) {
  if (active is! bool) return null;
  if (!active) return tr('Off');
  final timecode = obsString(time)?.split('.').first;
  return timecode == null ? label : '$label · $timecode';
}

String? _renderStats(JsonObject data) {
  final fps = data['fps'];
  final cpu = data['cpu'];
  final skipped = data['droppedFrames'];
  if (fps is! num || cpu is! num) return null;
  return '${fps.toStringAsFixed(0)} FPS · CPU ${cpu.toStringAsFixed(1)}%'
      '${skipped is num && skipped > 0 ? tr(' · Dropped {p0}', [skipped.toInt()]) : ''}';
}

Widget _label(String text, Color color, double size) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: TextStyle(color: color, fontSize: size),
);
