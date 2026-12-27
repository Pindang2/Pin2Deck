import 'package:pin2deck_core/pin2deck_core.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'dashboard_palette.dart';

enum VolumeListView {
  list('List', 'list'),
  expanded('Expanded list', 'vertical'),
  vertical('Vertical list', 'verticalFaders'),
  grid('Grid', 'grid');

  const VolumeListView(this._label, this.storageKey);
  final String _label;
  String get label => tr(_label);
  final String storageKey;

  bool get allowsName => this != vertical;

  static final _views = {for (final view in values) view.storageKey: view};
  static VolumeListView fromStorage(Object? value) => _views[value] ?? list;
}

class PanelVolumeSlider extends StatelessWidget {
  const PanelVolumeSlider({
    super.key,
    required this.value,
    required this.label,
    required this.scale,
    required this.onChanged,
    required this.onChangeEnd,
    this.maximum = 1,
    this.percentFactor = 100,
    this.valueWidth,
    this.showValue = true,
    this.showTrack = true,
    this.vertical = false,
  });

  final double? value;
  final String label;
  final double scale;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double maximum;
  final double percentFactor;
  final double? valueWidth;
  final bool showValue;
  final bool showTrack;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final colors = PanelControlColors.of(context);
    String percent(double level) => '${(level * percentFactor).round()}%';
    final text = Text(
      value == null ? '—' : percent(value!),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: vertical ? TextAlign.center : TextAlign.right,
      style: TextStyle(color: colors.onSurface, fontSize: 21 * scale),
    );
    if (!showTrack) {
      if (!showValue) return const SizedBox.shrink();
      return Align(
        alignment: vertical ? Alignment.topCenter : Alignment.centerRight,
        child: FittedBox(fit: BoxFit.scaleDown, child: text),
      );
    }
    final slider = Semantics(
      label: label,
      child: Slider(
        value: value ?? 0,
        max: maximum,
        semanticFormatterCallback: percent,
        activeColor: colors.primary,
        inactiveColor: colors.primary.withValues(alpha: .18),
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    );
    if (vertical) {
      return LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: RotatedBox(
                quarterTurns: 3,
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: slider,
                ),
              ),
            ),
            if (showValue)
              SizedBox(
                height: math.min(30 * scale, constraints.maxHeight / 3),
                child: FittedBox(fit: BoxFit.scaleDown, child: text),
              ),
          ],
        ),
      );
    }
    return Row(
      children: [
        Expanded(child: slider),
        if (showValue)
          SizedBox(
            width: valueWidth ?? 55 * scale,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: text,
            ),
          ),
      ],
    );
  }
}
