part of 'panel_discord.dart';

class _DiscordMembers extends StatelessWidget {
  _DiscordMembers({
    required this.fields,
    required this.style,
    required this.colors,
    required this.scale,
    required this.onVolume,
  }) : visible = DiscordMemberLayout.fields(
         style,
       ).where(DiscordMemberLayout.view(style).allows).toSet();

  final JsonObject fields;
  final JsonObject style;
  final ColorScheme colors;
  final double scale;
  final void Function(String id, double value)? onVolume;
  final Set<DiscordMemberField> visible;

  bool _shows(DiscordMemberField field) => visible.contains(field);
  bool get _hasIdentity =>
      _shows(DiscordMemberField.name) ||
      _shows(DiscordMemberField.avatar) ||
      _shows(DiscordMemberField.status);
  bool get _hasVolume =>
      _shows(DiscordMemberField.fader) || _shows(DiscordMemberField.volume);

  @override
  Widget build(BuildContext context) {
    final entries = fields['members'];
    final members = entries is List
        ? entries
              .whereType<JsonObject>()
              .where(
                (member) => member['id'] is String && member['name'] is String,
              )
              .toList()
        : const <JsonObject>[];
    final view = DiscordMemberLayout.view(style);
    return LayoutBuilder(
      builder: (context, constraints) {
        final headerHeight = math.min(45 * scale, constraints.maxHeight);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: constraints.maxWidth,
              height: headerHeight,
              child: FittedBox(
                alignment: Alignment.topLeft,
                fit: BoxFit.scaleDown,
                child: Text(
                  tr('Participants ({p0})', [members.length]),
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 29 * scale,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if ((_hasIdentity || _hasVolume) && members.isNotEmpty)
              Expanded(child: _memberView(view, members, constraints.maxWidth)),
          ],
        );
      },
    );
  }

