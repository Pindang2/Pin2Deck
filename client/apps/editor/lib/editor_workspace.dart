import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'action_settings.dart';
import 'archive_action_review.dart';
import 'canvas_size_dialog.dart';
import 'editor_archive.dart';
import 'editor_audio_devices.dart';
import 'editor_colors.dart';
import 'editor_geometry.dart';
import 'editor_image_source.dart';
import 'editor_inspector.dart';
import 'editor_layers.dart';
import 'editor_macro.dart';
import 'editor_presets.dart';
import 'editor_preview.dart';
import 'editor_profiles.dart';
import 'editor_rpc.dart';
import 'editor_stage.dart';
import 'editor_templates.dart';
import 'editor_web_view_preview.dart';
import 'obs_settings.dart';

part 'editor_workspace_view.dart';
part 'editor_workspace_archives.dart';
part 'editor_workspace_help.dart';
part 'editor_workspace_images.dart';
part 'editor_workspace_menus.dart';
part 'editor_workspace_presets.dart';
part 'editor_workspace_profiles.dart';
part 'editor_workspace_shortcuts.dart';

class EditorWorkspace extends StatefulWidget {
  const EditorWorkspace({
    super.key,
    required this.rpc,
    this.onDevices,
    this.onSettings,
    this.onAppearance,
    this.onLanguage,
  });

  final EditorRpc rpc;
  final VoidCallback? onDevices;
  final VoidCallback? onSettings;
  final VoidCallback? onAppearance;
  final VoidCallback? onLanguage;

  @override
  State<EditorWorkspace> createState() => _EditorWorkspaceState();
}

enum _Align { left, centerX, right, top, centerY, bottom }

enum _WorkspaceMenu {
  language,
  appearance,
  theme,
  audioDevices,
  exportBackup,
  importBackup,
  discord,
  obs,
  revert,
  about,
  shortcuts,
}

bool _equalJson(Object? a, Object? b) => switch ((a, b)) {
  (final Map<String, Object?> a, final Map<String, Object?> b) =>
    a.length == b.length &&
        a.entries.every(
          (entry) =>
              b.containsKey(entry.key) && _equalJson(entry.value, b[entry.key]),
        ),
  (final List<Object?> a, final List<Object?> b) =>
    a.length == b.length &&
        Iterable<int>.generate(a.length).every((i) => _equalJson(a[i], b[i])),
  _ => a == b,
};

class _EditorWorkspaceState extends State<EditorWorkspace> {
  HostConnection get _connection => widget.rpc.connection;
  late final _assets = LayoutAssets(_connection);
  late final _archiveTransfer = EditorArchiveTransfer(widget.rpc, _assets.load);
  late final StreamSubscription<Message> _messages;
  late final StreamSubscription<HostConnectionStatus> _connectionEvents;
  final _states = <String, JsonObject>{};
  ValueNotifier<JsonObject?>? _audioDeviceCatalog;
  final _history = <MetricBinding, List<double>>{};
  Set<String> _features = const {};
  Layout? _draft;
  Layout? _saved;
  Layout? _landscapeTemplates;
  Layout? _portraitTemplates;
  Layout? get _templates {
    final canvas = _draft?.canvas;
    return canvas != null && canvas.height > canvas.width
        ? _portraitTemplates ?? _landscapeTemplates
        : _landscapeTemplates;
  }

  EditorProfiles? _profiles;
  bool _changingProfile = false;
  bool _expectSwitch = false;
  bool get _staleProfile => _profiles?.active != widget.rpc.profileId;
  LayoutTheme? _paletteTheme;
  DashboardPalette _palette = DashboardPalette.classic;
  int _panel = 0;
  Set<String> _selection = const {};
  int _selectionVersion = 0;
  int _nextId = 0;
  bool _dirty = false;
  bool _saving = false;
  bool _archiving = false;
  bool _copyingActions = false;
  Future<void> _lastFileDrop = Future<void>.value();
  Future<int?>? _clipboardSequenceAtCopy;
  final _workspaceFocus = FocusNode(debugLabel: 'Editor workspace');
  final _stageKey = GlobalKey<EditorStageState>();
  final _layerMenuKey = GlobalKey();
  final _layerMenuController = MenuController();
  Offset? _canvasMenuPosition;
  ({
    String panelId,
    CanvasSize canvas,
    List<WidgetLayout> items,
    Layout? cutDraft,
  })?
  _clipboard;
  bool _snapToGrid = true;
  bool _snapToAlignment = true;
  bool _showGrid = true;
  int _gridSpacing = 8;
  bool _addingWidgets = false;
  String _layerSearch = '';
  final _layerSearchField = TextEditingController();
  final _expandedLayerGroups = <String>{};
  final _collapsedLayerSearchGroups = <String>{};
  final _widgetSearchField = TextEditingController();
  final _undoSteps = <Layout>[];
  final _redoSteps = <Layout>[];
  ({String id, Layout? draft})? _radiusDrag;
  ({PhysicalKeyboardKey key, Layout? draft, Set<String> selection})? _nudgeRun;
  ({Map<String, JsonObject> states, Map<MetricBinding, List<double>> history})?
  _frozenPreview;
  ({String panelId, String widgetId, Uri url})? _webViewPreview;
  Size? _previewSize;
  List<PreviewDisplay> _displays = const [];
  ({Map<String, WidgetLayout> items, Rect bounds, Size minimumSize})?
  _dragStart;
  Offset _dragOffset = Offset.zero;
  Rect? _dragApplied;
  bool _dragRecorded = false;
  AlignmentGuides _guides = (x: null, y: null);

