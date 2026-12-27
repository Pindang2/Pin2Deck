import 'package:pin2deck_core/pin2deck_core.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

class DashboardWebView extends StatefulWidget {
  DashboardWebView(this.source)
    : super(
        key: ValueKey((
          source.url,
          source.transparent,
          source.zoomPercent,
          source.allowedOrigin,
        )),
      );

  final WebViewSource source;
  Uri get url => source.url;
  bool get transparent => source.transparent;
  int get zoomPercent => source.zoomPercent;

  @override
  State<DashboardWebView> createState() => _DashboardWebViewState();
}

class _DashboardWebViewState extends State<DashboardWebView> {
  static const _androidWebView = MethodChannel('pin2deck/webview');

  WebViewController? _controller;
  late Uri _pageUrl = widget.url;
  Timer? _timeout;
  bool _loading = true;
  String? _failure;

  bool get _active => mounted && _failure == null;

  @override
  void initState() {
    super.initState();
    _startTimeout();
    unawaited(_open());
  }

  void _startTimeout() {
    _timeout = Timer(
      const Duration(seconds: 25),
      () => _fail(tr('The page timed out.')),
    );
  }

  Future<void> _open() async {
    try {
      final controller = WebViewController();
      if (controller.platform case final AndroidWebViewController android) {
        await android.setAllowFileAccess(false);
        await android.setAllowContentAccess(false);
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(
        widget.transparent ? Colors.transparent : Colors.white,
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final url = WebViewSource.parseUrl(request.url);
            if (url != null &&
                (!request.isMainFrame || widget.source.allows(url))) {
              return NavigationDecision.navigate;
            }
            if (request.isMainFrame && (_loading || url != null)) {
              _fail(
                url == null
                    ? tr('This URL cannot be opened in a web view.')
                    : tr('This address is outside the allowed origin.'),
              );
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: _pageStarted,
          onPageFinished: (_) => _pageFinished(),
          onWebResourceError: (error) {
            if (error.isForMainFrame != true) return;
            _fail(
              error.description.contains('ERR_CLEARTEXT_NOT_PERMITTED')
                  ? tr('HTTP is blocked on this phone. Use HTTPS.')
                  : tr('Unable to open this page on this phone.'),
            );
          },
          onHttpError: (error) {
            // The plugin reports subresource responses too. Only replace the
            // view when the failing URL is the document being navigated to.
            if (error.request?.uri.removeFragment() !=
                _pageUrl.removeFragment()) {
              return;
            }
            final code = error.response?.statusCode;
            if (code != null && code >= 400) {
              _fail(tr('Unable to open page (HTTP {p0})', [code]));
            }
          },
        ),
      );
      if (!_active) return;
      setState(() => _controller = controller);
      // The Flutter frame can finish before Android measures the WebView.
      if (controller.platform case final AndroidWebViewController android) {
        await _androidWebView.invokeMethod<void>(
          'awaitLayout',
          android.webViewIdentifier,
        );
      }
      if (_active) await controller.loadRequest(widget.url);
    } catch (_) {
      _fail(tr('Android WebView is unavailable.'));
    }
  }

  void _pageStarted(String url) {
    if (!_active) return;
    _pageUrl = WebViewSource.parseUrl(url) ?? _pageUrl;
    if (_loading) return;
    _startTimeout();
    setState(() => _loading = true);
  }

  void _pageFinished() {
    if (!_active || !_loading) return;
    _timeout?.cancel();
    setState(() => _loading = false);
  }

  Widget _webPage(WebViewController controller) {
    final scale = widget.zoomPercent / 100;
    if (scale == 1) return WebViewWidget(controller: controller);

    // A page can lay out against this larger or smaller viewport from its first
    // render. Fit the entire native view back into the widget's visible bounds.
    final platform = controller.platform;
    return LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.fill,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: constraints.maxWidth / scale,
          height: constraints.maxHeight / scale,
          child: platform is AndroidWebViewController && scale < 1
              ? WebViewWidget.fromPlatformCreationParams(
                  params: AndroidWebViewWidgetCreationParams(
                    controller: platform,
                    // Avoid allocating a Flutter texture at the larger size.
                    displayWithHybridComposition: true,
                  ),
                )
              : WebViewWidget(controller: controller),
        ),
      ),
    );
  }

  void _fail(String message) {
    if (!_active) return;
    _timeout?.cancel();
    setState(() {
      _failure = message;
      _controller = null;
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: widget.transparent
          ? Colors.transparent
          : colors.surfaceContainerHighest,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_controller case final controller?) _webPage(controller),
          if (_failure != null || (_loading && _controller == null))
            Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _failure ?? tr('Loading page…'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            )
          else if (_loading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }
}