  Widget _memberView(
    DiscordMemberView view,
    List<JsonObject> members,
    double width,
  ) {
    final positions = {
      for (final (index, member) in members.indexed) member['id']: index,
    };
    int? memberIndex(Key key) =>
        key is ValueKey<String> ? positions[key.value] : null;
    if (view == DiscordMemberView.vertical) {
      return ListView.builder(
        key: const ValueKey(DiscordMemberView.vertical),
        padding: EdgeInsets.zero,
        scrollDirection: Axis.horizontal,
        itemExtent: math.max(44, 76 * scale),
        itemCount: members.length,
        findChildIndexCallback: memberIndex,
        itemBuilder: (_, index) => _vertical(members[index]),
      );
    }
    final stackedHeight =
        ((_hasIdentity ? 52 : 0) + (_hasVolume ? 62 : 0) + 12) * scale;
    Widget stacked(int index, {required bool card}) {
      final member = members[index];
      return LayoutBuilder(
        key: ValueKey(member['id'] as String),
        builder: (context, constraints) {
          final gap = math.min(12 * scale, constraints.maxWidth / 8);
          final unit = _columnScale(
            constraints.maxWidth - 2 * gap,
            math.max(_identityWidth, _valueWidth),
          );
          final content = Padding(
            padding: EdgeInsets.symmetric(horizontal: gap, vertical: 6 * scale),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_hasIdentity)
                  SizedBox(height: 52 * scale, child: _identity(member, unit)),
                if (_hasVolume) Expanded(child: _volume(member, unit)),
              ],
            ),
          );
          if (!card) return content;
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

    if (view == DiscordMemberView.grid) {
      return GridView.builder(
        padding: EdgeInsets.zero,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: (width / (235 * scale)).floor().clamp(1, 6),
          crossAxisSpacing: 10 * scale,
          mainAxisSpacing: 10 * scale,
          mainAxisExtent: stackedHeight,
        ),
        itemCount: members.length,
        findChildIndexCallback: memberIndex,
        itemBuilder: (_, index) => stacked(index, card: true),
      );
    }
    final inline = view == DiscordMemberView.list;
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemExtent: inline ? 77 * scale : stackedHeight,
      itemCount: members.length,
      findChildIndexCallback: memberIndex,
      itemBuilder: (_, index) =>
          inline ? _inline(members[index], width) : stacked(index, card: false),
    );
  }

  double get _identityWidth =>
      (_shows(DiscordMemberField.status) ? 44.0 : 0) +
      (_shows(DiscordMemberField.avatar) ? 54.0 : 0);

  double get _valueWidth => _shows(DiscordMemberField.volume) ? 62 : 0;

  double _columnScale(double width, double fixedWidth) =>
      math.min(scale, width / (2 * math.max(34.0, fixedWidth)));

  Widget _inline(JsonObject member, double width) {
    final unit = _columnScale(width, _identityWidth + _valueWidth);
    final hasName = _shows(DiscordMemberField.name);
    final valueWidth = _valueWidth * unit;
    final faderWidth = _shows(DiscordMemberField.fader)
        ? (width - (_identityWidth + _valueWidth) * unit) *
              DiscordMemberLayout.sliderWidthPercent(style) /
              100
        : 0.0;
    final volumeWidth = !_shows(DiscordMemberField.fader)
        ? math.min(92 * unit, width / 2)
        : faderWidth + valueWidth;
    return Row(
      key: ValueKey(member['id'] as String),
      children: [
        if (hasName)
          Expanded(child: _identity(member, unit))
        else if (_hasIdentity)
          _identity(member, unit),
        if (_hasVolume && hasName)
          SizedBox(width: volumeWidth, child: _volume(member, unit)),
        if (_hasVolume && !hasName) Expanded(child: _volume(member, unit)),
      ],
    );
  }

  Widget _vertical(JsonObject member) => LayoutBuilder(
    key: ValueKey(member['id'] as String),
    builder: (context, constraints) {
      final unit = math.min(scale, constraints.maxWidth / 64);
      final identityHeight = math.min(66 * unit, constraints.maxHeight * .4);
      final avatarSize = math.min(identityHeight, 53 * unit);
      final showAvatar = _shows(DiscordMemberField.avatar);
      final showStatus = _shows(DiscordMemberField.status);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showAvatar || showStatus)
            SizedBox(
              height: identityHeight,
              child: Center(
                child: showAvatar
                    ? Stack(
                        children: [
                          _avatar(member, avatarSize),
                          if (showStatus)
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: colors.surface,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.all(2 * unit),
                                  child: _status(member, avatarSize * .35),
                                ),
                              ),
                            ),
                        ],
                      )
                    : _status(member, math.min(identityHeight, 37 * unit)),
              ),
            ),
          if (_hasVolume)
            Expanded(child: _volume(member, unit, vertical: true)),
        ],
      );
    },
  );

  Widget _identity(JsonObject member, double unit) {
    final speaking =
        _shows(DiscordMemberField.status) && member['speaking'] == true;
    final name = member['name'] as String;
    return Row(
      mainAxisSize: _shows(DiscordMemberField.name)
          ? MainAxisSize.max
          : MainAxisSize.min,
      children: [
        if (_shows(DiscordMemberField.avatar)) ...[
          _avatar(member, 42 * unit),
          SizedBox(width: 12 * unit),
        ],
        if (_shows(DiscordMemberField.status)) ...[
          _status(member, 32 * unit),
          SizedBox(width: 12 * unit),
        ],
        if (_shows(DiscordMemberField.name))
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 24 * unit,
                color: speaking ? colors.primary : colors.onSurface,
                fontWeight: speaking ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
      ],
    );
  }

  Widget _avatar(JsonObject member, double size) {
    final name = member['name'] as String;
    return _MemberAvatar(
      member: member,
      size: size,
      colors: colors,
      initial: _shows(DiscordMemberField.name) && name.isNotEmpty
          ? name.characters.first
          : null,
    );
  }

  Widget _status(JsonObject member, double size) {
    final (icon, label) = switch (member) {
      {'deaf': true} => (Icons.headset_off_outlined, tr('Deafened')),
      {'muted': true} => (Icons.mic_off_outlined, tr('Mute')),
      {'speaking': true} => (Icons.record_voice_over_outlined, tr('Speaking')),
      _ => (Icons.record_voice_over_outlined, null),
    };
    return Icon(
      icon,
      semanticLabel: label,
      color: member['speaking'] == true
          ? colors.primary
          : colors.onSurfaceVariant,
      size: size,
    );
  }

  Widget _volume(JsonObject member, double unit, {bool vertical = false}) {
    final value = member['volume'];
    final hasFader = _shows(DiscordMemberField.fader);
    final alignment = !vertical
        ? Alignment.centerRight
        : hasFader
        ? Alignment.bottomCenter
        : Alignment.topCenter;
    if (member['self'] == true) {
      return _volumeText(tr('You'), unit, colors.onSurfaceVariant, alignment);
    }
    if (value is! num || !value.isFinite) {
      return Tooltip(
        message: tr('Discord did not provide an individual volume level.'),
        child: _volumeText(
          tr('Unavailable'),
          unit,
          colors.onSurfaceVariant,
          alignment,
        ),
      );
    }
    if (!hasFader) {
      return _volumeText(
        '${value.round()}%',
        unit,
        colors.onSurface,
        alignment,
      );
    }
    final onSet = onVolume;
    return _VoiceSlider(
      value: value,
      maximum: 200,
      label: _shows(DiscordMemberField.name)
          ? tr('{p0} volume', [member['name']])
          : tr('Participant volume'),
      scale: unit,
      valueWidth: _valueWidth * unit,
      showValue: _shows(DiscordMemberField.volume),
      vertical: vertical,
      onSet: onSet == null
          ? null
          : (value) => onSet(member['id'] as String, value),
    );
  }

  Widget _volumeText(
    String text,
    double unit,
    Color color,
    Alignment alignment,
  ) => Align(
    alignment: alignment,
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 21 * unit, color: color),
    ),
  );
}

