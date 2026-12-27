import 'package:pin2deck_core/pin2deck_core.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

class NanoWebView extends StatefulWidget {
  NanoWebView(this.source, {required this.fps})
    : super(
        key: ValueKey((
          source.url,
          source.transparent,
          source.zoomPercent,
          source.allowedOrigin,
        )),
      );

  final WebViewSource source;
  final int fps;

  @override
  State<NanoWebView> createState() => _NanoWebViewState();
}

class _NanoWebViewState extends State<NanoWebView> {
  static const _channel = MethodChannel('pin2deck/nano-webview');
  static int _nextId = 0;
  final _id = ++_nextId;
  Size? _viewport;
  Size? _nativeSize;
  ui.Image? _image;
  Uint8List? _lastPng;
  Timer? _frames;
  Timer? _loadingTimeout;
  bool _opening = false;
  bool _ready = false;
  bool _capturing = false;
  String? _error;
  int? _pointer;
  Offset _origin = Offset.zero;
  bool _scrolling = false;

  @override
  void didUpdateWidget(NanoWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && oldWidget.fps != widget.fps) _scheduleFrames();
  }

  void _measure(Size size) {
    if (size.isEmpty || !size.isFinite || size == _viewport) return;
    _viewport = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_syncBounds());
    });
  }

  Future<void> _syncBounds() async {
    final viewport = _viewport;
    if (viewport == null || _opening || _error != null) return;
    final scale = math.min(
      1.0,
      math.min(1280 / viewport.width, 960 / viewport.height),
    );
    final width = (viewport.width * scale).round().clamp(1, 1280);
    final height = (viewport.height * scale).round().clamp(1, 960);
    final size = Size(width.toDouble(), height.toDouble());
    if (size == _nativeSize) return;
    final bounds = {'width': width, 'height': height};
    _nativeSize = size;
    if (_ready) {
      await _send('resize', bounds);
      return;
    }

    _opening = true;
    _loadingTimeout = Timer(const Duration(seconds: 25), () {
      _fail(tr('The page timed out.'));
    });
    try {
      await _channel.invokeMethod<void>('open', {
        'id': _id,
        ...bounds,
        'url': widget.source.url.toString(),
        'zoom': widget.source.zoomPercent,
        'transparent': widget.source.transparent,
        'origin': ?widget.source.allowedOrigin,
      });
      if (!mounted || _error != null) return;
      _ready = true;
      _scheduleFrames();
      unawaited(_capture());
    } on Exception {
      _fail(tr('Windows WebView2 could not open the page.'));
    } finally {
      _opening = false;
      if (mounted && viewport != _viewport) unawaited(_syncBounds());
    }
  }

  void _scheduleFrames() {
    _frames?.cancel();
    final rate = math.min(10, widget.fps);
    _frames = Timer.periodic(
      Duration(microseconds: (Duration.microsecondsPerSecond / rate).ceil()),
      (_) => unawaited(_capture()),
    );
  }

  Future<void> _capture() async {
    if (!_ready || _capturing || _error != null) return;
    _capturing = true;
    try {
      final png = await _channel.invokeMethod<Uint8List>('capture', {
        'id': _id,
      });
      if (!mounted ||
          _error != null ||
          png == null ||
          listEquals(_lastPng, png)) {
        return;
      }
      final codec = await ui.instantiateImageCodec(png);
      try {
        final frame = await codec.getNextFrame();
        if (!mounted || _error != null) {
          frame.image.dispose();
          return;
        }
        _loadingTimeout?.cancel();
        final previous = _image;
        setState(() {
          _image = frame.image;
          _lastPng = png;
        });
        previous?.dispose();
      } finally {
        codec.dispose();
      }
    } on PlatformException catch (error) {
      if (error.code == 'navigation-failed') {
        _fail(tr('Windows WebView2 could not open the page.'));
      }
    } on Exception {
      // A capture can fail while the browser is navigating or resizing.
    } finally {
      _capturing = false;
    }
  }

  void _fail(String message) {
    if (!mounted || _error != null) return;
    setState(() => _error = message);
    _close();
  }

  Future<void> _send(
    String method, [
    Map<String, Object> args = const {},
  ]) async {
    try {
      await _channel.invokeMethod<void>(method, {'id': _id, ...args});
    } on Exception {
      // Input or a resize can race a panel change that closes this WebView.
    }
  }

  void _input(String method, Offset position, [Offset? delta]) {
    final viewport = _viewport;
    final size = _nativeSize;
    if (!_ready || viewport == null || size == null) return;
    final sx = size.width / viewport.width;
    final sy = size.height / viewport.height;
    unawaited(
      _send(method, {
        'x': position.dx * sx,
        'y': position.dy * sy,
        if (delta != null) ...{'dx': delta.dx * sx, 'dy': delta.dy * sy},
      }),
    );
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _origin = event.localPosition;
    _scrolling = false;
  }

  void _move(PointerMoveEvent event) {
    if (_pointer != event.pointer) return;
    if (_scrolling) {
      _input('scroll', event.localPosition, event.localDelta);
      return;
    }
    final delta = event.localPosition - _origin;
    if (delta.distance > kTouchSlop) {
      _scrolling = true;
      _input('scroll', _origin, delta);
    }
  }

  void _up(PointerUpEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    final bounds = Offset.zero & (_viewport ?? Size.zero);
    if (!_scrolling && bounds.contains(event.localPosition)) {
      _input('tap', event.localPosition);
    }
  }

  void _close() {
    _frames?.cancel();
    _loadingTimeout?.cancel();
    _ready = false;
    if (_nativeSize != null) unawaited(_send('close'));
  }

  @override
  void dispose() {
    _close();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        _measure(constraints.biggest);
        return ColoredBox(
          color: widget.source.transparent
              ? Colors.transparent
              : colors.surface,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              if (_image != null && _error == null)
                EagerGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      EagerGestureRecognizer
                    >(EagerGestureRecognizer.new, (_) {}),
            },
            child: Listener(
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: (event) {
                if (_pointer == event.pointer) _pointer = null;
              },
              child: _error == null && _image != null
                  ? RawImage(image: _image, fit: BoxFit.fill)
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          _error ?? tr('Loading page…'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}
