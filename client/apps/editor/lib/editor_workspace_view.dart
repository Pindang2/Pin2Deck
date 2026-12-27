part of 'editor_workspace.dart';

IconData _layerIcon(String type) => switch (type) {
  'text' => Icons.title_rounded,
  'shape' || 'background' => Icons.crop_square_rounded,
  'image' => Icons.image_outlined,
  'webView' => Icons.language,
  ObsWidget.button => Icons.bolt_outlined,
  ObsWidget.status => Icons.monitor_heart_outlined,
  ObsWidget.scenes => Icons.dashboard_outlined,
  ObsWidget.mixer => Icons.tune,
  ObsWidget.preview => Icons.live_tv_outlined,
  'diskList' => Icons.storage_outlined,
  'gauge' => Icons.speed_outlined,
  'graph' => Icons.show_chart_rounded,
  'value' => Icons.monitor_heart_outlined,
  'button' => Icons.touch_app_outlined,
  'audioMixer' ||
  'audioOutputs' ||
  'audioInputs' ||
  'slider' ||
  'discordOutputVolume' ||
  'discordInputVolume' => Icons.tune,
  'discordMembers' => Icons.groups_outlined,
  _ when type.startsWith('media') => Icons.play_circle_outline,
  DiscordTriggerAction.widgetType ||
  'discordFavoriteSound' => Icons.bolt_outlined,
  _ when type.startsWith('discord') => Icons.headset_mic_outlined,
  _ => Icons.widgets_outlined,
};

extension _EditorWorkspaceView on _EditorWorkspaceState {
  ColorScheme get _colors => Theme.of(context).colorScheme;