  Panel? get _active => _draft != null && _panel < _draft!.panels.length
      ? _draft!.panels[_panel]
      : null;
  Size get _phoneSize {
    final canvas = _draft?.canvas;
    return _previewSize ??
        Size(
          canvas?.width.toDouble() ?? 1280,
          canvas?.height.toDouble() ?? 720,
        );
  }

  List<WidgetLayout> get _items => _active?.widgets ?? const [];
  bool get _busy =>
      _saving || _copyingActions || _archiving || _changingProfile;
  bool get _canArchive =>
      !_busy &&
      !_staleProfile &&
      _draft != null &&
      _connection.status == HostConnectionStatus.connected;
  bool get _canSave => _dirty && _canArchive;
  bool get _canRevert => !_busy && _dirty && _saved != null;
  DashboardPalette get _dashboardPalette {
    final theme = _draft?.theme;
    if (_paletteTheme != theme) {
      _palette = DashboardPalette.fromTheme(theme);
      _paletteTheme = theme;
    }
    return _palette;
  }

  List<WidgetLayout> get _movable => movableLayers(_items, _selection);
  WidgetLayout? get _selected =>
      _selection.length == 1 ? _movable.singleOrNull : null;

  @override
  void initState() {
    super.initState();
    _editorWindow.setMethodCallHandler(_receiveFileDrop);
    _messages = _connection.messages.listen(_receive);
    _connectionEvents = _connection.changes.listen((status) {
      setState(() {
        if (status != HostConnectionStatus.connected) {
          _expectSwitch = false;
          _displays = const [];
          _assets.disconnect();
          _states.clear();
          _history.clear();
        }
      });
      if (status != HostConnectionStatus.connected) {
        _audioDeviceCatalog?.value = null;
      }
      if (status == HostConnectionStatus.connected) unawaited(_loadTemplates());
    });
    _subscribe();
    if (_connection.status == HostConnectionStatus.connected) {
      unawaited(_loadTemplates());
    }
  }

  Future<void> _loadTemplates() async {
    try {
      final response = await widget.rpc.request('editor.layout.templates');
      if (!mounted) return;
      if (response['layout'] case final JsonObject layout) {
        final landscape = Layout.fromJson(layout).splitDiscordWidgets();
        final portrait = response['portraitLayout'];
        setState(() {
          _landscapeTemplates = landscape;
          _portraitTemplates = portrait is JsonObject
              ? Layout.fromJson(portrait).splitDiscordWidgets()
              : null;
        });
      }
    } on Exception {
      // The draft remains available while the host reconnects.
    }
  }

  void _receive(Message message) {
    if (EditorProfiles.fromMessage(message) case final profiles?) {
      setState(() => _receiveProfiles(profiles));
      return;
    }
    switch (message) {
      case AssetData asset:
        _assets.receive(asset);
      case LayoutSnapshot(:final layout):
        setState(() {
          if (!_dirty &&
              !_saving &&
              !identical(_saved, layout) &&
              _saved != null &&
              !_equalJson(_saved!.toJson(), layout.toJson())) {
            _undoSteps.clear();
            _redoSteps.clear();
          }
          _saved = layout;
          if (!_dirty) _replaceDraft(layout);
        });
      case StateUpdate(
        feature: 'editor.viewports',
        changes: {'displays': final List<Object?> displays},
      ):
        setState(() => _displays = PreviewDisplay.parse(displays));
      case StateUpdate(:final feature, :final changes)
          when _features.contains(feature) && feature != 'discord.settings':
        setState(() {
          final values = _states.putIfAbsent(feature, () => {});
          values.addAll(changes);
          for (final item in _active?.widgets ?? <WidgetLayout>[]) {
            if (item.type != 'graph') continue;
            if (metricBindingOf(item) case final binding?
                when binding.feature == feature) {
              if (changes[binding.field] case final num value) {
                final series = _history.putIfAbsent(binding, () => []);
                if (series.length >= 60) series.removeAt(0);
                series.add(value.toDouble());
              }
            }
          }
        });
        if (feature == 'audio' &&
            (changes.containsKey('outputs') || changes.containsKey('inputs'))) {
          _audioDeviceCatalog?.value = _audioCatalogSnapshot();
        }
      default:
        break;
    }
  }

  void _subscribe() {
    _features = {
      'discord.settings',
      if (_audioDeviceCatalog != null) 'audio',
      for (final item in _active?.widgets ?? <WidgetLayout>[])
        if (metricBindingOf(item) case (feature: final feature, field: _)
            when feature != 'actions' &&
                (feature != ObsWidget.previewFeature ||
                    (_frozenPreview == null && !item.layer.hidden)))
          feature,
    };
    _states.removeWhere((feature, _) => !_features.contains(feature));
    _history.removeWhere((binding, _) => !_features.contains(binding.feature));
    _connection.subscribeTo(_features);
  }

  JsonObject? _audioCatalogSnapshot() {
    final audio = _states['audio'];
    return audio == null
        ? null
        : {'inputs': audio['inputs'], 'outputs': audio['outputs']};
  }

