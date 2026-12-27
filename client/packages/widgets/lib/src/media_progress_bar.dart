import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

enum MediaProgressStyle {
  standard('Standard slider'),
  thin('Thin line'),
  capsule('Filled pill'),
  marker('Marker'),
  stacked('Time above');

  const MediaProgressStyle(this._label);

  static const styleKey = 'progressStyle';

  static MediaProgressStyle of(JsonObject style) => values.firstWhere(
    (option) => option.name == style[styleKey],
    orElse: () => standard,
  );

  final String _label;
  String get label => tr(_label);
}

class MediaProgressBar extends StatelessWidget {
  const MediaProgressBar({
    super.key,
    required this.preset,
    required this.colors,
    required this.scale,
    required this.position,
    required this.duration,
    this.onChanged,
    this.onChangeEnd,
  });

  final MediaProgressStyle preset;
  final ColorScheme colors;
  final double scale;
  final double position;
  final int duration;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final stacked = preset == MediaProgressStyle.stacked;
      final size = math.min(
        scale,
        math.min(
          constraints.maxWidth / 200,
          constraints.maxHeight / (stacked ? 64 : 32),
        ),
      );
      if (size <= 0) return const SizedBox.shrink();

      final text = TextStyle(
        color: colors.onSurfaceVariant,
        fontSize: 23 * size,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      Widget time(String value, Alignment alignment) => ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: constraints.maxWidth * .25,
          maxHeight: 30 * size,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: alignment,
          child: Text(value, style: text, maxLines: 1),
        ),
      );

      final elapsed = time(_clock(position.toInt()), Alignment.centerLeft);
      final total = time(
        duration > 0 ? _clock(duration) : '—',
        Alignment.centerRight,
      );
      final slider = Slider(
        value: position,
        max: duration > 0 ? duration.toDouble() : 1,
        activeColor: colors.primary,
        inactiveColor: colors.onSurfaceVariant.withValues(alpha: .22),
        semanticFormatterCallback: (value) => _clock(value.toInt()),
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      );
      final compact = constraints.maxHeight < 24 || constraints.maxWidth < 140;
      final control = preset == MediaProgressStyle.standard && !compact
          ? slider
          : SliderTheme(data: _sliderTheme(context, size), child: slider);

      if (stacked) {
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [elapsed, total],
            ),
            Flexible(
              child: SizedBox(height: 32 * size, child: control),
            ),
          ],
        );
      }
      return Row(
        children: [
          elapsed,
          Expanded(child: control),
          total,
        ],
      );
    },
  );

  SliderThemeData _sliderTheme(BuildContext context, double size) {
    final marker = preset == MediaProgressStyle.marker;
    final capsule = preset == MediaProgressStyle.capsule;
    final stacked = preset == MediaProgressStyle.stacked;
    return SliderTheme.of(context).copyWith(
      trackHeight: (capsule ? 16 : (marker || stacked ? 7 : 3)) * size,
      trackShape: marker
          ? const GappedSliderTrackShape()
          : const RoundedRectSliderTrackShape(),
      trackGap: 6 * size,
      thumbShape: switch (preset) {
        MediaProgressStyle.marker => const HandleThumbShape(),
        MediaProgressStyle.capsule => SliderComponentShape.noThumb,
        _ => RoundSliderThumbShape(enabledThumbRadius: 7 * size),
      },
      thumbSize: WidgetStatePropertyAll(Size(6 * size, 30 * size)),
      overlayShape: RoundSliderOverlayShape(overlayRadius: 15 * size),
      padding: EdgeInsets.symmetric(horizontal: (stacked ? 4 : 16) * size),
      disabledActiveTrackColor: colors.primary.withValues(alpha: .48),
      disabledInactiveTrackColor: colors.onSurfaceVariant.withValues(
        alpha: .16,
      ),
      disabledThumbColor: colors.primary.withValues(alpha: .56),
    );
  }
}

String _clock(int milliseconds) {
  final duration = Duration(milliseconds: milliseconds);
  final minutes = duration.inMinutes;
  final seconds = duration.inSeconds.remainder(60);
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
