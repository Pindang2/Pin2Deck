import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'nano_stream_settings.dart';
import 'nano_web_view.dart';

Future<void> runNanoRenderer(String address) async {
  final uri = Uri.parse(address);
  if (uri.scheme != 'ws' || uri.host != '127.0.0.1') {
    exitCode = 1;
    return;
  }
  _NanoBinding();
  await loadDeckLanguage();
  final socket = await WebSocket.connect(
    uri.toString(),
    compression: CompressionOptions.compressionOff,
  ).timeout(const Duration(seconds: 4));
  socket.pingInterval = const Duration(seconds: 6);
  runApp(_NanoRenderer(socket: socket));
}

// A renderer window has no visible desktop surface. Its dashboard still
// needs Flutter's layout and paint passes to produce each captured frame.
class _NanoBinding extends WidgetsFlutterBinding {
  @override
  void handleAppLifecycleStateChanged(AppLifecycleState state) {
    super.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
}

class _NanoRenderer extends StatefulWidget {
  const _NanoRenderer({required this.socket});

  final WebSocket socket;

  @override
  State<_NanoRenderer> createState() => _NanoRendererState();
}

class _NanoRendererState extends State<_NanoRenderer> {
  static const _maxFrameBytes = 2 * 1024 * 1024;
  static const _fallbackPixels = 480000;
  static const _webViewChannel = MethodChannel('pin2deck/nano-webview');

  final _dashboard = HostConnection(ClientRole.mobile);
  final _messages = StreamController<String>();
  final _boundary = GlobalKey();
  final _clock = Stopwatch()..start();
  late final StreamSubscription<Message> _updates;
  StreamSubscription<Object?>? _socket;
  Timer? _frames;
  Timer? _keyboardNoticeTimer;
  DashboardPalette _palette = DashboardPalette.classic;
  Size? _deviceSize;
  double _density = 1;
  NanoStreamSettings _stream = nanoDefaultStream;
  Uint8List? _previous;
  bool _capturing = false;
  bool _waitingForDelivery = false;
  int _pointer = 1;
  Offset? _touch;