  Future<void> _editAudioDevices({
    AudioDeviceKind kind = AudioDeviceKind.output,
  }) async {
    final draft = _draft;
    if (_busy || draft == null || _audioDeviceCatalog != null) return;
    final catalog = ValueNotifier<JsonObject?>(_audioCatalogSnapshot());
    _audioDeviceCatalog = catalog;
    _subscribe();
    try {
      final mixers = audioMixers(draft);
      final panelId = _active?.id;
      final selected = _selected;
      final mixer =
          panelId != null && selected != null && selected.type == 'audioMixer'
          ? (panelId: panelId, widgetId: selected.id)
          : mixers
                .where((mixer) => mixer.id.panelId == panelId)
                .firstOrNull
                ?.id;
      final edited = await showDialog<AudioDeviceEdits>(
        context: context,
        builder: (_) => EditorAudioDevicesDialog(
          initial: draft.audioDevices,
          catalog: catalog,
          initialKind: kind,
          mixers: mixers,
          initialMixer: mixer,
        ),
      );
      final current = _draft;
      if (!mounted ||
          edited == null ||
          current == null ||
          (edited.hidden.isEmpty &&
              _equalJson(
                edited.devices.toJson(),
                current.audioDevices.toJson(),
              ))) {
        return;
      }
      setState(() {
        _rememberDraft();
        _draft = applyAudioDeviceEdits(current, edited);
        _dirty = true;
      });
    } finally {
      _audioDeviceCatalog = null;
      catalog.dispose();
      if (mounted) _subscribe();
    }
  }

  void _replaceDraft(Layout layout) {
    final oldPanel = _active?.id;
    _draft = layout;
    final index = layout.panels.indexWhere((item) => item.id == oldPanel);
    _panel = index < 0 ? 0 : index;
    _validateWebViewPreview();
    _selection = {
      if (index >= 0)
        for (final item in _items)
          if (_selection.contains(item.id)) item.id,
    };
    if (oldPanel != _active?.id) _clearLayerSearch();
    _dragStart = null;
    _guides = (x: null, y: null);
    _selectionVersion++;
    _subscribe();
  }

  void _changePanels(
    List<Panel> panels, {
    int? panel,
    Set<String>? selection,
    bool refreshBindings = true,
    bool record = true,
  }) {
    setState(() {
      final activeId = _active?.id;
      if (record) _rememberDraft();
      _draft = Layout(
        canvas: _draft!.canvas,
        panels: panels,
        theme: _draft!.theme,
        audioDevices: _draft!.audioDevices,
      );
      _panel = panel ?? _panel;
      _validateWebViewPreview();
      if (activeId != _active?.id) _clearLayerSearch();
      if (selection != null) _setSelection(selection);
      _dirty = true;
      if (refreshBindings) _subscribe();
    });
  }

  void _rememberDraft() {
    _undoSteps.add(_draft!);
    if (_undoSteps.length > 60) _undoSteps.removeAt(0);
    _redoSteps.clear();
  }

  void _stepHistory({required bool redo}) {
    final from = redo ? _redoSteps : _undoSteps;
    final to = redo ? _undoSteps : _redoSteps;
    if (from.isEmpty || _busy) return;
    setState(() {
      to.add(_draft!);
      final layout = from.removeLast();
      _dirty =
          _saved == null ||
          (!identical(layout, _saved) &&
              !_equalJson(layout.toJson(), _saved!.toJson()));
      _replaceDraft(layout);
    });
  }

  void _selectPanel(int index) => setState(() {
    _workspaceFocus.requestFocus();
    if (_panel != index) _webViewPreview = null;
    _panel = index;
    _clearLayerSearch();
    _selection = const {};
    _dragStart = null;
    _guides = (x: null, y: null);
    _selectionVersion++;
    _subscribe();
  });

  void _clearLayerSearch() {
    _layerSearch = '';
    _layerSearchField.clear();
    _expandedLayerGroups.clear();
    _collapsedLayerSearchGroups.clear();
  }

  void _updateView(VoidCallback update) => setState(update);

  void _toggleLivePreview(bool live) => setState(() {
    if (!live) _webViewPreview = null;
    _frozenPreview = live
        ? null
        : (
            states: {
              for (final entry in _states.entries) entry.key: {...entry.value},
            },
            history: {
              for (final entry in _history.entries) entry.key: [...entry.value],
            },
          );
    _subscribe();
  });

  void _validateWebViewPreview() {
    final preview = _webViewPreview;
    if (preview == null) return;
    final panel = _active;
    final item = panel?.widgets
        .where((item) => item.id == preview.widgetId)
        .firstOrNull;
    if (panel?.id != preview.panelId ||
        item == null ||
        item.type != 'webView' ||
        item.layer.hidden ||
        item.style.containsKey(WebViewSource.originKey) ||
        WebViewSource.of(item.style)?.url != preview.url) {
      _webViewPreview = null;
    }
  }

  void _toggleWebViewPreview(WidgetLayout item) {
    final panel = _active;
    if (_frozenPreview != null || panel == null || item.layer.hidden) return;
    final source = WebViewSource.of(item.style);
    if (source == null || source.allowedOrigin != null) return;
    setState(() {
      _webViewPreview = _webViewPreview?.widgetId == item.id
          ? null
          : (panelId: panel.id, widgetId: item.id, url: source.url);
    });
  }

  void _setSelection(Set<String> ids) {
    if (setEquals(ids, _selection)) return;
    _selection = ids;
    _selectionVersion++;
  }

  void _selectWidget(String? id, {bool groupHeader = false}) => setState(() {
    _workspaceFocus.requestFocus();
    if (id == null) {
      _setSelection(const {});
      return;
    }
    final keyboard = HardwareKeyboard.instance;
    _setSelection(
      selectLayer(
        _items,
        _selection,
        id,
        toggle: keyboard.isControlPressed || keyboard.isShiftPressed,
        individual:
            keyboard.isControlPressed &&
            !keyboard.isShiftPressed &&
            !groupHeader,
      ),
    );
  });