class _MemberAvatar extends StatelessWidget {
  const _MemberAvatar({
    required this.member,
    required this.size,
    required this.colors,
    this.initial,
  });

  static final _avatarHash = RegExp(r'^(a_)?[0-9a-fA-F]{32}$');
  static final _userId = RegExp(r'^[0-9]{1,20}$');

  final JsonObject member;
  final double size;
  final ColorScheme colors;
  final String? initial;

  Uri? get _uri {
    final hash = member['avatar'];
    final id = member['id'] as String;
    final index = member['defaultAvatar'];
    if (hash is String && _avatarHash.hasMatch(hash) && _userId.hasMatch(id)) {
      return Uri.https('cdn.discordapp.com', '/avatars/$id/$hash.webp', {
        'size': '64',
      });
    }
    if (index is int && index >= 0 && index < 6) {
      return Uri.https('cdn.discordapp.com', '/embed/avatars/$index.png');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final uri = _uri;
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: ColoredBox(
          color: colors.secondaryContainer,
          child: uri == null
              ? _fallback()
              : Image.network(
                  uri.toString(),
                  fit: BoxFit.cover,
                  cacheWidth: 64,
                  cacheHeight: 64,
                  excludeFromSemantics: true,
                  frameBuilder: (_, child, frame, _) =>
                      frame == null ? _fallback() : child,
                  errorBuilder: (_, _, _) => _fallback(),
                ),
        ),
      ),
    );
  }

  Widget _fallback() => Center(
    child: initial == null
        ? Icon(
            Icons.person_outline,
            color: colors.onSecondaryContainer,
            size: size * .62,
          )
        : Text(
            initial!,
            maxLines: 1,
            style: TextStyle(
              color: colors.onSecondaryContainer,
              fontSize: size * .52,
              fontWeight: FontWeight.w600,
            ),
          ),
  );
}
