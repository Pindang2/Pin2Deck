part of 'panel_audio.dart';

enum AudioMixerField {
  icon('App icon'),
  name('Name'),
  fader('Volume fader'),
  volume('Volume value'),
  mute('Mute button');

  const AudioMixerField(this._label);
  final String _label;
  String get label => tr(_label);
}

enum AudioOutputView {
  merged('Single list'),
  grouped('Group by device'),
  tabs('Tabs by device');

  const AudioOutputView(this._label);
  final String _label;
  String get label => tr(_label);
}

abstract final class AudioMixerLayout {
  static const viewKey = 'mixerView';
  static const fieldsKey = 'mixerFields';
  static const groupKey = 'groupByOutput';
  static const outputViewKey = 'mixerOutputView';
  static const hiddenOutputsKey = 'hiddenOutputDevices';

  static VolumeListView view(JsonObject style) =>
      VolumeListView.fromStorage(style[viewKey]);
  static AudioOutputView outputView(JsonObject style) =>
      AudioOutputView.values.asNameMap()[style[outputViewKey]] ??
      (style[groupKey] == true
          ? AudioOutputView.grouped
          : AudioOutputView.merged);

  static bool grouped(JsonObject style) =>
      outputView(style) == AudioOutputView.grouped;

  static Map<String, String> hiddenOutputs(JsonObject style) => {
    if (style[hiddenOutputsKey] case final JsonObject devices)
      for (final entry in devices.entries)
        if (entry.value case final String name) entry.key: name,
  };

  static Set<AudioMixerField> fields(JsonObject style) {
    final fields = style[fieldsKey];
    return {
      for (final field in AudioMixerField.values)
        if (fields is! List || fields.contains(field.name)) field,
    };
  }
}

typedef _Session = ({
  String id,
  String name,
  double volume,
  bool muted,
  String output,
  String? icon,
});

class _AudioMixer extends StatelessWidget {
  const _AudioMixer({
    required this.outputs,
    required this.sessions,
    required this.style,
    required this.scale,
    required this.colors,
    required this.command,
    required this.icon,
  });

  final Map<String, String> outputs;
  final Object? sessions;
  final JsonObject style;
  final double scale;
  final ColorScheme colors;
  final bool Function(Command)? command;
  final Widget Function(String hash) icon;

