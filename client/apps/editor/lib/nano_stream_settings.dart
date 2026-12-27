import 'dart:math' as math;
import 'dart:ui';

typedef NanoStreamSettings = ({int resolutionPercent, int fps});

const nanoMinResolution = 25;
const nanoMaxResolution = 100;
const nanoResolutionStep = 5;
const nanoMinFps = 1;
const nanoMaxFps = 20;
const nanoDefaultStream = (resolutionPercent: 75, fps: 8);

extension NanoStreamJson on NanoStreamSettings {
  Map<String, int> toJson() => {
    'resolutionPercent': resolutionPercent,
    'fps': fps,
  };
}

NanoStreamSettings? nanoStreamSettingsOf(Object? value) {
  if (value
      case {'resolutionPercent': final int resolution, 'fps': final int fps}
      when resolution >= nanoMinResolution &&
          resolution <= nanoMaxResolution &&
          resolution % nanoResolutionStep == 0 &&
          fps >= nanoMinFps &&
          fps <= nanoMaxFps) {
    return (resolutionPercent: resolution, fps: fps);
  }
  return null;
}

// Nano decoders accept PNGs up to these dimensions, including existing APKs.
Size nanoFrameSize(Size viewport, int resolutionPercent) {
  final scale = math.min(
    resolutionPercent / 100,
    math.min(1280 / viewport.width, 960 / viewport.height),
  );
  return viewport * scale;
}