  void _selectArea(Rect area, bool extend) {
    _workspaceFocus.requestFocus();
    final ids = expandGroupSelection(_items, {
      for (final item in _items)
        if (!item.layer.hidden &&
            !item.layer.locked &&
            _inside(widgetRect(item.bounds), area))
          item.id,
    });
    setState(() => _setSelection(extend ? {..._selection, ...ids} : ids));
  }

  bool _inside(Rect item, Rect area) =>
      item.left >= area.left &&
      item.top >= area.top &&
      item.right <= area.right &&
      item.bottom <= area.bottom;

  String _newId(String kind) =>
      '$kind-${DateTime.now().microsecondsSinceEpoch}-${_nextId++}';

  void _copySelection({bool cut = false}) {
    final panel = _active;
    if (_busy || panel == null || _selection.isEmpty) return;
    final items = cut
        ? _movable
        : panel.widgets.where((item) => _selection.contains(item.id)).toList();
    if (items.isEmpty) return;
    _clipboardSequenceAtCopy = _readClipboardSequence();
    if (cut) _deleteSelected();
    setState(
      () => _clipboard = (
        panelId: panel.id,
        canvas: _draft!.canvas,
        items: items,
        cutDraft: cut ? _draft : null,
      ),
    );
    _notice(
      cut
          ? tr('Widgets cut  ·  {p0}', [items.length])
          : tr('Widgets copied  ·  {p0}', [items.length]),
    );
  }

  Future<void> _pasteSelection({Offset? at}) async {
    final clipboard = _clipboard;
    final panel = _active;
    if (_busy || clipboard == null || panel == null) return;
    final canvas = _draft!.canvas;
    final source = Rect.fromLTWH(
      0,
      0,
      clipboard.canvas.width.toDouble(),
      clipboard.canvas.height.toDouble(),
    );
    final destination = Rect.fromLTWH(
      0,
      0,
      canvas.width.toDouble(),
      canvas.height.toDouble(),
    );
    final items = source == destination
        ? clipboard.items
        : [
            for (final item in clipboard.items)
              item.copyWith(
                bounds: transformWidget(
                  item.bounds,
                  source,
                  destination,
                  resize: true,
                ),
              ),
          ];
    final ids = {for (final item in clipboard.items) item.id};
    // Undo can restore a cut item to its source while it is still on the clipboard.
    final moving =
        clipboard.cutDraft != null &&
        !_draft!.panels.any(
          (item) =>
              item.id == clipboard.panelId &&
              item.widgets.any((widget) => ids.contains(widget.id)),
        );
    final bounds = selectionRect(items)!;
    final offset = at != null
        ? _fitWidgetOrigin(at, bounds.size, canvas) - bounds.topLeft
        : !moving && panel.id == clipboard.panelId
        ? _pasteOffset(items, destination)
        : Offset.zero;
    final pasted = await _transferWidgets(
      items,
      offset: offset,
      moveInto: moving ? panel : null,
    );
    if (!mounted || pasted == null || _active?.id != panel.id) return;
    final mergeWithCut =
        moving &&
        _dirty &&
        identical(_draft, clipboard.cutDraft) &&
        _undoSteps.isNotEmpty;
    if (moving) _clipboard = null;
    _changeWidgets(
      [..._items, ...pasted],
      selection: {for (final item in pasted) item.id},
      record: !mergeWithCut,
    );
  }

  Offset _pasteOffset(List<WidgetLayout> items, Rect canvas) {
    final bounds = selectionRect(items)!;
    double nudge(double leading, double trailing) {
      const step = 16.0;
      if (trailing >= step) return step;
      if (leading >= step) return -step;
      return trailing.clamp(0.0, step);
    }

    return Offset(
      nudge(bounds.left, canvas.right - bounds.right),
      nudge(bounds.top, canvas.bottom - bounds.bottom),
    );
  }

  Future<void> _duplicateSelectedWidgets() async {
    final panel = _active;
    final widgets = _movable;
    if (_busy || panel == null || widgets.isEmpty) return;
    final canvas = _draft!.canvas;
    final copies = await _transferWidgets(
      widgets,
      offset: _pasteOffset(
        widgets,
        Rect.fromLTWH(0, 0, canvas.width.toDouble(), canvas.height.toDouble()),
      ),
    );
    if (!mounted || copies == null || _active?.id != panel.id) return;
    _changeWidgets(
      [..._items, ...copies],
      selection: {for (final item in copies) item.id},
    );
  }

  Future<void> _addPanel() async {
    if (_busy || _draft == null) return;
    final picked = await showDialog<_NewPanelChoice>(
      context: context,
      builder: (dialogContext) => _NewPanel(
        templates: [
          ...?_templates?.resizeCanvas(_draft!.canvas).panels,
          obsPanelTemplate(_draft!.canvas),
        ],
        pickPreset: () => _pickPanelPreset(
          dialogContext,
          description: tr('Select a preset for the new panel.'),
          selectLabel: tr('Create panel'),
        ),
      ),
    );
    if (!mounted || picked == null) return;

    if (picked.preset case final preset?) {
      await _usePanelPreset(preset, (widgets) {
        _appendPanel(picked.title, widgets);
      });
    } else {
      _appendPanel(picked.title, [
        for (final item in picked.template?.widgets ?? <WidgetLayout>[])
          item.copyWith(id: _newId(item.type)),
      ]);
    }
  }

  void _appendPanel(String title, List<WidgetLayout> widgets) {
    final panels = [
      ..._draft!.panels,
      Panel(id: _newId('panel'), title: title, widgets: widgets),
    ];
    _changePanels(panels, panel: panels.length - 1, selection: const {});
  }

