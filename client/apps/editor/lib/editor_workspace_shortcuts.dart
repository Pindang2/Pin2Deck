part of 'editor_workspace.dart';

extension _EditorWorkspaceShortcuts on _EditorWorkspaceState {
  KeyEventResult _workspaceShortcut(FocusNode node, KeyEvent event) {
    final stage = _stageKey.currentState;
    if (event is KeyUpEvent && event.logicalKey == LogicalKeyboardKey.space) {
      stage?.setSpaceHeld(false);
    }
    if (event is KeyUpEvent && _nudgeRun?.key == event.physicalKey) {
      _nudgeRun = null;
    }
    if (_busy ||
        _layerMenuController.isOpen ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    const fit = SingleActivator(
      LogicalKeyboardKey.slash,
      alt: true,
      includeRepeats: false,
    );
    if (stage != null && fit.accepts(event, keyboard)) {
      stage.fitToScreen();
      return KeyEventResult.handled;
    }
    if (keyboard.isAltPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final control = keyboard.isControlPressed;
    final shift = keyboard.isShiftPressed;
    final key = event.logicalKey;
    final repeat = event is KeyRepeatEvent;
    if (control && !shift && key == LogicalKeyboardKey.keyS) {
      if (!repeat && _canSave) unawaited(_save());
      return KeyEventResult.handled;
    }

    final redo =
        control &&
        (shift
            ? key == LogicalKeyboardKey.keyZ
            : key == LogicalKeyboardKey.keyY);
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null &&
        (focus.widget is EditableText ||
            focus.findAncestorWidgetOfExactType<EditableText>() != null)) {
      if (!repeat && redo) {
        Actions.maybeInvoke(
          focus,
          const RedoTextIntent(SelectionChangedCause.keyboard),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_dragStart != null) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.space &&
        !control &&
        !shift &&
        stage != null &&
        (node.hasPrimaryFocus || stage.pointerOnCanvas)) {
      if (!repeat) stage.setSpaceHeld(true);
      return KeyEventResult.handled;
    }
    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, -1),
      LogicalKeyboardKey.arrowDown => const Offset(0, 1),
      _ => null,
    };
    if (!control && direction != null && _movable.isNotEmpty) {
      _nudgeSelection(direction * (shift ? 10 : 1), event);
      return KeyEventResult.handled;
    }
    if (repeat) return KeyEventResult.ignored;

    final VoidCallback? action = switch ((key, control, shift)) {
      (LogicalKeyboardKey.keyZ, true, false) => () => _stepHistory(redo: false),
      (LogicalKeyboardKey.keyY, true, false) ||
      (LogicalKeyboardKey.keyZ, true, true) => () => _stepHistory(redo: true),
      (LogicalKeyboardKey.keyA, true, false) when _active != null =>
        _selectAllWidgets,
      (LogicalKeyboardKey.keyC, true, false) when _selection.isNotEmpty =>
        _copySelection,
      (LogicalKeyboardKey.keyX, true, false) when _movable.isNotEmpty =>
        () => _copySelection(cut: true),
      (LogicalKeyboardKey.keyV, true, false)
          when _canPaste && _active != null =>
        () => unawaited(_paste()),
      (LogicalKeyboardKey.keyD, true, false) when _movable.isNotEmpty =>
        () => unawaited(_duplicateSelectedWidgets()),
      (LogicalKeyboardKey.keyN, true, false) when _draft != null =>
        () => unawaited(_addPanel()),
      (LogicalKeyboardKey.keyG, true, false) => _groupSelected,
      (LogicalKeyboardKey.keyG, true, true) => _ungroupSelected,
      (LogicalKeyboardKey.keyL, true, false) when _selection.isNotEmpty =>
        () => _toggleLayers(_selection, visibility: false),
      (
        LogicalKeyboardKey.bracketRight || LogicalKeyboardKey.braceRight,
        true,
        _,
      )
          when _movable.isNotEmpty =>
        () => _moveSelected(shift ? LayerMove.front : LayerMove.forward),
      (LogicalKeyboardKey.bracketLeft || LogicalKeyboardKey.braceLeft, true, _)
          when _movable.isNotEmpty =>
        () => _moveSelected(shift ? LayerMove.back : LayerMove.backward),
      (LogicalKeyboardKey.delete, false, false) when _movable.isNotEmpty =>
        _deleteSelected,
      (LogicalKeyboardKey.escape, false, false) when _selection.isNotEmpty =>
        () => _updateView(() => _setSelection(const {})),
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  void _selectAllWidgets() {
    final visible = {
      for (final item in _items)
        if (!item.layer.hidden) item.id,
    };
    final editable = movableLayers(
      _items,
      expandGroupSelection(_items, visible),
    );
    final ids = expandGroupSelection(_items, {
      for (final item in editable) item.id,
    });
    _updateView(() => _setSelection(ids));
  }

  void _nudgeSelection(Offset offset, KeyEvent event) {
    final items = _movable;
    final before = selectionRect(items)!;
    final after = dragBounds(
      start: before,
      offset: offset,
      canvas: _draft!.canvas,
      neighbors: const [],
      resize: false,
      grid: false,
      alignmentTolerance: 0,
      minimumSize: Size.zero,
    ).bounds;
    if (before == after) return;

    final ids = {for (final item in items) item.id};
    final continuing =
        event is KeyRepeatEvent &&
        _nudgeRun ==
            (key: event.physicalKey, draft: _draft, selection: _selection);
    _changeWidgets(
      [
        for (final item in _items)
          if (ids.contains(item.id))
            item.copyWith(
              bounds: transformWidget(
                item.bounds,
                before,
                after,
                resize: false,
              ),
            )
          else
            item,
      ],
      refreshBindings: false,
      record: !continuing,
    );
    _nudgeRun = (key: event.physicalKey, draft: _draft, selection: _selection);
  }
}