  @override
  Widget build(BuildContext context) {
    final raw = sessions;
    final hidden = AudioMixerLayout.hiddenOutputs(style);
    final rows = <_Session>[
      if (raw is List)
        for (final row in raw)
          if (row case final JsonObject data)
            if (data case {
              'id': final String id,
              'name': final String name,
              'volume': final num volume,
              'muted': final bool muted,
              'outputId': final String output,
            } when volume.isFinite && !hidden.containsKey(output))
              (
                id: id,
                name: name == "System sounds" ? tr("System sounds") : name,
                volume: volume.toDouble().clamp(0, 1),
                muted: muted,
                output: output,
                icon: data['iconHash'] is String
                    ? data['iconHash'] as String
                    : null,
              ),
    ];
    final outputView = AudioMixerLayout.outputView(style);
    final groups = <String, List<_Session>>{};
    final counts = <String, int>{};
    for (final row in rows) {
      groups.putIfAbsent(row.output, () => []).add(row);
      counts.update(row.name, (value) => value + 1, ifAbsent: () => 1);
    }
    final devices = {
      for (final device in outputs.entries)
        if (!hidden.containsKey(device.key)) device.key: device.value,
      for (final id in groups.keys)
        if (!outputs.containsKey(id)) id: tr('Unknown output device'),
    };
    if (rows.isEmpty &&
        (outputView != AudioOutputView.tabs || devices.isEmpty)) {
      return _empty(
        hidden.isEmpty
            ? tr('No active audio sessions.')
            : tr('No audio sessions to display.'),
      );
    }
    final view = AudioMixerLayout.view(style);
    final visible = AudioMixerLayout.fields(style);
    if (!view.allowsName) visible.remove(AudioMixerField.name);
    if (visible.isEmpty) return const SizedBox.shrink();
    Widget tile(_Session row, {required bool identifyOutput}) => _AudioRow(
      key: ValueKey(row.id),
      session: row,
      fields: visible,
      view: view,
      output: identifyOutput && (counts[row.name] ?? 0) > 1
          ? devices[row.output]
          : null,
      scale: scale,
      icon: row.icon == null || !visible.contains(AudioMixerField.icon)
          ? null
          : icon(row.icon!),
      command: command,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        SliverChildBuilderDelegate entries(
          List<_Session> group,
          bool identifyOutput,
        ) => _delegate(
          group,
          (row) => tile(row, identifyOutput: identifyOutput),
        );
        Widget faders(List<_Session> group, bool identifyOutput) =>
            ListView.custom(
              padding: EdgeInsets.zero,
              scrollDirection: Axis.horizontal,
              itemExtent: math.max(44, 80 * scale),
              childrenDelegate: entries(group, identifyOutput),
            );
        Widget section(List<_Session> group, {bool identifyOutput = false}) =>
            switch (view) {
              VolumeListView.vertical => SliverToBoxAdapter(
                child: SizedBox(
                  height: math.min(
                    320 * scale,
                    math.max(190 * scale, constraints.maxHeight * .8),
                  ),
                  child: faders(group, identifyOutput),
                ),
              ),
              VolumeListView.grid => SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: (constraints.maxWidth / (255 * scale))
                      .floor()
                      .clamp(1, 6),
                  crossAxisSpacing: 10 * scale,
                  mainAxisSpacing: 10 * scale,
                  mainAxisExtent: _stackedHeight(visible, scale),
                ),
                delegate: entries(group, identifyOutput),
              ),
              VolumeListView.list ||
              VolumeListView.expanded => SliverFixedExtentList(
                itemExtent: view == VolumeListView.list
                    ? 76 * scale
                    : _stackedHeight(visible, scale),
                delegate: entries(group, identifyOutput),
              ),
            };
        Widget list(List<_Session> rows, {required bool identifyOutput}) {
          if (rows.isEmpty) return _empty(tr('No active audio sessions.'));
          if (view == VolumeListView.vertical)
            return faders(rows, identifyOutput);
          return CustomScrollView(
            slivers: [section(rows, identifyOutput: identifyOutput)],
          );
        }

