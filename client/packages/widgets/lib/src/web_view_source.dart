import 'package:flutter/widgets.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

typedef PanelWebViewBuilder = Widget Function(WebViewSource source);

class WebViewSource {
  const WebViewSource(
    this.url, {
    required this.transparent,
    this.zoomPercent = 100,
    this.allowedOrigin,
  });

  static const urlKey = 'webViewUrl';
  static const transparentKey = 'webViewTransparent';
  static const zoomKey = 'webViewZoomPercent';
  static const originKey = 'webViewAllowedOrigin';
  static const minZoom = 25;
  static const maxZoom = 200;

  final Uri url;
  final bool transparent;
  final int zoomPercent;
  final String? allowedOrigin;

  bool allows(Uri page) =>
      allowedOrigin == null || page.origin == allowedOrigin;

  static String? parseOrigin(String value) {
    final url = parseUrl(value);
    if (url == null ||
        (url.path.isNotEmpty && url.path != '/') ||
        url.hasQuery ||
        url.hasFragment) {
      return null;
    }
    return url.origin;
  }

  static int zoomOf(JsonObject style) {
    final value = style[zoomKey];
    return value is num && value.isFinite
        ? value.clamp(minZoom, maxZoom).round()
        : 100;
  }

  static Uri? parseUrl(String value) {
    final url = Uri.tryParse(value.trim());
    if (url == null ||
        (url.scheme != 'https' && url.scheme != 'http') ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      return null;
    }
    return url;
  }

  static WebViewSource? of(JsonObject style) {
    final value = style[urlKey];
    final url = value is String ? parseUrl(value) : null;
    final origin = style[originKey];
    final allowed = origin is String ? parseOrigin(origin) : null;
    return url == null ||
            (origin != null && (allowed == null || url.origin != allowed))
        ? null
        : WebViewSource(
            url,
            transparent: style[transparentKey] == true,
            zoomPercent: zoomOf(style),
            allowedOrigin: allowed,
          );
  }
}
