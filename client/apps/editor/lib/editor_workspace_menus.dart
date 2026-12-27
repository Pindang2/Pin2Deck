part of 'editor_workspace.dart';

List<(_Align, IconData, String)> get _alignments => [
  (_Align.left, Icons.align_horizontal_left, tr('Align left')),
  (_Align.centerX, Icons.align_horizontal_center, tr('Center horizontally')),
  (_Align.right, Icons.align_horizontal_right, tr('Align right')),
  (_Align.top, Icons.align_vertical_top, tr('Align top')),
  (_Align.centerY, Icons.align_vertical_center, tr('Center vertically')),
  (_Align.bottom, Icons.align_vertical_bottom, tr('Align bottom')),
];

extension _EditorWorkspaceMenus on _EditorWorkspaceState {
  Widget _withLayerMenu(Widget workspace) => Stack(
    fit: StackFit.expand,
    children: [
      workspace,
      // A point anchor lets clicks elsewhere in the workspace dismiss the menu.
      Positioned(
        top: 0,
        left: 0,
        child: MenuAnchor(
          key: _layerMenuKey,
          controller: _layerMenuController,
          childFocusNode: _workspaceFocus,
          menuChildren: _layerMenuController.isOpen
              ? switch (_canvasMenuPosition) {
                  final Offset at => _canvasMenuItems(at),
                  null => _layerMenuItems(),
                }
              : const [],
          child: const SizedBox.shrink(),
        ),
      ),
    ],
  );

  Widget _layerMenuButton() => Builder(
    builder: (context) => _icon(
      Icons.more_vert,
      tr('Layer actions'),
      _items.isEmpty && _clipboard == null
          ? null
          : () {
              final box = context.findRenderObject()! as RenderBox;
              _openLayerMenu(
                box.localToGlobal(box.size.bottomLeft(Offset.zero)),
              );
            },
      size: 28,
    ),
  );

  void _openLayerMenu(
    Offset position, {
    String? target,
    Offset? canvasPosition,
    bool groupHeader = false,
  }) {
    if (_busy || _active == null || _dragStart != null) return;
    final anchor = _layerMenuKey.currentContext?.findRenderObject();
    if (anchor is! RenderBox || !anchor.hasSize) return;

    _workspaceFocus.requestFocus();
    _updateView(() {
      _canvasMenuPosition = canvasPosition;
      if (target != null && (groupHeader || !_selection.contains(target))) {
        final group = expandGroupSelection(_items, {target});
        if (!_selection.containsAll(group)) _setSelection(group);
      }
    });
    _layerMenuController.open(position: anchor.globalToLocal(position));
  }

