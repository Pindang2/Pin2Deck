import 'dart:ui';

final class FrameReport {
  FrameReport(List<FrameTiming> frames, this.refreshRate)
    : frameCount = frames.length,
      build = DurationStats(frames.map((frame) => frame.buildDuration)),
      raster = DurationStats(frames.map((frame) => frame.rasterDuration)),
      total = DurationStats(frames.map((frame) => frame.totalSpan)),
      overBudget = frames.where((frame) {
        final budgetMicros = Duration.microsecondsPerSecond / refreshRate;
        return frame.buildDuration.inMicroseconds > budgetMicros ||
            frame.rasterDuration.inMicroseconds > budgetMicros;
      }).length;

  final double refreshRate;
  final int frameCount;
  final DurationStats build;
  final DurationStats raster;
  final DurationStats total;
  final int overBudget;

  Map<String, Object> toJson() => {
    'refreshRateHz': refreshRate,
    'frameCount': frameCount,
    'overBudget': overBudget,
    'build': build.toJson(),
    'raster': raster.toJson(),
    'total': total.toJson(),
  };
}

final class DurationStats {
  DurationStats(Iterable<Duration> samples) {
    final sorted = samples.toList()..sort();
    p95 = sorted[(sorted.length * .95).ceil() - 1];
    max = sorted.last;
  }

  late final Duration p95;
  late final Duration max;

  Map<String, int> toJson() => {
    'p95Microseconds': p95.inMicroseconds,
    'maxMicroseconds': max.inMicroseconds,
  };
}
