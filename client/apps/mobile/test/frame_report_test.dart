import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_mobile/src/performance/frame_report.dart';

void main() {
  test('빌드와 래스터가 모두 늦은 프레임을 한 번만 센다', () {
    final frames = [
      for (var index = 1; index <= 19; index++)
        _frame(buildMicroseconds: index * 500, rasterMicroseconds: 10000),
      _frame(buildMicroseconds: 17000, rasterMicroseconds: 20000),
    ];
    final report = FrameReport(frames, 60);

    expect(report.frameCount, 20);
    expect(report.build.p95, const Duration(microseconds: 9500));
    expect(report.raster.max, const Duration(milliseconds: 20));
    expect(report.total.max, const Duration(milliseconds: 37));
    expect(report.overBudget, 1);
  });
}

FrameTiming _frame({
  required int buildMicroseconds,
  required int rasterMicroseconds,
}) => FrameTiming(
  vsyncStart: 0,
  buildStart: 0,
  buildFinish: buildMicroseconds,
  rasterStart: buildMicroseconds,
  rasterFinish: buildMicroseconds + rasterMicroseconds,
  rasterFinishWallTime: 0,
);