  @override
  void initState() {
    super.initState();
    _webViewChannel.setMethodCallHandler(_receiveWebViewEvent);
    _updates = _dashboard.messages.listen((message) {
      if (message case LayoutSnapshot(:final layout)) {
        setState(() => _palette = DashboardPalette.fromTheme(layout.theme));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _dashboard.attachLocalRenderer(_messages.stream, widget.socket.add);
      _socket = widget.socket.listen(
        _receive,
        onError: (Object _) => exit(1),
        onDone: () => exit(0),
      );
      _scheduleFrames();
    });
  }

  Future<void> _receiveWebViewEvent(MethodCall event) async {
    if (event.method != 'keyboardUnavailable' || !mounted) return;
    _keyboardNoticeTimer?.cancel();
    setState(() {
      _keyboardNoticeTimer = Timer(const Duration(seconds: 2), () {
        setState(() => _keyboardNoticeTimer = null);
      });
    });
  }

  void _scheduleFrames() {
    _frames?.cancel();
    _frames = Timer.periodic(
      Duration(
        microseconds: (Duration.microsecondsPerSecond / _stream.fps).ceil(),
      ),
      (_) => unawaited(_capture()),
    );
  }

  Future<void> _changeLanguage(String language) async {
    await loadDeckLanguage(language);
    if (mounted) setState(() {});
  }

  void _receive(Object? message) {
    if (message is! String) return;
    final json = jsonDecode(message);
    switch (json) {
      case {'feature': 'nano.frameReady'}:
        _waitingForDelivery = false;
      case {'feature': 'nano.stream', 'data': final settings}:
        final updated = nanoStreamSettingsOf(settings);
        if (updated == null || _stream == updated) return;
        final previousFps = _stream.fps;
        setState(() => _stream = updated);
        if (_stream.fps != previousFps) _scheduleFrames();
      case {
        'feature': 'nano.viewport',
        'data': {
          'width': final num width,
          'height': final num height,
          'density': final num density,
        },
      }:
        final language = (json['data'] as Map)['locale'];
        if (language is String && language != deckLanguage) {
          unawaited(_changeLanguage(language));
        }
        final size = Size(width.toDouble(), height.toDouble());
        if (size == _deviceSize && density == _density) return;
        _dispatch('cancel', _touch ?? Offset.zero);
        setState(() {
          _deviceSize = size;
          _density = density.toDouble();
        });
      case {
        'feature': 'nano.touch',
        'data': {
          'phase': final String phase,
          'x': final num x,
          'y': final num y,
        },
      }:
        if (_boundary.currentContext?.findRenderObject()
            case final RenderRepaintBoundary box when box.hasSize) {
          final position = box.localToGlobal(
            Offset(x * box.size.width, y * box.size.height),
          );
          _dispatch(phase, position);
        }
      default:
        _messages.add(message);
    }
  }

  void _dispatch(String phase, Offset position) {
    final previous = _touch;
    if (previous == null && phase != 'down') return;
    if (previous != null && phase == 'down') {
      _dispatch('cancel', previous);
    }
    final time = _clock.elapsed;
    final event = switch (phase) {
      'down' => PointerDownEvent(
        pointer: ++_pointer,
        position: position,
        kind: PointerDeviceKind.touch,
        timeStamp: time,
      ),
      'move' => PointerMoveEvent(
        pointer: _pointer,
        position: position,
        delta: position - previous!,
        kind: PointerDeviceKind.touch,
        buttons: kPrimaryButton,
        timeStamp: time,
      ),
      'up' => PointerUpEvent(
        pointer: _pointer,
        position: position,
        kind: PointerDeviceKind.touch,
        timeStamp: time,
      ),
      'cancel' => PointerCancelEvent(
        pointer: _pointer,
        position: position,
        kind: PointerDeviceKind.touch,
        timeStamp: time,
      ),
      _ => null,
    };
    if (event == null) return;
    _touch = phase == 'down' || phase == 'move' ? position : null;
    GestureBinding.instance.handlePointerEvent(event);
  }

  Future<void> _capture() async {
    if (_capturing || _waitingForDelivery || _deviceSize == null) return;
    _capturing = true;
    try {
      await WidgetsBinding.instance.endOfFrame;
      final viewport = _deviceSize;
      final box = _boundary.currentContext?.findRenderObject();
      if (!mounted ||
          viewport == null ||
          box is! RenderRepaintBoundary ||
          !box.hasSize ||
          box.size.isEmpty) {
        return;
      }
      final settings = _stream;
      final target = nanoFrameSize(viewport, settings.resolutionPercent);
      // toImage rounds the pixel dimensions up. Leave room for floating-point
      // rounding so a full-size frame cannot exceed the Nano decoder's limits.
      final scale =
          math.min(
            target.width / box.size.width,
            target.height / box.size.height,
          ) *
          (1 - 1e-10);
      var frame = await _encodeFrame(box, scale);
      if (!mounted || settings != _stream || viewport != _deviceSize) return;
      if (frame != null && frame.length > _maxFrameBytes) {
        final compactScale = math.sqrt(
          _fallbackPixels / (box.size.width * box.size.height),
        );
        if (compactScale < scale) frame = await _encodeFrame(box, compactScale);
      }
      if (mounted &&
          settings == _stream &&
          viewport == _deviceSize &&
          frame != null &&
          frame.length <= _maxFrameBytes &&
          !listEquals(_previous, frame)) {
        _previous = frame;
        _waitingForDelivery = true;
        widget.socket.add(frame);
      }
    } finally {
      _capturing = false;
    }
  }

  Future<Uint8List?> _encodeFrame(
    RenderRepaintBoundary box,
    double scale,
  ) async {
    final image = await box.toImage(pixelRatio: scale);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes?.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      );
    } finally {
      image.dispose();
    }
  }

  @override
  void dispose() {
    _frames?.cancel();
    _keyboardNoticeTimer?.cancel();
    _webViewChannel.setMethodCallHandler(null);
    unawaited(_socket?.cancel());
    unawaited(_updates.cancel());
    unawaited(_dashboard.dispose());
    unawaited(_messages.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _palette.scheme;
    return MaterialApp(
      locale: deckLocale,
      supportedLocales: deckLocales,
      localizationsDelegates: deckDelegates,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colors,
        fontFamily: AppFonts.family,
        fontFamilyFallback: AppFonts.fallback,
      ),
      home: LayoutBuilder(
        builder: (context, constraints) {
          final size = _deviceSize;
          final factor = size == null
              ? 1.0
              : math.min(
                  1 / _density,
                  math.min(
                    constraints.maxWidth / size.width,
                    constraints.maxHeight / size.height,
                  ),
                );
          return Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: size == null ? constraints.biggest : size * factor,
              child: RepaintBoundary(
                key: _boundary,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    size: size == null ? constraints.biggest : size * factor,
                    devicePixelRatio: _density,
                  ),
                  child: Scaffold(
                    backgroundColor: colors.surface,
                    body: Stack(
                      fit: StackFit.expand,
                      children: [
                        LayoutDashboard(
                          connection: _dashboard,
                          palette: _palette,
                          renderInBackground: true,
                          webViewBuilder: (source) =>
                              NanoWebView(source, fps: _stream.fps),
                        ),
                        if (_keyboardNoticeTimer != null)
                          PositionedDirectional(
                            start: 12,
                            end: 12,
                            bottom: 16,
                            child: IgnorePointer(
                              child: Center(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colors.inverseSurface,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 10,
                                    ),
                                    child: Text(
                                      tr(
                                        'Nano does not support keyboard input.',
                                      ),
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: colors.onInverseSurface,
                                        fontSize: 13,
                                      ),
                                    ),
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
            ),
          );
        },
      ),
    );
  }
}