  void _removePanel(int index) {
    final panels = [..._draft!.panels]..removeAt(index);
    final changedPanel = index == _panel;
    _changePanels(
      panels,
      panel: changedPanel
          ? math.max(0, math.min(_panel, panels.length - 1))
          : _panel - (index < _panel ? 1 : 0),
      selection: changedPanel ? const {} : null,
    );
  }

  void _movePanel(int from, int to) {
    if (to > from) to--;
    if (from == to) return;
    final panels = [..._draft!.panels];
    final active = _active;
    panels.insert(to, panels.removeAt(from));
    _changePanels(
      panels,
      panel: panels.indexOf(active!),
      refreshBindings: false,
    );
  }

  Future<void> _duplicatePanel() async {
    if (_busy) return;
    final panel = _active!;
    final title = panel.displayTitle.characters.take(43).toString();
    final widgets = await _transferWidgets(panel.widgets);
    if (!mounted || widgets == null) return;
    final copy = Panel(
      id: _newId('panel'),
      title: tr('{p0} copy', [title]),
      widgets: widgets,
    );
    final panels = [..._draft!.panels];
    final sourceIndex = panels.indexWhere((item) => item.id == panel.id);
    final index = sourceIndex < 0 ? panels.length : sourceIndex + 1;
    panels.insert(index, copy);
    _changePanels(panels, panel: index, selection: const {});
  }

  Future<List<WidgetLayout>?> _transferWidgets(
    List<WidgetLayout> items, {
    Offset offset = Offset.zero,
    Panel? moveInto,
  }) async {
    final widgets = <WidgetLayout>[];
    final groups = <String, String>{};
    final sourcesByCopy = <String, String>{};
    final widgetCopies = <String, String>{};
    final existingWidgets = moveInto?.widgets ?? const <WidgetLayout>[];
    final existingIds = {for (final item in existingWidgets) item.id};
    final existingGroups = {
      for (final item in existingWidgets) ?item.layer.groupId,
    };
    for (final item in items) {
      final id = moveInto == null || existingIds.contains(item.id)
          ? _newId(item.type)
          : item.id;
      if (id != item.id && validMacroTargetId(item.id)) {
        widgetCopies[item.id] = id;
      }
      final group = item.layer.groupId;
      final bounds = item.bounds;
      widgets.add(
        item.copyWith(
          id: id,
          bounds: offset == Offset.zero
              ? bounds
              : Bounds(
                  x: bounds.x + offset.dx,
                  y: bounds.y + offset.dy,
                  width: bounds.width,
                  height: bounds.height,
                ),
          layer:
              group == null ||
                  (moveInto != null && !existingGroups.contains(group))
              ? item.layer
              : WidgetLayer(
                  groupId: groups.putIfAbsent(group, () => _newId('group')),
                  hidden: item.layer.hidden,
                  locked: item.layer.locked,
                ),
        ),
      );
      if (item.type == 'button' && id != item.id) sourcesByCopy[id] = item.id;
    }
    if (sourcesByCopy.isNotEmpty) {
      setState(() => _copyingActions = true);
      try {
        final reply = await widget.rpc.request('editor.action.copy', {
          'sourcesByCopy': sourcesByCopy,
          if (widgetCopies.isNotEmpty) 'widgetCopies': widgetCopies,
        });
        if (reply['ok'] != true) throw const FormatException();
      } on Exception {
        if (mounted) _notice(tr('Could not copy button actions.'));
        return null;
      } finally {
        if (mounted) setState(() => _copyingActions = false);
      }
    }
    return widgets;
  }

  void _rename(String title) {
    if (title.trim().isEmpty) return;
    final panels = [..._draft!.panels];
    final panel = panels[_panel];
    if (title.trim() == panel.title && panel.customTitle) return;
    panels[_panel] = Panel(
      id: panel.id,
      title: title.trim(),
      customTitle: true,
      widgets: panel.widgets,
    );
    _changePanels(panels, refreshBindings: false);
  }

  void _changeWidgets(
    List<WidgetLayout> items, {
    Set<String>? selection,
    bool refreshBindings = true,
    bool record = true,
  }) {
    final panels = [..._draft!.panels];
    final panel = panels[_panel];
    panels[_panel] = Panel(
      id: panel.id,
      title: panel.title,
      customTitle: panel.customTitle,
      widgets: items,
    );
    _changePanels(
      panels,
      selection: selection,
      refreshBindings: refreshBindings,
      record: record,
    );
  }

  Offset _fitWidgetOrigin(Offset point, Size size, CanvasSize canvas) => Offset(
    point.dx.clamp(0.0, math.max(0.0, canvas.width - size.width)),
    point.dy.clamp(0.0, math.max(0.0, canvas.height - size.height)),
  );

  WidgetLayout _createWidget(String type, {Offset? at}) {
    final canvas = _draft!.canvas;
    final item = templateFor(type, _templates?.resizeCanvas(canvas));
    final size = Size(
      math.max(1, math.min(item.bounds.width, canvas.width - 32)).toDouble(),
      math.max(1, math.min(item.bounds.height, canvas.height - 32)).toDouble(),
    );
    final position = at == null
        ? const Offset(32, 32)
        : _fitWidgetOrigin(at, size, canvas);
    return item.copyWith(
      id: _newId(type),
      bounds: Bounds(
        x: position.dx,
        y: position.dy,
        width: size.width,
        height: size.height,
      ),
      layer: const WidgetLayer(),
    );
  }

