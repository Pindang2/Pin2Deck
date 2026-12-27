import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

enum MediaTransportStyle {
  standard('Standard icons'),
  filled('Emphasized play'),
  tonal('Tonal buttons'),
  outlined('Outlined'),
  connected('Joined');

  const MediaTransportStyle(this._label);

  static const styleKey = 'transportStyle';

  static MediaTransportStyle of(JsonObject style) => values.firstWhere(
    (option) => option.name == style[styleKey],
    orElse: () => standard,
  );

  final String _label;
  String get label => tr(_label);
}

class MediaTransportButtons extends StatelessWidget {
  const MediaTransportButtons({
    super.key,
    required this.preset,
    required this.colors,
    required this.playing,
    required this.onPrevious,
    required this.onPlayPause,
    required this.onNext,
  });

  final MediaTransportStyle preset;
  final ColorScheme colors;
  final bool playing;
  final VoidCallback? onPrevious;
  final VoidCallback? onPlayPause;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final connected = preset == MediaTransportStyle.connected;
    final gap = SizedBox(
      width: switch (preset) {
        MediaTransportStyle.standard => 27,
        MediaTransportStyle.connected => 4,
        _ => 16,
      },
    );
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button(Icons.skip_previous, tr('Previous track'), onPrevious),
        gap,
        _button(
          playing ? Icons.pause : Icons.play_arrow,
          playing ? tr('Pause') : tr('Play'),
          onPlayPause,
          main: true,
        ),
        gap,
        _button(Icons.skip_next, tr('Next track'), onNext),
      ],
    );
    return FittedBox(
      fit: BoxFit.contain,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: connected
            ? DecoratedBox(
                decoration: ShapeDecoration(
                  shape: const StadiumBorder(),
                  color: colors.surfaceContainer,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: buttons,
                ),
              )
            : buttons,
      ),
    );
  }

  Widget _button(
    IconData icon,
    String label,
    VoidCallback? onPressed, {
    bool main = false,
  }) {
    final standard = preset == MediaTransportStyle.standard;
    final tonal = preset == MediaTransportStyle.tonal;
    final outlined = preset == MediaTransportStyle.outlined;
    final connected = preset == MediaTransportStyle.connected;
    final filled = main && (connected || preset == MediaTransportStyle.filled);
    final accent = colors.primary;
    final height = standard ? 74.0 : (main && !connected ? 88.0 : 70.0);
    final width = connected && main ? 104.0 : height;
    final size = Size(width, height);
    final neutral = colors.onSurface;
    final foreground = filled
        ? (accent.computeLuminance() > .179 ? Colors.black : Colors.white)
        : tonal
        ? neutral
        : accent;
    final background = filled
        ? accent
        : tonal
        ? Color.alphaBlend(
            accent.withValues(alpha: main ? .30 : .14),
            colors.surfaceContainer,
          )
        : Colors.transparent;
    return IconButton(
      onPressed: onPressed,
      tooltip: label,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        foregroundColor: foreground,
        backgroundColor: background,
        disabledForegroundColor: neutral.withValues(alpha: .27),
        disabledBackgroundColor: filled || tonal
            ? neutral.withValues(alpha: .12)
            : Colors.transparent,
        iconSize: standard ? 48 : (main ? 52 : 40),
        minimumSize: size,
        maximumSize: size,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: tonal
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(main ? 28 : 22),
              )
            : const StadiumBorder(),
        side: outlined
            ? BorderSide(
                color: onPressed == null
                    ? neutral.withValues(alpha: .18)
                    : (main ? accent : colors.outline),
                width: main ? 3 : 2,
              )
            : null,
      ),
    );
  }
}