  List<Widget> _canvasMenuItems(Offset at) {
    final panelId = _active?.id;
    VoidCallback inPanel(VoidCallback action) => () {
      if (!_busy && panelId != null && panelId == _active?.id) action();
    };

    return [
      SubmenuButton(
        leadingIcon: const Icon(Icons.widgets_outlined, size: 18),
        menuChildren: [
          for (final category in widgetCategories.entries)
            SubmenuButton(
              menuChildren: [
                for (final widget in category.value.entries)
                  MenuItemButton(
                    leadingIcon: Icon(_layerIcon(widget.key), size: 18),
                    onPressed: inPanel(() => _addWidget(widget.key, at: at)),
                    child: Text(widget.value),
                  ),
              ],
              child: Text(category.key),
            ),
        ],
        child: Text(tr('Add widget')),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.content_paste, size: 18),
        onPressed: _canPaste ? inPanel(() => unawaited(_paste(at: at))) : null,
        child: Text(tr('Paste')),
      ),
    ];
  }

  List<Widget> _layerMenuItems() {
    final selected = _items.where((item) => _selection.contains(item.id));
    final hasSelection = selected.isNotEmpty;
    final allLocked =
        hasSelection && selected.every((item) => item.layer.locked);
    final allHidden =
        hasSelection && selected.every((item) => item.layer.hidden);
    final movable = _movable;
    final movableIds = {for (final item in movable) item.id};
    final canChange = movableIds.isNotEmpty;
    final canPaste = _canPaste;
    final button = _selected;
    final panelId = _active?.id;
    final selection = _selection;
    final orders = [
      (
        LayerMove.front,
        tr('Bring to front'),
        LogicalKeyboardKey.bracketRight,
        true,
      ),
      (
        LayerMove.forward,
        tr('Bring forward'),
        LogicalKeyboardKey.bracketRight,
        false,
      ),
      (
        LayerMove.backward,
        tr('Send backward'),
        LogicalKeyboardKey.bracketLeft,
        false,
      ),
      (
        LayerMove.back,
        tr('Send to back'),
        LogicalKeyboardKey.bracketLeft,
        true,
      ),
    ];

    MenuItemButton item(
      String title,
      IconData? icon,
      VoidCallback? action, {
      MenuSerializableShortcut? shortcut,
      bool autofocus = false,
    }) => MenuItemButton(
      onPressed: action == null
          ? null
          : () {
              if (_busy ||
                  panelId != _active?.id ||
                  !setEquals(selection, _selection)) {
                return;
              }
              action();
            },
      leadingIcon: icon == null ? null : Icon(icon, size: 18),
      shortcut: shortcut,
      autofocus: autofocus,
      child: Text(title),
    );

    return [
      item(
        tr('Cut'),
        Icons.content_cut,
        canChange ? () => _copySelection(cut: true) : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyX, control: true),
      ),
      item(
        tr('Copy'),
        Icons.content_copy,
        hasSelection ? _copySelection : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyC, control: true),
        autofocus: hasSelection,
      ),
      item(
        tr('Paste'),
        Icons.content_paste,
        canPaste ? () => unawaited(_paste()) : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyV, control: true),
        autofocus: !hasSelection && canPaste,
      ),
      item(
        tr('Duplicate'),
        Icons.copy_all_outlined,
        canChange ? () => unawaited(_duplicateSelectedWidgets()) : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyD, control: true),
      ),
      item(
        tr('Select all'),
        Icons.select_all,
        _items.isNotEmpty ? _selectAllWidgets : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyA, control: true),
        autofocus: !hasSelection && !canPaste,
      ),
      const Divider(height: 9),
      SubmenuButton(
        leadingIcon: const Icon(Icons.layers_outlined, size: 18),
        menuChildren: [
          if (canChange && movable.length < _items.length)
            for (final (move, label, key, shift) in orders)
              item(
                label,
                null,
                listEquals(_items, moveLayers(_items, movableIds, move))
                    ? null
                    : () => _moveSelected(move),
                shortcut: SingleActivator(key, control: true, shift: shift),
              ),
        ],
        child: Text(tr('Layer order')),
      ),
      SubmenuButton(
        leadingIcon: const Icon(Icons.align_horizontal_center, size: 18),
        menuChildren: [
          if (_alignTargets().length > 1)
            for (final (alignment, icon, label) in _alignments)
              item(label, icon, () => _alignSelected(alignment)),
        ],
        child: Text(tr('Alignment')),
      ),
      item(
        tr('Group'),
        Icons.group_work_outlined,
        _canGroup(movable) ? _groupSelected : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyG, control: true),
      ),
      item(
        tr('Ungroup'),
        Icons.layers_clear_outlined,
        _canUngroup ? _ungroupSelected : null,
        shortcut: const SingleActivator(
          LogicalKeyboardKey.keyG,
          control: true,
          shift: true,
        ),
      ),
      const Divider(height: 9),
      item(
        allLocked ? tr('Unlock') : tr('Lock'),
        allLocked ? Icons.lock_open_outlined : Icons.lock_outline,
        hasSelection
            ? () => _toggleLayers(_selection, visibility: false)
            : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyL, control: true),
      ),
      item(
        allHidden ? tr('Show') : tr('Hide'),
        allHidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        hasSelection ? () => _toggleLayers(_selection, visibility: true) : null,
      ),
      if (button?.type == 'button')
        item(
          tr('Configure button actions'),
          Icons.touch_app_outlined,
          () => unawaited(_action(button!)),
        ),
      const Divider(height: 9),
      item(
        tr('Delete'),
        Icons.delete_outline,
        canChange ? _deleteSelected : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.delete),
      ),
    ];
  }
}
