import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'dashboard_palette.dart';

const discordControlButtonStyle = ButtonStyle(
  padding: WidgetStatePropertyAll(EdgeInsets.zero),
  minimumSize: WidgetStatePropertyAll(Size.zero),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

class PushToTalkButton extends StatefulWidget {
  const PushToTalkButton({
    super.key,
    required this.channel,
    required this.enabled,
    required this.active,
    required this.scale,
    required this.send,
  });

  final String? channel;
  final bool enabled;
  final bool active;
  final double scale;
  final bool Function(Command)? send;

  @override
  State<PushToTalkButton> createState() => _PushToTalkButtonState();
}

class _PushToTalkButtonState extends State<PushToTalkButton> {
  Timer? _lease;

  bool get _enabled =>
      widget.enabled && widget.channel != null && widget.send != null;

  void _press() {
    if (!_enabled || _lease != null) return;
    if (!_renew()) return;
    _lease = Timer.periodic(const Duration(milliseconds: 350), (_) {
      if (!_renew()) _release();
    });
  }

  bool _renew() =>
      widget.send?.call(
        Command(
          name: 'discord.pushToTalk',
          args: {'held': true, 'channelId': widget.channel},
        ),
      ) ??
      false;

  void _release() {
    if (_lease == null) return;
    _lease?.cancel();
    _lease = null;
    widget.send?.call(
      const Command(name: 'discord.pushToTalk', args: {'held': false}),
    );
  }

  @override
  void didUpdateWidget(PushToTalkButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled || widget.channel != oldWidget.channel) _release();
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.active ? tr('Speaking') : tr('Push to talk');
    return Tooltip(
      triggerMode: _enabled
          ? TooltipTriggerMode.manual
          : TooltipTriggerMode.longPress,
      message: _enabled
          ? tr('Hold to enable your Discord microphone.')
          : tr('Mute your microphone first in voice activity mode.'),
      child: Semantics(
        container: true,
        button: true,
        enabled: _enabled,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _enabled ? (_) => _press() : null,
          onTapUp: _enabled ? (_) => _release() : null,
          onTapCancel: _enabled ? _release : null,
          onTap: _enabled ? () {} : null,
          child: ExcludeSemantics(
            child: _ShortcutLabel(
              icon: Icons.mic_external_on_outlined,
              label: label,
              active: widget.active,
              enabled: _enabled,
              scale: widget.scale,
            ),
          ),
        ),
      ),
    );
  }
}

class DiscordSoundboardButton extends StatefulWidget {
  const DiscordSoundboardButton({
    super.key,
    required this.channel,
    required this.enabled,
    required this.favorite,
    required this.page,
    required this.scale,
    required this.send,
  });

  final String? channel;
  final bool enabled;
  final Object? favorite;
  final Object? page;
  final double scale;
  final bool Function(Command)? send;

  @override
  State<DiscordSoundboardButton> createState() =>
      _DiscordSoundboardButtonState();
}

class _DiscordSoundboardButtonState extends State<DiscordSoundboardButton> {
  late final _state = ValueNotifier(_data());
  static int _requestId = 0;

  _SoundboardData _data() => (
    page: widget.page is JsonObject ? widget.page as JsonObject : null,
    favorite: widget.favorite is JsonObject
        ? widget.favorite as JsonObject
        : null,
    enabled: widget.enabled && widget.channel != null,
  );

  bool get _ready =>
      widget.enabled && widget.channel != null && widget.send != null;

  @override
  void didUpdateWidget(DiscordSoundboardButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page ||
        oldWidget.favorite != widget.favorite ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.channel != widget.channel) {
      // The dialog is on a separate route and can rebuild after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _state.value = _data();
      });
    }
  }

  void _command(String name, [JsonObject args = const {}]) => widget.send?.call(
    Command(
      name: 'discord.$name',
      args: {'channelId': widget.channel, ...args},
    ),
  );

  Future<void> _open() async {
    await showDialog<void>(
      context: context,
      animationStyle: AnimationStyle.noAnimation,
      builder: (_) => _SoundboardDialog(
        state: _state,
        play: (id) => _command('playSound', {'soundId': id}),
        favorite: (id) => _command('favoriteSound', {'soundId': id}),
        query: (search, page) {
          final request = ++_requestId;
          _command('sounds', {
            'requestId': request,
            'search': search,
            'page': page,
          });
          return request;
        },
      ),
    );
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: _ready ? _open : null,
    style: discordControlButtonStyle,
    child: _ShortcutLabel(
      icon: Icons.library_music_outlined,
      label: tr('Soundboard'),
      enabled: _ready,
      scale: widget.scale,
    ),
  );
}

class DiscordFavoriteSoundButton extends StatelessWidget {
  const DiscordFavoriteSoundButton({
    super.key,
    required this.name,
    required this.scale,
    required this.onPlay,
  });

  final String? name;
  final double scale;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: name == null ? null : onPlay,
    style: discordControlButtonStyle,
    child: _ShortcutLabel(
      icon: Icons.volume_up_outlined,
      label: name ?? tr('Favorites'),
      enabled: name != null && onPlay != null,
      scale: scale,
    ),
  );
}