        if (outputView == AudioOutputView.tabs) {
          return _AudioMixerTabs(
            devices: devices,
            height: math.min(constraints.maxHeight, math.max(36, 52 * scale)),
            scale: scale,
            colors: colors,
            content: (id) => list(
              id == null ? rows : groups[id] ?? const [],
              identifyOutput: id == null,
            ),
          );
        }
        if (outputView == AudioOutputView.merged)
          return list(rows, identifyOutput: true);
        return CustomScrollView(
          slivers: [
            for (final id in devices.keys.where(groups.containsKey)) ...[
              SliverToBoxAdapter(
                key: ValueKey(('output heading', id)),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    8 * scale,
                    10 * scale,
                    8 * scale,
                    7 * scale,
                  ),
                  child: Text(
                    devices[id]!,
                    semanticsLabel: tr('Output device {p0}', [devices[id]]),
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 21 * scale,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              KeyedSubtree(
                key: ValueKey(('output sessions', id)),
                child: section(groups[id]!),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _empty(String message) => Align(
    alignment: Alignment.topLeft,
    child: Text(
      message,
      style: TextStyle(color: colors.onSurface, fontSize: 24 * scale),
    ),
  );

  SliverChildBuilderDelegate _delegate(
    List<_Session> rows,
    Widget Function(_Session) tile,
  ) {
    final indices = {for (final (index, row) in rows.indexed) row.id: index};
    return SliverChildBuilderDelegate(
      (_, index) => tile(rows[index]),
      childCount: rows.length,
      findChildIndexCallback: (key) =>
          key is ValueKey<String> ? indices[key.value] : null,
    );
  }
}

class _AudioMixerTabs extends StatefulWidget {
  const _AudioMixerTabs({
    required this.devices,
    required this.height,
    required this.scale,
    required this.colors,
    required this.content,
  });

  final Map<String, String> devices;
  final double height;
  final double scale;
  final ColorScheme colors;
  final Widget Function(String? device) content;

  @override
  State<_AudioMixerTabs> createState() => _AudioMixerTabsState();
}

class _AudioMixerTabsState extends State<_AudioMixerTabs> {
  String? _device;

  @override
  void didUpdateWidget(covariant _AudioMixerTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.devices.containsKey(_device)) _device = null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.height <= 0) return const SizedBox.shrink();
    final ids = <String?>[null, ...widget.devices.keys];
    final colors = widget.colors;
    return DefaultTabController(
      key: ValueKey(widget.devices.keys.join('\n')),
      length: ids.length,
      initialIndex: ids.indexOf(_device),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: widget.height,
            child: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: colors.primary,
              unselectedLabelColor: colors.onSurfaceVariant,
              indicatorColor: colors.primary,
              dividerColor: colors.outlineVariant,
              labelStyle: TextStyle(fontSize: math.max(12, 21 * widget.scale)),
              onTap: (index) => setState(() => _device = ids[index]),
              tabs: [
                for (final id in ids)
                  Tab(
                    height: widget.height,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(100, 235 * widget.scale),
                      ),
                      child: Text(
                        widget.devices[id] ?? tr('All'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: KeyedSubtree(
              key: ValueKey(_device),
              child: widget.content(_device),
            ),
          ),
        ],
      ),
    );
  }
}

bool _hasIdentity(Set<AudioMixerField> fields) =>
    fields.contains(AudioMixerField.name) ||
    fields.contains(AudioMixerField.icon);

bool _hasControls(Set<AudioMixerField> fields) =>
    fields.contains(AudioMixerField.fader) ||
    fields.contains(AudioMixerField.volume) ||
    fields.contains(AudioMixerField.mute);

double _stackedHeight(Set<AudioMixerField> fields, double scale) =>
    (14 + (_hasIdentity(fields) ? 57 : 0) + (_hasControls(fields) ? 59 : 0)) *
    scale;

class _AudioRow extends StatefulWidget {
  const _AudioRow({
    super.key,
    required this.session,
    required this.fields,
    required this.view,
    required this.output,
    required this.scale,
    required this.icon,
    required this.command,
  });

  final _Session session;
  final Set<AudioMixerField> fields;
  final VolumeListView view;
  final String? output;
  final double scale;
  final Widget? icon;
  final bool Function(Command)? command;

  @override
  State<_AudioRow> createState() => _AudioRowState();
}

class _AudioRowState extends State<_AudioRow> {
  Timer? _throttle;
  Timer? _settle;
  double? _drag;
  double? _waiting;

  bool _shows(AudioMixerField field) => widget.fields.contains(field);

  @override
  void didUpdateWidget(covariant _AudioRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final waiting = _waiting;
    if (waiting != null && (widget.session.volume - waiting).abs() < .006) {
      _waiting = null;
      _settle?.cancel();
    }
  }

  void _send(double volume) => widget.command?.call(
    Command(
      name: 'audio.volume',
      args: {'id': widget.session.id, 'volume': volume},
    ),
  );

  void _onSlide(double volume) {
    setState(() => _drag = volume);
    _throttle ??= Timer(const Duration(milliseconds: 90), () {
      _throttle = null;
      if (_drag case final volume?) _send(volume);
    });
  }

  void _onSlideEnd(double volume) {
    _throttle?.cancel();
    _throttle = null;
    _send(volume);
    setState(() {
      _drag = null;
      _waiting = volume;
    });
    _settle?.cancel();
    _settle = Timer(
      const Duration(seconds: 2),
      () => setState(() => _waiting = null),
    );
  }

  @override
  void dispose() {
    _throttle?.cancel();
    _settle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PanelControlColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = widget.scale;
        if (widget.view == VolumeListView.vertical) {
          final unit = math.min(scale, width / 65);
          final iconHeight = math.min(58 * unit, constraints.maxHeight * .28);
          final muteHeight = math.min(55 * unit, constraints.maxHeight * .28);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_shows(AudioMixerField.icon))
                SizedBox(
                  height: iconHeight,
                  child: Center(
                    child: _icon(colors, math.min(43 * unit, iconHeight)),
                  ),
                ),
              Expanded(child: _slider(unit, vertical: true)),
              if (_shows(AudioMixerField.mute))
                SizedBox(height: muteHeight, child: _mute(colors, unit, width)),
            ],
          );
        }
        final unit = math.min(scale, width / 268);
        if (widget.view == VolumeListView.list) {
          return Row(
            children: [
              if (_shows(AudioMixerField.name))
                if (_hasControls(widget.fields))
                  SizedBox(
                    width: math.min(298 * scale, width * .40),
                    child: _identity(colors, unit),
                  )
                else
                  Expanded(child: _identity(colors, unit))
              else if (_shows(AudioMixerField.icon))
                _icon(colors, 38 * unit),
              if (_hasControls(widget.fields))
                Expanded(child: _controls(colors, unit)),
            ],
          );
        }
        final content = Padding(
          padding: EdgeInsets.all(7 * unit),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_hasIdentity(widget.fields))
                Expanded(flex: 57, child: _identity(colors, unit)),
              if (_hasControls(widget.fields))
                Expanded(flex: 59, child: _controls(colors, unit)),
            ],
          ),
        );
        if (widget.view == VolumeListView.expanded) return content;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10 * scale),
            color: colors.onSurface.withValues(alpha: .055),
          ),
          child: content,
        );
      },
    );
  }

  Widget _identity(ColorScheme colors, double unit) => Row(
    children: [
      if (_shows(AudioMixerField.icon)) ...[
        _icon(colors, 38 * unit),
        SizedBox(width: 13 * unit),
      ],
      if (_shows(AudioMixerField.name))
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.session.name,
                style: TextStyle(color: colors.onSurface, fontSize: 24 * unit),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
              if (widget.output case final output?)
                Text(
                  output,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 17 * unit,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
            ],
          ),
        ),
    ],
  );

  Widget _controls(ColorScheme colors, double unit) => Row(
    children: [
      Expanded(child: _slider(unit)),
      if (_shows(AudioMixerField.mute)) _mute(colors, unit, 62 * unit),
    ],
  );

  Widget _slider(double unit, {bool vertical = false}) => PanelVolumeSlider(
    value: _drag ?? _waiting ?? widget.session.volume,
    label: tr('{p0} volume', [widget.session.name]),
    scale: unit,
    valueWidth: 76 * unit,
    showValue: _shows(AudioMixerField.volume),
    showTrack: _shows(AudioMixerField.fader),
    vertical: vertical,
    onChanged: widget.command == null ? null : _onSlide,
    onChangeEnd: widget.command == null ? null : _onSlideEnd,
  );

  Widget _icon(ColorScheme colors, double size) => Tooltip(
    message: widget.session.name,
    child: SizedBox.square(
      dimension: size,
      child:
          widget.icon ??
          Icon(Icons.apps, size: size * .82, color: colors.primary),
    ),
  );

  Widget _mute(ColorScheme colors, double unit, double width) => SizedBox(
    width: width,
    child: IconButton(
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      tooltip:
          '${widget.session.name} ${widget.session.muted ? tr('Unmute') : tr('Mute')}',
      color: colors.primary,
      iconSize: 31 * unit,
      onPressed: widget.command == null
          ? null
          : () => widget.command!(
              Command(
                name: 'audio.mute',
                args: {'id': widget.session.id, 'muted': !widget.session.muted},
              ),
            ),
      icon: Icon(widget.session.muted ? Icons.volume_off : Icons.volume_up),
    ),
  );
}
