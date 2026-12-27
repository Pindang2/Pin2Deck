import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'image_corners.dart';
import 'vector_image.dart';

class ImageUrlSource {
  const ImageUrlSource(this.url, this.refreshSeconds);

  static const urlKey = 'imageUrl';
  static const refreshKey = 'imageRefreshSeconds';
  static const maxRefreshSeconds = 86400;

  final Uri url;
  final int refreshSeconds;

  static Uri? parseUrl(String value) {
    final url = Uri.tryParse(value.trim());
    if (url == null ||
        (url.scheme != 'https' && url.scheme != 'http') ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      return null;
    }
    return url.removeFragment();
  }

  static ImageUrlSource? of(JsonObject style) {
    final value = style[urlKey];
    final url = value is String ? parseUrl(value) : null;
    if (url == null) return null;
    final seconds = style[refreshKey];
    return ImageUrlSource(
      url,
      seconds is int ? seconds.clamp(0, maxRefreshSeconds) : 0,
    );
  }
}

class RemoteLayoutImage extends StatefulWidget {
  const RemoteLayoutImage({
    super.key,
    required this.source,
    required this.active,
    required this.fit,
    this.radius = 0,
    this.alt,
    this.tint,
  });

  final ImageUrlSource source;
  final bool active;
  final BoxFit fit;
  final double radius;
  final String? alt;
  final Color? tint;

  @override
  State<RemoteLayoutImage> createState() => _RemoteLayoutImageState();
}

class _RemoteLayoutImageState extends State<RemoteLayoutImage> {
  static const _timeout = Duration(seconds: 10);
  static const _maxBytes = 8 * 1024 * 1024;
  static const _maxPixels = 24 * 1024 * 1024;

  HttpClient? _request;
  Timer? _refresh;
  ImageProvider? _image;
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_load());
  }

  @override
  void didUpdateWidget(RemoteLayoutImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedUrl = oldWidget.source.url != widget.source.url;
    final changedInterval =
        oldWidget.source.refreshSeconds != widget.source.refreshSeconds;
    if (changedUrl) {
      _discardImage();
      _failed = false;
    }
    if (changedUrl || changedInterval || oldWidget.active != widget.active) {
      _stop();
      if (widget.active) unawaited(_load());
    }
  }

  void _stop() {
    _refresh?.cancel();
    _request?.close(force: true);
    _request = null;
  }

  void _discardImage() {
    if (_image case final image?) unawaited(image.evict());
    _image = null;
    _bytes = null;
  }

  Future<void> _load() async {
    final client = HttpClient()..connectionTimeout = _timeout;
    _request = client;
    bool current() => mounted && identical(_request, client);
    try {
      final result = await _fetch(client, widget.source.url).timeout(_timeout);
      if (!current() || (result != null && listEquals(_bytes, result))) return;

      final vector = result != null && isSvgImage(result);
      final ImageProvider? provider;
      if (vector) {
        await validateSvgImage(result);
        provider = null;
      } else {
        provider = result == null ? null : await _decode(result, current);
      }
      if (!current()) {
        if (provider != null) unawaited(provider.evict());
        return;
      }
      if (provider == null && !vector) {
        setState(() => _failed = true);
      } else {
        _discardImage();
        setState(() {
          _image = provider;
          _bytes = result;
          _failed = false;
        });
      }
    } on Exception {
      if (current()) setState(() => _failed = true);
    } on StateError {
      if (current()) setState(() => _failed = true);
    } finally {
      client.close(force: true);
      if (current()) {
        _request = null;
        final seconds = widget.source.refreshSeconds;
        if (seconds > 0) {
          _refresh = Timer(
            Duration(seconds: seconds),
            () => unawaited(_load()),
          );
        }
      }
    }
  }

  Future<Uint8List?> _fetch(HttpClient client, Uri url) async {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.acceptHeader, 'image/*');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok ||
        response.contentLength > _maxBytes) {
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _maxBytes) return null;
      bytes.add(chunk);
    }
    return bytes.length == 0 ? null : bytes.takeBytes();
  }

  Future<ImageProvider?> _decode(
    Uint8List bytes,
    bool Function() current,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final pixels = descriptor.width * descriptor.height;
      descriptor.dispose();
      if (pixels > _maxPixels || !current()) return null;
    } finally {
      buffer.dispose();
    }
    final provider = ResizeImage(
      MemoryImage(bytes),
      width: 1600,
      height: 1600,
      policy: ResizeImagePolicy.fit,
    );
    var failed = false;
    await precacheImage(provider, context, onError: (_, _) => failed = true);
    return failed ? null : provider;
  }

  @override
  void dispose() {
    _stop();
    _discardImage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_image case final image?) {
      return clipImageCorners(
        widget.fit,
        widget.radius,
        Image(
          image: image,
          fit: widget.fit,
          semanticLabel: widget.alt,
          color: widget.tint,
          colorBlendMode: BlendMode.srcIn,
          gaplessPlayback: true,
        ),
      );
    }
    if (_bytes case final bytes?) {
      return clipImageCorners(
        widget.fit,
        widget.radius,
        svgLayoutImage(
          bytes,
          fit: widget.fit,
          alt: widget.alt,
          tint: widget.tint,
        ),
      );
    }
    if (!_failed) return const SizedBox.shrink();
    return Center(
      child: Icon(
        Icons.broken_image_outlined,
        semanticLabel: tr('Could not load image'),
      ),
    );
  }
}