  void _addWidget(String type, {Offset? at}) {
    final copy = _createWidget(type, at: at);
    final widgets = _active!.widgets;
    if (type == 'background') {
      _changeWidgets([copy, ...widgets], selection: {copy.id});
    } else {
      _changeWidgets([...widgets, copy], selection: {copy.id});
    }
  }

  void _replaceWidget(WidgetLayout item) {
    final drag = _radiusDrag;
    final dragging = drag != null && drag.id == item.id;
    _changeWidgets(
      [
        for (final current in _items)
          if (current.id == item.id) item else current,
      ],
      record: !dragging || !identical(drag.draft, _draft),
      refreshBindings: !dragging,
    );
    if (dragging) _radiusDrag = (id: item.id, draft: _draft);
  }

  bool _canGroup(List<WidgetLayout> items) =>
      items.length > 1 &&
      (items.first.layer.groupId == null ||
          items.any((item) => item.layer.groupId != items.first.layer.groupId));

  void _groupSelected() {
    final moving = _movable;
    if (!_canGroup(moving)) return;
    final ids = {for (final item in moving) item.id};
    final group = _newId('group');
    _changeWidgets(
      [
        for (final item in _items)
          if (ids.contains(item.id))
            item.copyWith(
              layer: WidgetLayer(groupId: group, hidden: item.layer.hidden),
            )
          else
            item,
      ],
      selection: ids,
      refreshBindings: false,
    );
  }

  bool get _canUngroup => _items.any(
    (item) => _selection.contains(item.id) && item.layer.groupId != null,
  );

  void _ungroupSelected() {
    if (!_canUngroup) return;
    _changeWidgets([
      for (final item in _items)
        if (_selection.contains(item.id) && item.layer.groupId != null)
          item.copyWith(
            layer: WidgetLayer(
              hidden: item.layer.hidden,
              locked: item.layer.locked,
            ),
          )
        else
          item,
    ], refreshBindings: false);
  }

  void _moveSelected(LayerMove move) {
    final items = _items;
    final next = moveLayers(items, {
      for (final item in _movable) item.id,
    }, move);
    if (!listEquals(items, next)) _changeWidgets(next, refreshBindings: false);
  }

  void _applyLayerOrder(List<WidgetLayout> next) {
    if (!listEquals(_items, next)) _changeWidgets(next, refreshBindings: false);
  }

  Map<String, List<WidgetLayout>> _alignTargets() {
    final targets = <String, List<WidgetLayout>>{};
    final selectedGroups = fullySelectedGroups(_items, _selection);
    for (final item in _movable) {
      final group = item.layer.groupId;
      final key = selectedGroups.contains(group)
          ? 'group/$group'
          : 'widget/${item.id}';
      (targets[key] ??= []).add(item);
    }
    return targets;
  }

  void _alignSelected(_Align alignment) {
    final targets = _alignTargets();
    if (targets.length < 2) return;
    final area = selectionRect(_movable)!;
    double anchor(Rect rect) => switch (alignment) {
      _Align.left => rect.left,
      _Align.centerX => rect.center.dx,
      _Align.right => rect.right,
      _Align.top => rect.top,
      _Align.centerY => rect.center.dy,
      _Align.bottom => rect.bottom,
    };
    final horizontal = alignment.index < _Align.top.index;
    final aligned = <String, WidgetLayout>{};
    for (final members in targets.values) {
      final group = selectionRect(members)!;
      final delta = anchor(area) - anchor(group);
      if (delta == 0) continue;
      final translated = group.shift(
        horizontal ? Offset(delta, 0) : Offset(0, delta),
      );
      for (final item in members) {
        aligned[item.id] = item.copyWith(
          bounds: transformWidget(
            item.bounds,
            group,
            translated,
            resize: false,
          ),
        );
      }
    }
    if (aligned.isNotEmpty) {
      _changeWidgets([
        for (final item in _items) aligned[item.id] ?? item,
      ], refreshBindings: false);
    }
  }

  void _showAllLayers() => _changeWidgets([
    for (final item in _items)
      if (item.layer.hidden)
        item.copyWith(
          layer: WidgetLayer(
            groupId: item.layer.groupId,
            locked: item.layer.locked,
          ),
        )
      else
        item,
  ], refreshBindings: false);

  WidgetLayout? get _canvasBackgroundLayer {
    final item = _items.firstOrNull;
    final canvas = _draft?.canvas;
    if (canvas == null ||
        item == null ||
        item.type != 'background' ||
        item.layer.hidden) {
      return null;
    }
    return item.coversCanvas(canvas) ? item : null;
  }

  Color get _canvasBackground {
    final palette = _dashboardPalette;
    final background = _canvasBackgroundLayer;
    return (background == null
            ? null
            : palette.styleColor(
                background.style,
                'fill',
                matchLegacyColors: false,
              )) ??
        palette.scheme.surface;
  }

  void _changeBackground(Color? color) {
    final canvas = _draft!.canvas;
    final existing = _canvasBackgroundLayer;
    if (color == null && existing == null) return;
    final style = withCustomWidgetColor(
      existing?.style ?? const {},
      'fill',
      color,
    );
    if (existing != null && _equalJson(style, existing.style)) return;
    final background = WidgetLayout(
      id: existing?.id ?? _newId('background'),
      type: 'background',
      bounds: Bounds(x: 0, y: 0, width: canvas.width, height: canvas.height),
      style: style,
      layer: existing?.layer ?? const WidgetLayer(locked: true),
    );
    _changeWidgets([
      background,
      ..._items.where((item) => item.id != existing?.id),
    ], refreshBindings: false);
  }

