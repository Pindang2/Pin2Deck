import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'dashboard_palette.dart';
import 'layout_assets.dart';
import 'panel_canvas.dart';
import 'panel_viewport.dart';
import 'web_view_source.dart';

typedef _Viewport = ({
  int width,
  int height,
  double devicePixelRatio,
  double textScale,
  double panelZoom,
});

class LayoutDashboard extends StatefulWidget {
  const LayoutDashboard({
    super.key,
    required this.connection,
    this.headerBuilder,
    this.waiting,
    this.palette,
    this.webViewBuilder,
    this.panelZoom = 1,
    this.panOnly = false,
    this.renderInBackground = false,
  });

  final HostConnection connection;
  final Widget Function(
    BuildContext context,
    List<Panel> panels,
    int selectedPage,
    ValueChanged<int> selectPage,
    String Function(String) profileText,
  )?
  headerBuilder;
  final Widget? waiting;
  final DashboardPalette? palette;
  final PanelWebViewBuilder? webViewBuilder;
  final double panelZoom;
  final bool panOnly;
  final bool renderInBackground;

  @override
  State<LayoutDashboard> createState() => _LayoutDashboardState();
}

class _LayoutDashboardState extends State<LayoutDashboard>
    with WidgetsBindingObserver {
  final _pages = PageController(keepPage: false);
  late final _assets = LayoutAssets(widget.connection);
  late final StreamSubscription<Message> _messages;
  late final StreamSubscription<HostConnectionStatus> _status;
  Layout? _layout;
  String? _profileTag;
  Map<String, String>? _profileMessages;

  String _profileText(String key) {
    final messages = _profileMessages;
    return messages == null ? tr(key) : messages[key] ?? key;
  }

  // Keep host-defined labels separate from the device's own menu locale.
  Future<void> _loadProfileLanguage(String tag) async {
    if (_profileTag == tag || !deckLanguageTags.contains(tag)) return;
    _profileTag = tag;
    Map<String, String> messages = const {};
    if (tag != 'en') {
      try {
        final source = await rootBundle.loadString(
          'packages/pin2deck_widgets/assets/l10n/$tag.json',
        );
        messages = Map<String, String>.from(jsonDecode(source) as Map);
      } on Exception catch (error) {
        debugPrint('Pin2Deck profile language $tag unavailable: $error');
      }
    }
    if (mounted && tag == _profileTag) {
      setState(() => _profileMessages = messages);
    }
  }

  int _page = 0;
  bool _foreground = true;
  _Viewport? _viewport;
  _Viewport? _reportedViewport;
  bool _viewportCallbackPending = false;
  Set<String> _features = const {};
  final _states = <String, JsonObject>{};
  final _history = <MetricBinding, List<double>>{};

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground =
        widget.renderInBackground ||
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _messages = widget.connection.messages.listen((message) {
      if (message case AssetData asset) _assets.receive(asset);
      if (message case LayoutSnapshot(:final layout)) {
        setState(() {
          _layout = layout;
          _states.remove(PanelCanvas.widgetOverridesFeature);
          if (layout.panels.isEmpty) {
            _page = 0;
          } else if (_page >= layout.panels.length) {
            _page = layout.panels.length - 1;
          }
          _updateSubscriptions();
        });
      }
      if (message case StateUpdate(:final feature, :final changes)) {
        if ((feature, changes['tag']) case (
          'profile.language',
          final String tag,
        )) {
          unawaited(_loadProfileLanguage(tag));
        }
        if (_features.contains(feature)) {
          _applyState(feature, changes);
        }
        if ((feature == ObsWidget.resultFeature &&
                _features.contains(ObsWidget.feature)) ||
            (feature == 'actions' &&
                widget.connection.role == ClientRole.mobile)) {
          final error = changes.values
              .whereType<JsonObject>()
              .map((item) => item['error'])
              .whereType<String>()
              .firstOrNull;
          if (error != null) {
            ScaffoldMessenger.maybeOf(
              context,
            )?.showSnackBar(SnackBar(content: Text(localizedHostError(error))));
          }
        }
      }
    });
    _status = widget.connection.changes.listen((status) {
      if (status == HostConnectionStatus.connected) {
        _profileTag = null;
        _profileMessages = null;
        _reportViewport();
      } else {
        _reportedViewport = null;
        _assets.disconnect();
        if (_states.isNotEmpty) setState(_states.clear);
      }
    });
  }

  void _measureViewport(BuildContext context, BoxConstraints constraints) {
    if (widget.connection.role != ClientRole.mobile ||
        !_foreground ||
        !constraints.hasBoundedWidth ||
        !constraints.hasBoundedHeight ||
        MediaQuery.viewInsetsOf(context) != EdgeInsets.zero) {
      return;
    }
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final size = (
      width: (constraints.maxWidth * ratio).round(),
      height: (constraints.maxHeight * ratio).round(),
      devicePixelRatio: ratio,
      textScale: MediaQuery.textScalerOf(context).scale(16) / 16,
      panelZoom: widget.panelZoom,
    );
    if (size.width <= 0 || size.height <= 0 || size == _viewport) return;
    _viewport = size;
    if (_viewportCallbackPending) return;
    _viewportCallbackPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportCallbackPending = false;
      if (mounted) _reportViewport();
    });
  }

  void _reportViewport() {
    final size = _viewport;
    if (!_foreground || size == null || size == _reportedViewport) return;
    if (widget.connection.send(
      Command(
        name: 'device.viewport',
        args: {
          'width': size.width,
          'height': size.height,
          'devicePixelRatio': size.devicePixelRatio,
          'textScale': size.textScale,
          'panelZoom': size.panelZoom,
        },
      ),
    )) {
      _reportedViewport = size;
    }
  }

  Panel? get _visiblePanel {
    final layout = _layout;
    if (layout == null || _page >= layout.panels.length) return null;
    return layout.panels[_page];
  }

  void _updateSubscriptions() {
    final visible = _foreground && widget.connection.role == ClientRole.mobile
        ? _visiblePanel
        : null;
    _features = {
      if (widget.connection.role == ClientRole.mobile) ...{
        PanelCanvas.widgetOverridesFeature,
        'actions',
      },
      if (visible != null)
        for (final item in visible.widgets)
          if (metricBindingOf(item) case (feature: final feature, field: _))
            if (feature != ObsWidget.previewFeature || !item.layer.hidden)
              feature,
    };
    _states.removeWhere((feature, _) => !_features.contains(feature));
    final graphs = _graphBindings(visible).toSet();
    _history.removeWhere((binding, _) => !graphs.contains(binding));
    if (widget.connection.role == ClientRole.mobile) {
      widget.connection.subscribeTo(_features);
    }
  }

  Iterable<MetricBinding> _graphBindings(Panel? panel) sync* {
    if (panel == null) return;
    for (final item in panel.widgets) {
      if (item.type != 'graph') continue;
      if (metricBindingOf(item) case final binding?) yield binding;
    }
  }

  void _applyState(String feature, JsonObject changes) {
    setState(() {
      final values = _states.putIfAbsent(feature, () => {});
      values.addAll(changes);
      if (feature == PanelCanvas.widgetOverridesFeature) {
        values.removeWhere((_, value) => value == null);
      }
      for (final binding in _graphBindings(_visiblePanel).toSet()) {
        if (binding.feature != feature || values[binding.field] is! num)
          continue;
        final samples = _history[binding] ?? const [];
        _history[binding] = [
          ...samples.skip(samples.length == 60 ? 1 : 0),
          (values[binding.field] as num).toDouble(),
        ];
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.renderInBackground) return;
    final active = state == AppLifecycleState.resumed;
    if (active != _foreground) {
      setState(() {
        _foreground = active;
        _updateSubscriptions();
      });
      if (active) _reportViewport();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.connection.role == ClientRole.mobile) {
      widget.connection.subscribeTo(const {});
    }
    unawaited(_messages.cancel());
    unawaited(_status.cancel());
    _assets.disconnect();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layout;
    final panels = layout?.panels ?? const <Panel>[];
    final header = widget.headerBuilder;
    return Column(
      children: [
        if (header != null)
          header(context, panels, _page, _pages.jumpToPage, _profileText)
        else if (panels.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var page = 0; page < panels.length; page++)
                  TextButton(
                    onPressed: _page == page
                        ? null
                        : () => _pages.jumpToPage(page),
                    child: Text(panels[page].titleFor(_profileText)),
                  ),
              ],
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _measureViewport(context, constraints);
              return layout == null
                  ? widget.waiting ??
                        Center(child: Text(tr('Waiting for host layout')))
                  : panels.isEmpty
                  ? Center(child: Text(tr('No panels to display.')))
                  : PageView.builder(
                      controller: _pages,
                      physics: widget.panelZoom > 1
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      itemCount: panels.length,
                      onPageChanged: (page) => setState(() {
                        _page = page;
                        _updateSubscriptions();
                      }),
                      itemBuilder: (context, page) {
                        final panel = panels[page];
                        final canvas = PanelCanvas(
                          canvas: layout.canvas,
                          panel: panel,
                          profileText: _profileText,
                          palette: widget.palette,
                          audioDevices: layout.audioDevices,
                          remoteImagesActive: page == _page && _foreground,
                          webViewBuilder: page == _page && _foreground
                              ? widget.webViewBuilder
                              : null,
                          loadImage: _assets.load,
                          loadTransientImage: _assets.loadTransient,
                          states: _states,
                          history: _history,
                          sendCommand:
                              widget.connection.role == ClientRole.mobile
                              ? widget.connection.send
                              : null,
                        );
                        return PanelViewport(
                          key: ObjectKey(panel),
                          canvasSize: Size(
                            layout.canvas.width.toDouble(),
                            layout.canvas.height.toDouble(),
                          ),
                          zoom: widget.panelZoom,
                          panOnly: widget.panOnly,
                          child: canvas,
                        );
                      },
                    );
            },
          ),
        ),
      ],
    );
  }
}
