import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

class DashboardHeader extends StatefulWidget {
  const DashboardHeader({
    super.key,
    required this.connection,
    required this.panels,
    this.profileText = tr,
    required this.selected,
    required this.onSelect,
    required this.onConnection,
    required this.onSettings,
    this.onTogglePan,
    this.panOnly = false,
    this.palette,
  });

  final HostConnection connection;
  final List<Panel> panels;
  final String Function(String) profileText;
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback? onConnection;
  final VoidCallback? onSettings;
  final VoidCallback? onTogglePan;
  final bool panOnly;
  final DashboardPalette? palette;

  @override
  State<DashboardHeader> createState() => _DashboardHeaderState();
}

class _DashboardHeaderState extends State<DashboardHeader> {
  static final _headerActionStyle = IconButton.styleFrom(
    minimumSize: const Size(34, 44),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  ColorScheme get _colors =>
      (widget.palette ?? DashboardPalette.classic).scheme;
  final _selectedTab = GlobalKey();
  Orientation? _orientation;

  void _showSelectedTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_selectedTab.currentContext case final selected?) {
        Scrollable.ensureVisible(selected, alignment: .5);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.orientationOf(context);
    if (orientation != _orientation) {
      _orientation = orientation;
      _showSelectedTab();
    }
  }

  @override
  void didUpdateWidget(DashboardHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected ||
        oldWidget.panels != widget.panels) {
      _showSelectedTab();
    }
  }

  @override
  Widget build(BuildContext context) {
    final portrait = _orientation == Orientation.portrait;
    return Material(
      color: _colors.surfaceContainerLow,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _colors.outlineVariant)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  if (portrait)
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: _wordmark(),
                      ),
                    )
                  else
                    _wordmark(),
                  StreamBuilder<HostConnectionStatus>(
                    stream: widget.connection.changes,
                    initialData: widget.connection.status,
                    builder: (context, snapshot) {
                      final status = snapshot.data ?? widget.connection.status;
                      return Semantics(
                        key: ValueKey('host-status-${status.name}'),
                        value: status.label,
                        liveRegion: true,
                        child: IconButton(
                          tooltip: tr('Host connection'),
                          onPressed: widget.onConnection,
                          style: _headerActionStyle,
                          iconSize: 19,
                          icon: Badge(
                            smallSize: 6,
                            offset: const Offset(2, -2),
                            backgroundColor: switch (status) {
                              HostConnectionStatus.connected => _colors.primary,
                              HostConnectionStatus.reconnecting =>
                                _colors.tertiary,
                              HostConnectionStatus.disconnected =>
                                _colors.outline,
                            },
                            child: Icon(
                              Icons.link,
                              color: _colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  IconButton(
                    tooltip: tr('App settings'),
                    onPressed: widget.onSettings,
                    style: _headerActionStyle,
                    iconSize: 19,
                    icon: const Icon(Icons.settings_outlined),
                  ),
                  if (widget.onTogglePan != null)
                    IconButton(
                      tooltip: widget.panOnly
                          ? tr('Return to widget controls')
                          : tr('Pan mode'),
                      onPressed: widget.onTogglePan,
                      isSelected: widget.panOnly,
                      iconSize: 19,
                      icon: const Icon(Icons.open_with),
                      selectedIcon: Icon(
                        Icons.touch_app_outlined,
                        color: _colors.primary,
                      ),
                    ),
                  if (!portrait) Expanded(child: _tabs(MainAxisAlignment.end)),
                ],
              ),
            ),
            if (portrait && widget.panels.isNotEmpty)
              _tabs(MainAxisAlignment.start),
          ],
        ),
      ),
    );
  }

  Widget _wordmark() => Padding(
    padding: const EdgeInsetsDirectional.only(start: 12, end: 12),
    child: Pin2DeckWordmark(color: _colors.onSurface),
  );

  Widget _tabs(MainAxisAlignment alignment) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: constraints.maxWidth),
        child: Row(
          mainAxisAlignment: alignment,
          children: [
            for (var i = 0; i < widget.panels.length; i++) _tab(i),
            const SizedBox(width: 6),
          ],
        ),
      ),
    ),
  );

  Widget _tab(int index) {
    final selected = index == widget.selected;
    return Semantics(
      key: selected ? _selectedTab : null,
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () => widget.onSelect(index),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, maxWidth: 152),
          child: SizedBox(
            height: 44,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: selected ? _colors.primary : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9),
                child: Align(
                  widthFactor: 1,
                  child: Text(
                    widget.panels[index].titleFor(widget.profileText),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected
                          ? _colors.onSurface
                          : _colors.onSurfaceVariant,
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