  Future<void> _changeClientTheme() async {
    if (_busy || _draft == null) return;
    final choice = await showDialog<({LayoutTheme? theme})>(
      context: context,
      builder: (_) => ClientThemeDialog(initial: _draft!.theme),
    );
    if (!mounted || choice == null || _draft!.theme == choice.theme) return;
    setState(() {
      _rememberDraft();
      _dirty = true;
      _draft = Layout(
        canvas: _draft!.canvas,
        panels: _draft!.panels,
        theme: choice.theme,
        audioDevices: _draft!.audioDevices,
      );
    });
  }

  void _deleteSelected() {
    final ids = {for (final item in _movable) item.id};
    if (ids.isEmpty) return;
    _changeWidgets(
      _items.where((item) => !ids.contains(item.id)).toList(),
      selection: _selection.difference(ids),
    );
  }

  void _toggleLayers(Set<String> ids, {required bool visibility}) {
    if (_busy || ids.isEmpty) return;
    final value = _items.any(
      (item) =>
          ids.contains(item.id) &&
          !(visibility ? item.layer.hidden : item.layer.locked),
    );
    _changeWidgets([
      for (final current in _items)
        if (ids.contains(current.id))
          current.copyWith(
            layer: WidgetLayer(
              groupId: current.layer.groupId,
              hidden: visibility ? value : current.layer.hidden,
              locked: visibility ? current.layer.locked : value,
            ),
          )
        else
          current,
    ], refreshBindings: false);
  }

  void _dragBegin(String? id) {
    _workspaceFocus.requestFocus();
    if (id != null && !_selection.contains(id)) {
      final extend = HardwareKeyboard.instance.isControlPressed;
      setState(
        () => _setSelection(
          extend ? {..._selection, id} : expandGroupSelection(_items, {id}),
        ),
      );
    }
    final items = _movable;
    final bounds = selectionRect(items);
    _dragStart = bounds == null
        ? null
        : (
            items: {for (final item in items) item.id: item},
            bounds: bounds,
            minimumSize: Size(
              items
                  .map((item) => bounds.width / math.max(1, item.bounds.width))
                  .reduce(math.max),
              items
                  .map(
                    (item) => bounds.height / math.max(1, item.bounds.height),
                  )
                  .reduce(math.max),
            ),
          );
    _dragApplied = bounds;
    _dragRecorded = false;
    _dragOffset = Offset.zero;
  }

  void _drag(Offset delta, bool resize, double scale) {
    final start = _dragStart;
    if (start == null) return;
    _dragOffset += delta;
    final result = dragBounds(
      start: start.bounds,
      offset: _dragOffset,
      canvas: _draft!.canvas,
      neighbors: _items
          .where((item) => !item.layer.hidden && !_selection.contains(item.id))
          .map((item) => widgetRect(item.bounds)),
      resize: resize,
      grid: _snapToGrid,
      gridSpacing: _gridSpacing,
      alignmentTolerance: _snapToAlignment ? 6 / scale : 0,
      minimumSize: start.minimumSize,
    );
    if (result.bounds == _dragApplied) {
      if (_guides != result.guides) setState(() => _guides = result.guides);
      return;
    }
    _guides = result.guides;
    _dragApplied = result.bounds;
    _changeWidgets(
      [
        for (final item in _items)
          if (start.items[item.id] case final original?)
            item.copyWith(
              bounds: transformWidget(
                original.bounds,
                start.bounds,
                result.bounds,
                resize: resize,
              ),
            )
          else
            item,
      ],
      refreshBindings: false,
      record: !_dragRecorded,
    );
    _dragRecorded = true;
  }

  void _dragEnd() {
    _dragStart = null;
    if (_guides != (x: null, y: null)) {
      setState(() => _guides = (x: null, y: null));
    }
  }