  Widget _buildWorkspace() {
    final draft = _draft;
    final panel = _active;
    return Focus(
      focusNode: _workspaceFocus,
      autofocus: true,
      onKeyEvent: _workspaceShortcut,
      onFocusChange: (focused) {
        if (!focused) _stageKey.currentState?.cancelPanning();
      },
      child: _withLayerMenu(
        AbsorbPointer(
          absorbing: _busy,
          child: ColoredBox(
            color: _colors.surface,
            child: Column(
              children: [
                _titleBar(),
                if (draft != null) _pageTabs(draft.panels),
                Expanded(
                  child: draft == null
                      ? Center(child: Text(tr('Waiting for host layout')))
                      : panel == null
                      ? Center(
                          child: FilledButton.icon(
                            onPressed: _addPanel,
                            icon: const Icon(Icons.add),
                            label: Text(tr('New panel')),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (_, box) {
                            final leftWidth = (box.maxWidth * .185).clamp(
                              168.0,
                              256.0,
                            );
                            final rightWidth = (box.maxWidth * .203).clamp(
                              194.0,
                              284.0,
                            );
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: leftWidth,
                                  child: _layerSidebar(panel),
                                ),
                                VerticalDivider(
                                  width: 1,
                                  color: _colors.outlineVariant,
                                ),
                                Expanded(child: _stage(draft, panel)),
                                VerticalDivider(
                                  width: 1,
                                  color: _colors.outlineVariant,
                                ),
                                SizedBox(
                                  width: rightWidth,
                                  child: _properties(panel, draft.canvas),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBar() {
    final status = _connection.status;
    final connected = status == HostConnectionStatus.connected;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _colors.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: FittedBox(
                    alignment: AlignmentDirectional.centerStart,
                    fit: BoxFit.scaleDown,
                    child: Pin2DeckWordmark(
                      color: _colors.onSurface,
                      height: 21,
                    ),
                  ),
                ),
                if (_draft != null) ...[
                  const SizedBox(width: 9),
                  _badge(
                    _archiving
                        ? tr('Processing file')
                        : _dirty
                        ? tr('Unsaved changes')
                        : tr('Saved'),
                    active: !_archiving && !_dirty,
                  ),
                ],
                if (_profiles case final profiles?) ...[
                  const SizedBox(width: 12),
                  Flexible(flex: 2, child: _profileButton(profiles)),
                ],
              ],
            ),
          ),
          _tool(
            status.label,
            icon: Icons.smartphone_outlined,
            onPressed: widget.onDevices,
            tooltip: tr('Connect phone'),
            dot: connected ? _colors.primary : _colors.tertiary,
          ),
          VerticalDivider(
            indent: 14,
            endIndent: 14,
            color: _colors.outlineVariant,
          ),
          _icon(
            Icons.restore_rounded,
            tr('Discard changes (revert to last save)'),
            _canRevert ? _revert : null,
          ),
          _icon(
            Icons.undo_rounded,
            tr('Undo (Ctrl+Z)'),
            _undoSteps.isEmpty ? null : () => _stepHistory(redo: false),
          ),
          _icon(
            Icons.redo_rounded,
            tr('Redo (Ctrl+Y or Ctrl+Shift+Z)'),
            _redoSteps.isEmpty ? null : () => _stepHistory(redo: true),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: tr('Save (Ctrl+S)'),
            child: SizedBox(
              height: 30,
              child: FilledButton.icon(
                onPressed: _canSave ? _save : null,
                icon: const Icon(Icons.save_outlined, size: 14),
                label: Text(_saving ? tr('Saving') : tr('Save')),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<_WorkspaceMenu>(
            tooltip: tr('Settings'),
            icon: const Icon(Icons.settings_outlined, size: 18),
            padding: EdgeInsets.zero,
            onSelected: _selectWorkspaceMenu,
            itemBuilder: (_) => [
              if (widget.onLanguage != null)
                PopupMenuItem(
                  value: _WorkspaceMenu.language,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.language, size: 18),
                      const SizedBox(width: 8),
                      Text(tr('Language')),
                    ],
                  ),
                ),
              if (widget.onAppearance != null)
                PopupMenuItem(
                  value: _WorkspaceMenu.appearance,
                  child: Text(tr('Editor theme')),
                ),
              PopupMenuItem(
                value: _WorkspaceMenu.theme,
                enabled: !_busy && _draft != null,
                child: Text(tr('Client color theme')),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _WorkspaceMenu.exportBackup,
                enabled: _canArchive,
                child: Text(tr('Export backup')),
              ),
              PopupMenuItem(
                value: _WorkspaceMenu.importBackup,
                enabled: _canArchive,
                child: Text(tr('Import backup')),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _WorkspaceMenu.audioDevices,
                enabled: !_busy && _draft != null,
                child: Text(tr('Edit audio devices')),
              ),
              PopupMenuItem(
                value: _WorkspaceMenu.discord,
                enabled: widget.onSettings != null,
                child: Text(tr('Discord settings')),
              ),
              PopupMenuItem(
                value: _WorkspaceMenu.obs,
                child: Text(tr('Connect OBS Studio')),
              ),
              PopupMenuItem(
                value: _WorkspaceMenu.revert,
                enabled: _canRevert,
                child: Text(tr('Revert to saved layout')),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _WorkspaceMenu.about,
                child: Text(tr('About')),
              ),
              PopupMenuItem(
                value: _WorkspaceMenu.shortcuts,
                child: Text(tr('Shortcuts')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _pageTabs(List<Panel> panels) => Container(
    height: 41,
    padding: const EdgeInsets.only(left: 10, top: 4),
    decoration: BoxDecoration(
      color: _colors.surfaceContainer,
      border: Border(bottom: BorderSide(color: _colors.outlineVariant)),
    ),
    alignment: Alignment.centerLeft,
    child: ReorderableListView.builder(
      shrinkWrap: true,
      scrollDirection: Axis.horizontal,
      buildDefaultDragHandles: false,
      onReorder: _movePanel,
      itemCount: panels.length,
      footer: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: _icon(Icons.add_rounded, tr('New panel (Ctrl+N)'), _addPanel),
      ),
      itemBuilder: (context, index) {
        final panel = panels[index];
        final active = _panel == index;
        return Padding(
          key: ValueKey(panel.id),
          padding: const EdgeInsets.only(right: 4),
          child: Material(
            color: active ? _colors.surface : _colors.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
            child: InkWell(
              onTap: () => _selectPanel(index),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(8),
              ),
              child: Container(
                width: 108,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: active ? _colors.primary : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      index: index,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: Icon(
                            Icons.drag_indicator,
                            size: 13,
                            color: _colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    Expanded(
                      child: Text(
                        panel.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? _colors.primary : _colors.onSurface,
                          fontSize: 13,
                          fontWeight: active
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (active)
                      _icon(
                        Icons.close,
                        tr('Delete panel'),
                        () => _removePanel(index),
                        size: 22,
                        iconSize: 13,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _layerSidebar(Panel panel) {
    final all = panel.widgets;
    final query = _layerSearch.trim().toLowerCase();
    final entries = layerListEntries(all);
    final visible = query.isEmpty
        ? entries
        : entries
              .where(
                (entry) =>
                    entry.members.any((item) => _layerMatches(item, query)),
              )
              .toList();
    Widget row(LayerListEntry entry, int? index) {
      final dragIndex = entry.members.any((item) => item.layer.locked)
          ? null
          : index;
      if (entry.groupId case final group?) {
        return _layerGroup(group, entry.members, query, dragIndex);
      }
      return _layerRow(entry.members.single, dragIndex);
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: _segments([
            (
              Icons.layers_outlined,
              tr('Layers'),
              !_addingWidgets,
              () => _updateView(() => _addingWidgets = false),
            ),
            (
              Icons.widgets_outlined,
              tr('Add widget'),
              _addingWidgets,
              () => _updateView(() => _addingWidgets = true),
            ),
          ]),
        ),
        Divider(height: 1, color: _colors.outlineVariant),
        if (_addingWidgets)
          Expanded(child: _widgetPicker())
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 3),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Layers ({p0})', [all.length]),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _colors.onSurfaceVariant,
                    ),
                  ),
                ),
                _tool(
                  tr('Widget'),
                  icon: Icons.add,
                  selected: true,
                  onPressed: () => _updateView(() => _addingWidgets = true),
                  tooltip: tr('Add widget'),
                ),
                _layerMenuButton(),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 3, 10, 9),
            child: _smallField(
              controller: _layerSearchField,
              hint: tr('Search layers…'),
              icon: Icons.search,
              onChanged: (value) => _updateView(() {
                _layerSearch = value;
                _collapsedLayerSearchGroups.clear();
              }),
            ),
          ),
          Divider(height: 1, color: _colors.outlineVariant),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      all.isEmpty ? tr('No layers') : tr('No matches'),
                      style: TextStyle(
                        color: _colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  )
                : query.isEmpty
                ? ReorderableListView.builder(
                    padding: const EdgeInsets.all(5),
                    buildDefaultDragHandles: false,
                    itemCount: entries.length,
                    onReorder: (from, to) => _applyLayerOrder(
                      reorderLayerEntries(_items, entries, from, to),
                    ),
                    itemBuilder: (_, index) => row(entries[index], index),
                  )
                : ListView(
                    padding: const EdgeInsets.all(5),
                    children: [for (final item in visible) row(item, null)],
                  ),
          ),
        ],
        if (!_addingWidgets)
          _statusBar(
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Drag handles to reorder layers'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (all.any((item) => item.layer.hidden))
                  InkWell(
                    onTap: _showAllLayers,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Text(
                        tr('Show all'),
                        style: TextStyle(
                          color: _colors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  bool _layerMatches(WidgetLayout item, String query) =>
      '${_widgetTitle(item)} ${widgetTypeTitle(item)}'.toLowerCase().contains(
        query,
      );

  Widget _layerGroup(
    String id,
    List<WidgetLayout> members,
    String query,
    int? index,
  ) {
    final selected = members.every((item) => _selection.contains(item.id));
    final partial = members.any((item) => _selection.contains(item.id));
    final searching = query.isNotEmpty;
    final expanded = searching
        ? !_collapsedLayerSearchGroups.contains(id)
        : _expandedLayerGroups.contains(id);
    final representative = members.first.id;
    return Column(
      key: ValueKey(('layer-group', id)),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: selected
              ? _colors.primaryContainer
              : _colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _selectWidget(representative, groupHeader: true),
            onSecondaryTapUp: (event) => _openLayerMenu(
              event.globalPosition,
              target: representative,
              groupHeader: true,
            ),
            child: SizedBox(
              height: 36,
              child: Row(
                children: [
                  _layerGrip(index),
                  _icon(
                    expanded ? Icons.arrow_drop_down : Icons.arrow_right,
                    expanded ? tr('Collapse group') : tr('Expand group'),
                    () => _updateView(() {
                      final toggled = searching
                          ? _collapsedLayerSearchGroups
                          : _expandedLayerGroups;
                      if (!toggled.add(id)) toggled.remove(id);
                    }),
                    size: 24,
                    iconSize: 19,
                  ),
                  Icon(
                    Icons.group_work_outlined,
                    size: 15,
                    color: selected
                        ? _colors.onPrimaryContainer
                        : partial
                        ? _colors.primary
                        : _colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      tr('Group ({p0})', [members.length]),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected
                            ? _colors.onPrimaryContainer
                            : _colors.onSurface,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: searching
                ? Column(
                    children: [
                      for (final member in members)
                        if (_layerMatches(member, query))
                          _layerRow(member, null),
                    ],
                  )
                : ReorderableListView.builder(
                    primary: false,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    padding: EdgeInsets.zero,
                    itemCount: members.length,
                    onReorder: (from, to) => _applyLayerOrder(
                      reorderGroupMembers(_items, id, from, to),
                    ),
                    itemBuilder: (_, index) {
                      final member = members[index];
                      return _layerRow(
                        member,
                        member.layer.locked ? null : index,
                      );
                    },
                  ),
          ),
      ],
    );
  }

  Widget _widgetPicker() => ValueListenableBuilder(
    valueListenable: _widgetSearchField,
    builder: (context, value, _) {
      final query = value.text.trim().toLowerCase();
      final groups = [
        for (final category in widgetCategories.entries)
          (
            name: category.key,
            widgets: category.value.entries
                .where((item) => item.value.toLowerCase().contains(query))
                .toList(),
          ),
      ].where((group) => group.widgets.isNotEmpty);
      final border = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: _colors.outlineVariant),
      );
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: _smallField(
              controller: _widgetSearchField,
              hint: tr('Search widgets…'),
              icon: Icons.search,
              suffix: value.text.isEmpty
                  ? null
                  : _icon(
                      Icons.close,
                      tr('Clear widget search'),
                      _widgetSearchField.clear,
                      size: 28,
                      iconSize: 15,
                    ),
            ),
          ),
          Expanded(
            child: groups.isEmpty
                ? Center(
                    child: Text(
                      tr('No matches'),
                      style: TextStyle(
                        color: _colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    children: [
                      for (final group in groups)
                        Padding(
                          key: ValueKey(group.name),
                          padding: const EdgeInsets.only(bottom: 6),
                          child: ExpansionTile(
                            key: query.isEmpty
                                ? PageStorageKey((
                                    'widget-category',
                                    group.name,
                                  ))
                                : ValueKey((group.name, query)),
                            initiallyExpanded:
                                query.isNotEmpty ||
                                group.name == widgetCategories.keys.first,
                            dense: true,
                            minTileHeight: 36,
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              3,
                              0,
                              3,
                              3,
                            ),
                            shape: border,
                            collapsedShape: border,
                            backgroundColor: _colors.surfaceContainerLow,
                            collapsedBackgroundColor:
                                _colors.surfaceContainerLow,
                            title: Text(
                              group.name,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            children: [
                              for (final widget in group.widgets)
                                ListTile(
                                  dense: true,
                                  minTileHeight: 36,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  minLeadingWidth: 20,
                                  horizontalTitleGap: 8,
                                  leading: Icon(
                                    _layerIcon(widget.key),
                                    size: 16,
                                    color: _colors.onSurfaceVariant,
                                  ),
                                  title: Text(
                                    widget.value,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  trailing: const Icon(Icons.add, size: 15),
                                  onTap: () {
                                    _addWidget(widget.key);
                                    _updateView(() => _addingWidgets = false);
                                  },
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      );
    },
  );

  Widget _layerRow(WidgetLayout item, int? index) {
    final hidden = item.layer.hidden;
    final locked = item.layer.locked;
    final selected = _selection.contains(item.id);
    return Material(
      key: ValueKey('layer-${item.id}'),
      borderRadius: BorderRadius.circular(6),
      color: selected ? _colors.primaryContainer : _colors.surface,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _selectWidget(item.id),
        onSecondaryTapUp: (event) =>
            _openLayerMenu(event.globalPosition, target: item.id),
        child: SizedBox(
          height: 36,
          child: Row(
            children: [
              _layerGrip(index),
              Icon(
                _layerIcon(item.type),
                size: 15,
                color: hidden
                    ? _colors.onSurfaceVariant.withValues(alpha: .55)
                    : _colors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _widgetTitle(item),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected
                        ? _colors.onPrimaryContainer
                        : hidden
                        ? _colors.onSurfaceVariant
                        : _colors.onSurface,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              _icon(
                hidden
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                hidden ? tr('Show layer') : tr('Hide layer'),
                () => _toggleLayers({item.id}, visibility: true),
                size: 26,
                iconSize: 15,
              ),
              _icon(
                locked ? Icons.lock_outline : Icons.lock_open_outlined,
                locked ? tr('Unlock layer') : tr('Lock layer'),
                () => _toggleLayers({item.id}, visibility: false),
                size: 26,
                iconSize: 14,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _layerGrip(int? index) => index == null
      ? const SizedBox(width: 19)
      : ReorderableDragStartListener(
          index: index,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Icon(
                Icons.drag_indicator,
                size: 13,
                color: _colors.onSurfaceVariant,
              ),
            ),
          ),
        );

  Widget _stage(Layout draft, Panel panel) => EditorStage(
    key: _stageKey,
    canvas: Size(draft.canvas.width.toDouble(), draft.canvas.height.toDouble()),
    previewSize: _phoneSize,
    gridSpacing: _gridSpacing,
    showGrid: _showGrid,
    onBackgroundContextMenu: (position, point) =>
        _openLayerMenu(position, canvasPosition: point),
    toolbar: (zoom, fit, setZoom) =>
        _canvasToolbar(draft.canvas, zoom, fit, setZoom),
    status: (point, zoom) => _statusBar(
      LayoutBuilder(
        builder: (_, box) => Row(
          children: [
            const Icon(Icons.near_me_outlined, size: 12),
            const SizedBox(width: 4),
            if (box.maxWidth >= 230)
              Text(
                'X: ${point?.dx.round() ?? '—'}  Y: ${point?.dy.round() ?? '—'}',
              ),
            VerticalDivider(
              indent: 8,
              endIndent: 8,
              color: _colors.outlineVariant,
            ),
            Expanded(
              child: Text(
                tr('{p0} · Widgets {p1} · {p2} × {p3}', [
                  panel.displayTitle,
                  panel.widgets.length,
                  draft.canvas.width,
                  draft.canvas.height,
                ]),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(tr('Zoom {p0}%', [(100 * zoom).round()])),
            VerticalDivider(
              indent: 8,
              endIndent: 8,
              color: _colors.outlineVariant,
            ),
            if (box.maxWidth >= 460) Text(tr('Live preview')),
            const SizedBox(width: 5),
            SizedBox(
              width: 34,
              child: Tooltip(
                message: tr('Live preview'),
                child: Transform.scale(
                  scale: .68,
                  child: Switch(
                    value: _frozenPreview == null,
                    onChanged: _toggleLivePreview,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    child: EditorPreview(
      palette: _dashboardPalette,
      key: ValueKey(panel.id),
      canvas: draft.canvas,
      panel: panel,
      audioDevices: draft.audioDevices,
      selected: _selection,
      transformBounds: selectionRect(_movable),
      guides: _guides,
      phoneSize: _phoneSize,
      display: PreviewDisplay.select(_displays, _phoneSize),
      loadImage: _assets.load,
      loadTransientImage: _assets.loadTransient,
      states: _frozenPreview?.states ?? _states,
      history: _frozenPreview?.history ?? _history,
      webViewPreview: switch (_webViewPreview) {
        final preview? => (
          id: preview.widgetId,
          build: EditorWebViewPreview.new,
        ),
        null => null,
      },
      onSelect: _selectWidget,
      onContextMenu: (id, position, point) {
        if (id == null || id == _canvasBackgroundLayer?.id) {
          _openLayerMenu(position, canvasPosition: point);
        } else {
          _openLayerMenu(position, target: id);
        }
      },
      onMarquee: _selectArea,
      onDragStart: _dragBegin,
      onDrag: _drag,
      onDragEnd: _dragEnd,
      canEditPointer: () => _stageKey.currentState?.handToolActive != true,
    ),
  );

  Widget _canvasToolbar(
    CanvasSize canvas,
    double zoom,
    bool fit,
    ValueChanged<double?> setZoom,
  ) {
    final canAlign = _alignTargets().length > 1;
    return Container(
      decoration: BoxDecoration(
        color: _colors.surface,
        border: Border(bottom: BorderSide(color: _colors.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: LayoutBuilder(
        builder: (_, box) => Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _tool(
                      tr('Snap to grid'),
                      selected: _snapToGrid,
                      onPressed: () =>
                          _updateView(() => _snapToGrid = !_snapToGrid),
                    ),
                    const SizedBox(width: 5),
                    _tool(
                      tr('Snap to objects'),
                      selected: _snapToAlignment,
                      onPressed: () => _updateView(
                        () => _snapToAlignment = !_snapToAlignment,
                      ),
                    ),
                    const SizedBox(width: 5),
                    _tool(
                      tr('Show grid'),
                      selected: _showGrid,
                      onPressed: () =>
                          _updateView(() => _showGrid = !_showGrid),
                    ),
                    VerticalDivider(
                      indent: 9,
                      endIndent: 9,
                      color: _colors.outlineVariant,
                    ),
                    if (box.maxWidth >= 720)
                      for (final (alignment, icon, label) in _alignments)
                        _icon(
                          icon,
                          label,
                          canAlign ? () => _alignSelected(alignment) : null,
                          size: 25,
                          iconSize: 15,
                        )
                    else
                      SizedBox.square(
                        dimension: 26,
                        child: PopupMenuButton<_Align>(
                          enabled: canAlign,
                          tooltip: tr('Align selected widgets'),
                          icon: const Icon(
                            Icons.align_horizontal_center,
                            size: 15,
                          ),
                          padding: EdgeInsets.zero,
                          onSelected: _alignSelected,
                          itemBuilder: (_) => [
                            for (final (value, _, label) in _alignments)
                              PopupMenuItem(value: value, child: Text(label)),
                          ],
                        ),
                      ),
                    const SizedBox(width: 7),
                    _tool(
                      tr('Canvas {p0} × {p1}', [canvas.width, canvas.height]),
                      icon: Icons.monitor_outlined,
                      onPressed: _changeCanvasSize,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 5),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: _colors.outlineVariant),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  _icon(
                    Icons.remove,
                    tr('Zoom out (Ctrl + wheel down)'),
                    zoom > .1 ? () => setZoom(zoom / 1.2) : null,
                    size: 26,
                    iconSize: 15,
                  ),
                  _tool(
                    fit
                        ? tr('Fit ({p0}%)', [(100 * zoom).round()])
                        : '${(100 * zoom).round()}%',
                    onPressed: () => setZoom(null),
                    tooltip: tr('Fit canvas to screen (Alt+/)'),
                    outline: false,
                  ),
                  _icon(
                    Icons.add,
                    tr('Zoom in (Ctrl + wheel up)'),
                    zoom < 4 ? () => setZoom(zoom * 1.2) : null,
                    size: 26,
                    iconSize: 15,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            if (box.maxWidth >= 900)
              _tool(
                tr('Preview {p0} × {p1}', [
                  _phoneSize.width.round(),
                  _phoneSize.height.round(),
                ]),
                icon: Icons.smartphone_outlined,
                onPressed: _changePhoneSize,
              )
            else
              _icon(
                Icons.smartphone_outlined,
                tr('Phone preview size'),
                _changePhoneSize,
                size: 28,
              ),
          ],
        ),
      ),
    );
  }

  Widget _properties(Panel panel, CanvasSize canvas) {
    final hasSelection = _selection.isNotEmpty;
    final selected = _selected;
    return Column(
      children: [
        Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: _colors.outlineVariant)),
          ),
          child: Row(
            children: [
              Icon(
                hasSelection ? Icons.tune : Icons.space_dashboard_outlined,
                size: 16,
                color: _colors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hasSelection
                      ? tr('Widget properties')
                      : tr('Panel properties'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _colors.onSurface,
                  ),
                ),
              ),
              _badge(
                hasSelection
                    ? tr('Selected {p0}', [_selection.length])
                    : tr('Widgets {p0}', [panel.widgets.length]),
              ),
            ],
          ),
        ),
        Expanded(
          child: selected != null
              ? EditorInspector(
                  key: ValueKey('widget-${selected.id}-$_selectionVersion'),
                  item: selected,
                  canvas: canvas,
                  onRadiusDrag: (active) => _radiusDrag = active
                      ? (id: selected.id, draft: null)
                      : null,
                  palette: _dashboardPalette,
                  onChanged: _replaceWidget,
                  onImage: () => _image(selected),
                  onAction: () => _action(selected),
                  livePreviewEnabled: _frozenPreview == null,
                  webViewPreviewActive:
                      _webViewPreview?.widgetId == selected.id,
                  onWebViewPreview: () => _toggleWebViewPreview(selected),
                  onAudioDevices: !_busy
                      ? () => _editAudioDevices(
                          kind: selected.type == 'audioInputs'
                              ? AudioDeviceKind.input
                              : AudioDeviceKind.output,
                        )
                      : null,
                  discordCatalog: (args) =>
                      widget.rpc.request('editor.discord.catalog', args),
                  obsCatalog: () => widget.rpc.request('editor.obs.catalog'),
                  legacyFavoriteName:
                      switch (_states['discord']?['favoriteSound']) {
                        {'name': final String name} => name,
                        _ => null,
                      },
                )
              : hasSelection
              ? _selectionInspector()
              : _panelProperties(panel, canvas),
        ),
      ],
    );
  }

  Widget _panelProperties(Panel panel, CanvasSize canvas) {
    final items = panel.widgets;
    return ListView(
      key: ValueKey('properties-${panel.id}'),
      padding: const EdgeInsets.all(13),
      children: [
        _propertyLabel(
          tr('Panel name'),
          '${panel.displayTitle.characters.length}/48',
        ),
        const SizedBox(height: 5),
        _smallField(
          key: ValueKey('title-${panel.id}-$_selectionVersion-$deckLanguage'),
          initialValue: panel.displayTitle,
          hint: tr('Panel name'),
          limit: 48,
          onChanged: _rename,
        ),
        const SizedBox(height: 20),
        EditorColorControl(
          label: tr('Canvas background'),
          color: _canvasBackground,
          palette: _dashboardPalette,
          onChanged: _changeBackground,
        ),
        const SizedBox(height: 22),
        _propertyLabel(tr('Grid spacing'), '${_gridSpacing}px'),
        const SizedBox(height: 6),
        _segments([
          for (final spacing in [8, 16, 32])
            (
              null,
              '${spacing}px',
              _gridSpacing == spacing,
              () => _updateView(() => _gridSpacing = spacing),
            ),
        ]),
        const SizedBox(height: 20),
        Container(
          decoration: BoxDecoration(
            color: _colors.surfaceContainer,
            border: Border.all(color: _colors.outlineVariant),
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Column(
            children: [
              _propertyLabel(tr('Widget count'), tr('{p0}', [items.length])),
              const SizedBox(height: 7),
              _propertyLabel(
                tr('Visible / locked'),
                '${items.where((item) => !item.layer.hidden).length} / ${items.where((item) => item.layer.locked).length}',
              ),
              const SizedBox(height: 7),
              _propertyLabel(
                tr('Resolution'),
                '${canvas.width} × ${canvas.height}',
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          tr('Panel presets'),
          style: TextStyle(
            color: _colors.onSurfaceVariant,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            _tool(
              tr('Save preset'),
              icon: Icons.bookmark_add_outlined,
              onPressed: _canArchive ? _savePanelPreset : null,
            ),
            _tool(
              tr('Presets'),
              icon: Icons.folder_open,
              onPressed: _busy ? null : _showPanelPresets,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            _tool(
              _copyingActions ? tr('Copying') : tr('Duplicate panel'),
              icon: Icons.copy_outlined,
              onPressed: _duplicatePanel,
            ),
            _tool(
              tr('Delete panel'),
              icon: Icons.delete_outline,
              onPressed: () => _removePanel(_panel),
              danger: true,
            ),
          ],
        ),
      ],
    );
  }

  Widget _icon(
    IconData icon,
    String label,
    VoidCallback? onPressed, {
    double size = 30,
    double iconSize = 17,
  }) => SizedBox.square(
    dimension: size,
    child: IconButton(
      onPressed: onPressed,
      tooltip: label,
      padding: EdgeInsets.zero,
      iconSize: iconSize,
      style: IconButton.styleFrom(
        foregroundColor: _colors.onSurfaceVariant,
        disabledForegroundColor: _colors.onSurface.withValues(alpha: .38),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon),
    ),
  );

  Widget _tool(
    String label, {
    IconData? icon,
    String? tooltip,
    Color? dot,
    bool? selected,
    bool outline = true,
    bool danger = false,
    required VoidCallback? onPressed,
  }) {
    final foreground = danger
        ? _colors.error
        : selected == true
        ? _colors.onPrimaryContainer
        : _colors.onSurface;
    final content = SizedBox(
      height: 28,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          foregroundColor: foreground,
          backgroundColor: selected == true
              ? _colors.primaryContainer
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(dot == null ? 7 : 16),
          ),
          side: outline
              ? BorderSide(
                  color: danger
                      ? _colors.error.withValues(alpha: .45)
                      : selected == true
                      ? _colors.primaryContainer
                      : _colors.outlineVariant,
                )
              : null,
          textStyle: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot != null) ...[
              Icon(Icons.circle, color: dot, size: 9),
              const SizedBox(width: 6),
            ],
            if (icon != null && dot == null) ...[
              Icon(icon, size: 14),
              const SizedBox(width: 4),
            ] else if (selected == true && dot == null) ...[
              const Icon(Icons.check_rounded, size: 13),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (icon != null && dot != null) ...[
              const SizedBox(width: 6),
              Icon(icon, size: 14),
            ],
          ],
        ),
      ),
    );
    return tooltip == null
        ? content
        : Tooltip(message: tooltip, child: content);
  }

  Widget _badge(String label, {bool active = false}) => DecoratedBox(
    decoration: BoxDecoration(
      color: active
          ? _colors.primaryContainer
          : _colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          color: active ? _colors.onPrimaryContainer : _colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );

  Widget _segments(List<(IconData?, String, bool, VoidCallback)> segments) =>
      Container(
        height: 36,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: _colors.surfaceContainerHigh,
          border: Border.all(color: _colors.outlineVariant),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            for (final (icon, label, selected, onSelect) in segments)
              Expanded(
                child: Semantics(
                  selected: selected,
                  child: TextButton(
                    onPressed: onSelect,
                    style: TextButton.styleFrom(
                      backgroundColor: selected
                          ? _colors.surfaceContainerLowest
                          : Colors.transparent,
                      foregroundColor: selected
                          ? _colors.primary
                          : _colors.onSurfaceVariant,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, size: 14),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _smallField({
    Key? key,
    TextEditingController? controller,
    String? initialValue,
    required String hint,
    IconData? icon,
    Widget? suffix,
    int? limit,
    ValueChanged<String>? onChanged,
  }) => TextFormField(
    key: key,
    controller: controller,
    initialValue: initialValue,
    maxLength: limit,
    style: TextStyle(fontSize: 12, color: _colors.onSurface),
    decoration: InputDecoration(
      hintText: hint,
      counterText: '',
      prefixIcon: icon == null ? null : Icon(icon, size: 15),
      prefixIconConstraints: const BoxConstraints(minWidth: 32),
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minWidth: 28),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      filled: true,
      fillColor: _colors.surfaceContainerLowest,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: _colors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: _colors.primary),
      ),
    ),
    onChanged: onChanged,
  );

  Widget _propertyLabel(String label, String value) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 12),
        ),
      ),
      Text(
        value,
        style: TextStyle(
          color: _colors.onSurface,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );

  Widget _statusBar(Widget child) => Container(
    height: 28,
    padding: const EdgeInsets.symmetric(horizontal: 9),
    decoration: BoxDecoration(
      color: _colors.surfaceContainer,
      border: Border(top: BorderSide(color: _colors.outlineVariant)),
    ),
    child: DefaultTextStyle(
      style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 10.5),
      child: child,
    ),
  );
}
