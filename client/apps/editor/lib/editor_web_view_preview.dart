import 'package:pin2deck_core/pin2deck_core.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';
import 'package:webview_windows/webview_windows.dart';

class EditorWebViewPreview extends StatefulWidget {
  EditorWebViewPreview(this.source)
    : super(key: ValueKey((source.url, source.transparent)));

  final WebViewSource source;

  @override
  State<EditorWebViewPreview> createState() => _EditorWebViewPreviewState();
}

class _EditorWebViewPreviewState extends State<EditorWebViewPreview> {
  WebviewController? _controller;
  StreamSubscription<LoadingState>? _loadingEvents;
  StreamSubscription<WebErrorStatus>? _errorEvents;
  StreamSubscription<String>? _urlEvents;
  Timer? _timeout;
  bool _loading = true;
  String? _error;

  bool get _active => mounted && _error == null;

  @override
  void initState() {
    super.initState();
    _startTimeout();
    unawaited(_open());
  }

  @override
  void didUpdateWidget(EditorWebViewPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller case final controller?
        when oldWidget.source.zoomPercent != widget.source.zoomPercent) {
      unawaited(_setZoom(controller));
    }
  }

  Future<void> _setZoom(WebviewController controller) async {
    try {
      await controller.setZoomFactor(widget.source.zoomPercent / 100);
    } on Exception {
      // The view can close while a zoom request is pending.
    }
  }

  void _startTimeout() {
    _timeout = Timer(
      const Duration(seconds: 25),
      () => _fail(tr('The page timed out.')),
    );
  }

  Future<void> _open() async {
    try {
      final version = await WebviewController.getWebViewVersion();
      if (!_active) return;
      if (version == null) {
        _fail(tr('Microsoft Edge WebView2 Runtime is required.'));
        return;
      }

      final controller = WebviewController();
      await controller.initialize();
      if (!_active) {
        await _disposeController(controller);
        return;
      }
      _controller = controller;
      await controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await controller.setBackgroundColor(
        widget.source.transparent ? Colors.transparent : Colors.white,
      );
      await controller.setFpsLimit(30);
      await _setZoom(controller);
      if (!_active) return;

      _loadingEvents = controller.loadingState.listen(_loadingChanged);
      _errorEvents = controller.onLoadError.listen((_) {
        _fail(tr('Windows WebView2 could not open the page.'));
      });
      _urlEvents = controller.url.listen((url) {
        if (url != 'about:blank' && WebViewSource.parseUrl(url) == null) {
          _fail(tr('This URL cannot be opened in a web view.'));
        }
      });
      setState(() {});
      // Mount the texture and its permission handler before navigation.
      await WidgetsBinding.instance.endOfFrame;
      if (_active) await controller.loadUrl(widget.source.url.toString());
    } on Exception {
      _fail(tr('Windows WebView2 is unavailable.'));
    }
  }

  void _loadingChanged(LoadingState state) {
    if (!_active) return;
    if (state == LoadingState.loading && !_loading) {
      _startTimeout();
      setState(() => _loading = true);
    } else if (state == LoadingState.navigationCompleted && _loading) {
      _timeout?.cancel();
      setState(() => _loading = false);
    }
  }

  void _fail(String error) {
    if (!_active) return;
    setState(() => _error = error);
    _close();
  }

  Future<void> _disposeController(WebviewController controller) async {
    try {
      await controller.dispose();
    } on Exception {
      // The native plugin also closes its controllers when the window exits.
    }
  }

  void _close() {
    _timeout?.cancel();
    unawaited(_loadingEvents?.cancel());
    unawaited(_errorEvents?.cancel());
    unawaited(_urlEvents?.cancel());
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(_disposeController(controller));
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: widget.source.transparent ? Colors.transparent : colors.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_controller case final controller?)
            Webview(
              controller,
              scaleFactor: MediaQuery.devicePixelRatioOf(context),
              permissionRequested: (_, _, _) => WebviewPermissionDecision.deny,
            ),
          if (_error != null || _controller == null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _error ?? tr('Loading page…'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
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
