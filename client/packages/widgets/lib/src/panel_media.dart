import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'dashboard_palette.dart';
import 'media_progress_bar.dart';
import 'media_transport.dart';

class PanelMedia extends StatelessWidget {
  const PanelMedia({
    super.key,
    required this.type,
    required this.data,
    required this.scale,
    required this.command,
    required this.style,
  });

  final String type;
  final JsonObject data;
  final double scale;
  final bool Function(Command)? command;
  final JsonObject style;

  @override
  Widget build(BuildContext context) {
    final colors = PanelControlColors.of(context);
    final raw = data['sessions'];
    final sessions = {
      0: tr('Current media app'),
      if (raw is List)
        for (final entry in raw)
          if (entry case {'id': final int id, 'name': final String name})
            id: name,
    };
    final selected = data['selectedSession'];
    final timeline = _timelineFrom(data['timeline']);
    final controls = data['controls'];
    bool available(String action) =>
        controls is JsonObject && controls[action] == true && command != null;
    VoidCallback? action(String name) =>
        available(name) ? () => _transport(name) : null;
    return switch (type) {
      'mediaSessions' => DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          isExpanded: true,
          value: sessions.containsKey(selected) ? selected as int : 0,
          dropdownColor: colors.surfaceContainerHighest,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 27 * scale,
          ),
          iconEnabledColor: colors.primary,
          iconDisabledColor: colors.onSurfaceVariant,
          onChanged: sessions.length > 1 && command != null
              ? (id) {
                  command!(
                    Command(
                      name: 'media.select',
                      args: {'sessionId': id == 0 ? null : id},
                    ),
                  );
                }
              : null,
          items: sessions.entries
              .map(
                (entry) => DropdownMenuItem(
                  value: entry.key,
                  child: Text(
                    entry.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
        ),
      ),
      'mediaTransport' => MediaTransportButtons(
        preset: MediaTransportStyle.of(style),
        colors: colors,
        playing: timeline.playing,
        onPrevious: action('previous'),
        onPlayPause: action(timeline.playing ? 'pause' : 'play'),
        onNext: action('next'),
      ),
      _ => _MediaProgress(
        timeline: timeline,
        preset: MediaProgressStyle.of(style),
        scale: scale,
        onSeek: available('seek')
            ? (position) => _transport('seek', {'positionMs': position})
            : null,
      ),
    };
  }

  void _transport(String action, [JsonObject args = const {}]) {
    final session = data['sessionId'];
    if (session is int) {
      command?.call(
        Command(name: 'media.$action', args: {'sessionId': session, ...args}),
      );
    }
  }
}

typedef _Timeline = ({
  int anchor,
  int position,
  int duration,
  bool playing,
  double rate,
});

_Timeline _timelineFrom(Object? source) => switch (source) {
  {
    'anchorAtMs': final int anchor,
    'positionMs': final int position,
    'durationMs': final int duration,
    'playing': final bool playing,
    'rate': final num rate,
  }
      when duration >= 0 && rate.isFinite =>
    (
      anchor: anchor,
      position: position,
      duration: duration,
      playing: playing,
      rate: rate.toDouble(),
    ),
  _ => (anchor: 0, position: 0, duration: 0, playing: false, rate: 1.0),
};

class _MediaProgress extends StatefulWidget {
  const _MediaProgress({
    required this.timeline,
    required this.preset,
    required this.scale,
    required this.onSeek,
  });

  final _Timeline timeline;
  final MediaProgressStyle preset;
  final double scale;
  final ValueChanged<int>? onSeek;

  @override
  State<_MediaProgress> createState() => _MediaProgressState();
}

class _MediaProgressState extends State<_MediaProgress> {
  final _sinceAnchor = Stopwatch();
  Timer? _ticker;
  double? _drag;

  @override
  void initState() {
    super.initState();
    _reanchor();
  }

  @override
  void didUpdateWidget(covariant _MediaProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.timeline != widget.timeline) _reanchor();
    if (widget.onSeek == null) _drag = null;
  }

  void _reanchor() {
    _ticker?.cancel();
    _sinceAnchor.reset();
    if (widget.timeline.playing && widget.timeline.duration > 0) {
      _sinceAnchor.start();
      _ticker = Timer.periodic(const Duration(milliseconds: 250), (timer) {
        setState(() {});
        if (_position >= widget.timeline.duration) timer.cancel();
      });
    } else {
      _sinceAnchor.stop();
    }
  }

  double get _position {
    final timeline = widget.timeline;
    final elapsed = timeline.playing
        ? _sinceAnchor.elapsedMilliseconds * timeline.rate
        : 0.0;
    return (timeline.position + elapsed).clamp(
      0.0,
      timeline.duration.toDouble(),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = widget.timeline.duration;
    final shown = (_drag ?? _position).clamp(0.0, duration.toDouble());
    final onSeek = duration > 0 ? widget.onSeek : null;
    return MediaProgressBar(
      preset: widget.preset,
      colors: PanelControlColors.of(context),
      scale: widget.scale,
      position: shown,
      duration: duration,
      onChanged: onSeek == null
          ? null
          : (value) => setState(() => _drag = value),
      onChangeEnd: onSeek == null
          ? null
          : (value) {
              onSeek(value.round());
              setState(() => _drag = null);
            },
    );
  }
}