typedef _SoundboardData = ({
  JsonObject? page,
  JsonObject? favorite,
  bool enabled,
});

class _SoundboardDialog extends StatefulWidget {
  const _SoundboardDialog({
    required this.state,
    required this.play,
    required this.favorite,
    required this.query,
  });

  final ValueNotifier<_SoundboardData> state;
  final ValueChanged<String> play;
  final ValueChanged<String> favorite;
  final int Function(String search, int page) query;

  @override
  State<_SoundboardDialog> createState() => _SoundboardDialogState();
}

class _SoundboardDialogState extends State<_SoundboardDialog> {
  String _search = '';
  int? _request;
  Timer? _debounce;
  Timer? _timeout;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();
    _startQuery(0);
  }

  void _startQuery(int page) {
    _debounce?.cancel();
    _timeout?.cancel();
    _timedOut = false;
    _request = widget.query(_search, page);
    _timeout = Timer(const Duration(seconds: 6), () {
      setState(() => _timedOut = true);
    });
  }

  void _requestPage(int page) => setState(() => _startQuery(page));

  void _searchChanged(String value) {
    _debounce?.cancel();
    _timeout?.cancel();
    setState(() {
      _search = value.trim();
      _request = null;
      _timedOut = false;
    });
    _debounce = Timer(const Duration(milliseconds: 250), () => _requestPage(0));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_SoundboardData>(
    valueListenable: widget.state,
    builder: (context, data, _) {
      final response = _request != null && data.page?['requestId'] == _request
          ? data.page
          : null;
      final status = response?['status'];
      final page = response?['page'] as int? ?? 0;
      final pageCount = response?['pageCount'] as int? ?? 1;
      final results =
          (response?['sounds'] as List?)?.whereType<JsonObject>().toList() ??
          const <JsonObject>[];
      final height = MediaQuery.sizeOf(context).height;
      return AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 12),
        titlePadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
        contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        title: Text(tr('Discord soundboard')),
        content: SizedBox(
          width: 460,
          height: (height * 0.66).clamp(100.0, 330.0),
          child: Column(
            children: [
              TextField(
                decoration: InputDecoration(
                  labelText: tr('Search sounds or servers'),
                  isDense: true,
                ),
                onChanged: _searchChanged,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: results.isEmpty
                    ? Center(
                        child: Text(switch (status) {
                          'unavailable' => tr(
                            'Could not load sounds from Discord.',
                          ),
                          'ready' =>
                            _search.isEmpty
                                ? tr('No sounds available.')
                                : tr('No results.'),
                          _ =>
                            _timedOut
                                ? tr(
                                    'No sound list received. Refresh to try again.',
                                  )
                                : tr('Loading sounds'),
                        }),
                      )
                    : ListView.builder(
                        key: ValueKey(_request),
                        itemExtent: 60,
                        itemCount: results.length,
                        itemBuilder: (context, index) {
                          final sound = results[index];
                          final id = sound['id'] as String;
                          final favorite = id == data.favorite?['id'];
                          return ListTile(
                            dense: true,
                            title: Text(
                              sound['name'] as String,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              sound['guildName'] as String? ??
                                  tr('Default sounds'),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: tr('Favorites'),
                                  onPressed: data.enabled
                                      ? () => widget.favorite(id)
                                      : null,
                                  icon: Icon(
                                    favorite
                                        ? Icons.star_rounded
                                        : Icons.star_border_rounded,
                                  ),
                                ),
                                IconButton(
                                  tooltip: tr('Play in voice channel'),
                                  onPressed: data.enabled
                                      ? () => widget.play(id)
                                      : null,
                                  icon: const Icon(Icons.play_arrow_rounded),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        actions: [
          if (pageCount > 1) ...[
            IconButton(
              tooltip: tr('Previous sounds'),
              icon: const Icon(Icons.chevron_left),
              onPressed: page > 0 && data.enabled
                  ? () => _requestPage(page - 1)
                  : null,
            ),
            Text('${page + 1} / $pageCount'),
            IconButton(
              tooltip: tr('Next sounds'),
              icon: const Icon(Icons.chevron_right),
              onPressed: page + 1 < pageCount && data.enabled
                  ? () => _requestPage(page + 1)
                  : null,
            ),
          ],
          TextButton(
            onPressed: data.enabled ? () => _requestPage(page) : null,
            child: Text(tr('Refresh')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Close')),
          ),
        ],
      );
    },
  );
}

class _ShortcutLabel extends StatelessWidget {
  const _ShortcutLabel({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.scale,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final double scale;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = PanelControlColors.of(context);
    final color = active
        ? colors.onSurface
        : enabled
        ? colors.primary
        : colors.onSurfaceVariant;
    final text = enabled
        ? PanelControlColors.textOverrideOf(context) ?? color
        : color;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 33 * scale, color: color),
          Text(
            label,
            style: TextStyle(fontSize: 21 * scale, color: text),
          ),
        ],
      ),
    );
  }
}