  Future<void> _save() async {
    if (!_canSave) return;
    final draft = _draft!;
    setState(() => _saving = true);
    try {
      final response = await widget.rpc.request('editor.layout.save', {
        'layout': draft.toJson(),
      });
      if (!mounted) return;
      if (response['ok'] != true) throw const FormatException();
      setState(() {
        _saved = draft;
        _dirty = !identical(_draft, draft);
      });
      _notice(tr('Layout saved.'));
    } on Exception {
      if (mounted) _notice(tr('Could not save layout.'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _revert() {
    if (!_canRevert) return;
    setState(() {
      if (_staleProfile) {
        _resetForProfile(_profiles!.active);
      } else {
        _rememberDraft();
      }
      _dirty = false;
      _replaceDraft(_saved!);
    });
  }

  void _notice(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _action(WidgetLayout item) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => ActionSettings(
        rpc: widget.rpc,
        buttonId: item.id,
        panels: _draft?.panels ?? const [],
      ),
    );
    if (mounted && saved == true) _notice(tr('Button actions saved to host.'));
  }

  @override
  void dispose() {
    _editorWindow.setMethodCallHandler(null);
    unawaited(_messages.cancel());
    unawaited(_connectionEvents.cancel());
    _assets.disconnect();
    _workspaceFocus.dispose();
    _layerSearchField.dispose();
    _widgetSearchField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildWorkspace();

  Widget _selectionInspector() {
    final movable = _movable;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          tr('Selected layers  ·  {p0}', [_selection.length]),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (movable.length < _selection.length)
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(tr('The selection contains locked layers.')),
          ),
        const SizedBox(height: 12),
        if (_canGroup(movable))
          OutlinedButton.icon(
            onPressed: _groupSelected,
            icon: const Icon(Icons.group_work_outlined),
            label: Text(tr('Group')),
          ),
        if (_canUngroup)
          OutlinedButton.icon(
            onPressed: _ungroupSelected,
            icon: const Icon(Icons.layers_clear_outlined),
            label: Text(tr('Ungroup')),
          ),
      ],
    );
  }

  String _widgetTitle(WidgetLayout item) =>
      switch (item.displayStyle['text'] ?? item.displayStyle['label']) {
        final String label when label.isNotEmpty => label,
        _ => widgetTypeTitle(item),
      };

  Future<List<DeviceViewport>> _deviceViewports() async {
    if (_connection.status != HostConnectionStatus.connected) return const [];
    final response = await widget.rpc.request('editor.devices.list');
    if (response['devices'] case final List devices) {
      return [
        for (final device in devices)
          if (device case {
            'name': final String name,
            'connected': true,
            'viewport': {'width': final int width, 'height': final int height},
          } when width > 0 && height > 0 && width <= 16384 && height <= 16384)
            (name: name, size: CanvasSize(width: width, height: height)),
      ];
    }
    return const [];
  }

  Future<void> _changeCanvasSize() async {
    final initial = _draft!.canvas;
    final devices = _deviceViewports();
    final change = await showDialog<CanvasSizeSelection>(
      context: context,
      builder: (_) => CanvasSizeDialog(initial: initial, devices: devices),
    );
    if (!mounted || change == null) return;
    final updated = _draft!.resizeCanvas(change.size);
    setState(() {
      if (change.viewport case final viewport?) {
        _previewSize = Size(
          viewport.width.toDouble(),
          viewport.height.toDouble(),
        );
      }
      if (!identical(updated, _draft)) {
        _rememberDraft();
        _dirty = true;
        _dragStart = null;
        _replaceDraft(updated);
      }
    });
  }

  Future<void> _changePhoneSize() async {
    final input = await showDialog<String>(
      context: context,
      builder: (_) => _TextPrompt(
        title: tr('Phone preview size'),
        label: tr('Width × height in pixels'),
        initial: '${_phoneSize.width.toInt()} × ${_phoneSize.height.toInt()}',
      ),
    );
    if (!mounted || input == null) return;
    final parts = input.split(RegExp(r'[xX×]'));
    final sizes = parts.map((part) => int.tryParse(part.trim())).toList();
    if (sizes case [
      final int width,
      final int height,
    ] when width > 0 && height > 0 && width <= 16384 && height <= 16384) {
      setState(() => _previewSize = Size(width.toDouble(), height.toDouble()));
    } else {
      _notice(tr('Enter the width and height in the format 1280 × 720.'));
    }
  }
}

class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.title,
    required this.label,
    this.initial = '',
    this.maxLength,
    this.validator,
    this.confirmLabel = 'Apply',
  });

  final String title;
  final String label;
  final String initial;
  final int? maxLength;
  final String? Function(String)? validator;
  final String confirmLabel;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _value = TextEditingController(text: widget.initial);
  String? _error;

  void _submit(String text) {
    final value = text.trim();
    final error = widget.validator?.call(value);
    if (error == null) {
      Navigator.pop(context, value);
    } else {
      setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 370,
      child: TextField(
        controller: _value,
        autofocus: true,
        maxLength: widget.maxLength,
        decoration: InputDecoration(labelText: widget.label, errorText: _error),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: _submit,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Cancel')),
      ),
      FilledButton(
        onPressed: () => _submit(_value.text),
        child: Text(widget.confirmLabel),
      ),
    ],
  );
}

typedef _NewPanelChoice = ({
  String title,
  Panel? template,
  PanelPreset? preset,
});

class _NewPanel extends StatefulWidget {
  const _NewPanel({required this.templates, required this.pickPreset});

  final List<Panel> templates;
  final Future<PanelPreset?> Function() pickPreset;

  @override
  State<_NewPanel> createState() => _NewPanelState();
}

class _NewPanelState extends State<_NewPanel> {
  final _title = TextEditingController(text: tr('New panel'));
  Panel? _template;

  Future<void> _createFromPreset() async {
    final preset = await widget.pickPreset();
    if (!mounted || preset == null) return;
    final title = _title.text.trim();
    final defaultTitle = _template?.displayTitle ?? tr('New panel');
    Navigator.pop<_NewPanelChoice>(context, (
      title: title.isEmpty || title == defaultTitle
          ? preset.name.characters.take(48).toString()
          : title,
      template: null,
      preset: preset,
    ));
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('New panel')),
    content: SizedBox(
      width: 370,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<Panel>(
            initialValue: _template,
            decoration: InputDecoration(labelText: tr('Initial layout')),
            items: [
              DropdownMenuItem<Panel>(child: Text(tr('Blank panel'))),
              for (final panel in widget.templates)
                DropdownMenuItem(value: panel, child: Text(panel.displayTitle)),
            ],
            onChanged: (panel) => setState(() {
              _template = panel;
              _title.text = panel?.displayTitle ?? tr('New panel');
            }),
          ),
          TextField(
            controller: _title,
            maxLength: 48,
            decoration: InputDecoration(labelText: tr('Panel name')),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _createFromPreset,
              icon: const Icon(Icons.folder_open),
              label: Text(tr('Presets')),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Cancel')),
      ),
      FilledButton(
        onPressed: () {
          final title = _title.text.trim();
          if (title.isNotEmpty) {
            Navigator.pop<_NewPanelChoice>(context, (
              title: title,
              template: _template,
              preset: null,
            ));
          }
        },
        child: Text(tr('Add')),
      ),
    ],
  );
}
