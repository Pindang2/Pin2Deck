import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

typedef MetricBinding = ({String feature, String field});

MetricBinding? metricBindingOf(WidgetLayout item) => switch (item) {
  WidgetLayout(type: 'button', :final id) => (feature: 'actions', field: id),
  WidgetLayout(type: DiscordTriggerAction.widgetType) => (
    feature: 'discord',
    field: 'status',
  ),
  WidgetLayout(type: ObsWidget.preview) => (
    feature: ObsWidget.previewFeature,
    field: 'image',
  ),
  WidgetLayout(:final type) when ObsWidget.titles.containsKey(type) => (
    feature: ObsWidget.feature,
    field: 'status',
  ),
  WidgetLayout(
    binding: {'feature': final String feature, 'field': final String field},
  ) =>
    (feature: feature, field: field),
  _ => null,
};

class PanelMetric extends StatelessWidget {
  const PanelMetric({
    super.key,
    required this.type,
    required this.style,
    required this.value,
    required this.total,
    required this.samples,
    required this.color,
    this.trackColor,
    required this.fontSize,
    required this.scale,
  });

  final String type;
  final JsonObject style;
  final Object? value;
  final Object? total;
  final List<double> samples;
  final Color color;
  final Color? trackColor;
  final double fontSize;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final label = style['label'] is String ? style['label'] as String : null;
    final rawMax = style['max'];
    final maximum = rawMax is num && rawMax > 0 && rawMax.isFinite
        ? rawMax.toDouble()
        : 100.0;
    final current = value is num ? (value as num).toDouble() : null;
    final ratio = current == null ? 0.0 : (current / maximum).clamp(0.0, 1.0);
    final text = TextStyle(
      color: color,
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
    );
    return switch (type) {
      'gauge' => Semantics(
        label: label,
        value: current == null
            ? tr('Waiting for data')
            : formatMetricValue(value, 'percent'),
        child: _gauge(ratio),
      ),
      'graph' => RepaintBoundary(
        child: CustomPaint(
          painter: _LineGraph(samples, maximum, color, track, scale),
        ),
      ),
      'diskList' => _DiskList(value, text, scale),
      _ => Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            [
              if (label != null) label,
              formatMetricValue(value, style['format']),
              if (total != null)
                '/ ${formatMetricValue(total, style['format'])}',
            ].join(' '),
            style: text,
          ),
        ),
      ),
    };
  }

  Widget _gauge(double ratio) {
    if (style['shape'] == 'ring') {
      return LayoutBuilder(
        builder: (_, box) {
          final diameter = math.min(box.maxWidth, box.maxHeight);
          final inset = math.min(2 * scale, diameter / 8);
          final stroke = math.min(7 * scale, (diameter - 2 * inset) / 4);
          return Center(
            child: SizedBox.square(
              dimension: diameter,
              child: CircularProgressIndicator(
                value: ratio,
                color: color,
                backgroundColor: track,
                padding: EdgeInsets.all(inset),
                strokeAlign: CircularProgressIndicator.strokeAlignInside,
                strokeWidth: stroke,
              ),
            ),
          );
        },
      );
    }
    return LinearProgressIndicator(
      value: ratio,
      color: color,
      backgroundColor: track,
    );
  }

  Color get track => trackColor ?? color.withValues(alpha: .18);
}

String formatMetricValue(Object? value, Object? format) {
  if (value is! num || !value.isFinite) return '—';
  return switch (format) {
    'percent' => '${value.toStringAsFixed(1)}%',
    'ghz' => '${(value / 1000).toStringAsFixed(2)} GHz',
    'gib' => '${(value / 1073741824).toStringAsFixed(1)} GiB',
    'network' when value >= 125000 =>
      '${(value * 8 / 1000000).toStringAsFixed(1)} Mbps',
    'network' => '${(value * 8 / 1000).toStringAsFixed(0)} Kbps',
    _ => value.toStringAsFixed(1),
  };
}

class _DiskList extends StatelessWidget {
  const _DiskList(this.value, this.text, this.scale);

  final Object? value;
  final TextStyle text;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final data = value;
    final disks = data is List
        ? data.whereType<JsonObject>().toList()
        : const <JsonObject>[];
    if (disks.isEmpty) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text('—', style: text),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: disks.length,
      separatorBuilder: (_, _) => SizedBox(height: 6 * scale),
      itemBuilder: (context, index) {
        final disk = disks[index];
        return Row(
          children: [
            SizedBox(
              width: 54 * scale,
              child: Text('${disk['name']}', style: text),
            ),
            SizedBox(
              width: 100 * scale,
              child: Text(
                formatMetricValue(disk['activePercent'], 'percent'),
                style: text,
              ),
            ),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${formatMetricValue(disk['usedBytes'], 'gib')} / ${formatMetricValue(disk['totalBytes'], 'gib')}',
                  style: text,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LineGraph extends CustomPainter {
  const _LineGraph(
    this.samples,
    this.maximum,
    this.color,
    this.track,
    this.scale,
  );

  final List<double> samples;
  final double maximum;
  final Color color;
  final Color track;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = track
      ..strokeWidth = scale;
    for (final y in [0.0, size.height / 2, size.height]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (samples.isEmpty) return;
    final points = Path();
    final step = size.width / 59;
    for (var index = 0; index < samples.length; index++) {
      final x = size.width - (samples.length - 1 - index) * step;
      final y = size.height * (1 - (samples[index] / maximum).clamp(0.0, 1.0));
      if (index == 0) {
        points.moveTo(x, y);
      } else {
        points.lineTo(x, y);
      }
    }
    final line = Paint()
      ..color = color
      ..strokeWidth = 2 * scale
      ..style = PaintingStyle.stroke;
    canvas.drawPath(points, line);
    if (samples.length == 1) {
      canvas.drawCircle(
        Offset(
          size.width - scale,
          size.height * (1 - (samples.first / maximum).clamp(0.0, 1.0)),
        ),
        scale,
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_LineGraph oldDelegate) =>
      samples != oldDelegate.samples ||
      maximum != oldDelegate.maximum ||
      color != oldDelegate.color ||
      track != oldDelegate.track ||
      scale != oldDelegate.scale;
}
