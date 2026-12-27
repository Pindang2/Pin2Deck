import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

typedef DiscordCatalog = Future<JsonObject> Function(JsonObject args);
typedef DiscordActionSelection = ({DiscordTriggerAction? action});

class EditorDiscordActionDialog extends StatefulWidget {
  const EditorDiscordActionDialog({
    super.key,
    required this.catalog,
    required this.current,
    required this.legacyFavorite,
  });

  final DiscordCatalog catalog;
  final DiscordTriggerAction? current;
  final bool legacyFavorite;

  @override
  State<EditorDiscordActionDialog> createState() =>
      _EditorDiscordActionDialogState();
}

class _EditorDiscordActionDialogState extends State<EditorDiscordActionDialog> {
  late var _kind =
      widget.current?.kind ??
      (widget.legacyFavorite
          ? DiscordTriggerKind.sound
          : DiscordTriggerKind.voice);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Choose action')),
    contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    content: SizedBox(
      width: 560,
      height: 400,
      child: DefaultTabController(
        length: DiscordTriggerKind.values.length,
        initialIndex: _kind.index,
        child: Column(
          children: [
            TabBar(
              onTap: (index) =>
                  setState(() => _kind = DiscordTriggerKind.values[index]),
              tabs: [
                for (final kind in DiscordTriggerKind.values)
                  Tab(text: kind.label),
              ],
            ),
            Expanded(
              child: _CatalogPane(
                key: ValueKey(_kind),
                kind: _kind,
                catalog: widget.catalog,
                selected: widget.current?.kind == _kind
                    ? widget.current?.id
                    : null,
                onSelected: (action) => Navigator.pop<DiscordActionSelection>(
                  context,
                  (action: action),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      if (widget.current != null || widget.legacyFavorite)
        TextButton(
          onPressed: () =>
              Navigator.pop<DiscordActionSelection>(context, (action: null)),
          child: Text(tr('Clear action')),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Close')),
      ),
    ],
  );
}

class _CatalogPane extends StatefulWidget {
  const _CatalogPane({
    super.key,
    required this.kind,
    required this.catalog,
    required this.selected,
    required this.onSelected,
  });

  final DiscordTriggerKind kind;
  final DiscordCatalog catalog;
  final String? selected;
  final ValueChanged<DiscordTriggerAction> onSelected;

  @override
  State<_CatalogPane> createState() => _CatalogPaneState();
}

class _CatalogPaneState extends State<_CatalogPane> {
  final _scroll = ScrollController();
  Timer? _timer;
  int _generation = 0;
  String _search = '';
  String _status = 'loading';
  int _page = 0;
  int _pageCount = 1;
  List<JsonObject> _items = const [];

  @override
  void initState() {
    super.initState();
    _start(0, load: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _start(int page, {bool load = false, bool debounce = false}) {
    _timer?.cancel();
    final generation = ++_generation;
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    void query() => unawaited(_fetch(generation, page, deadline, load: load));
    if (debounce) {
      _timer = Timer(const Duration(milliseconds: 200), query);
    } else {
      query();
    }
  }

  Future<void> _fetch(
    int generation,
    int page,
    DateTime deadline, {
    required bool load,
  }) async {
    try {
      final response = await widget.catalog({
        'kind': widget.kind.name,
        'page': page,
        'search': _search,
        if (load) 'load': true,
      });
      if (!mounted || generation != _generation) return;
      final status = response['status'];
      if (status == 'idle' || status == 'loading') {
        if (DateTime.now().isAfter(deadline)) {
          setState(() => _status = 'unavailable');
          return;
        }
        _timer = Timer(const Duration(milliseconds: 400), () {
          unawaited(_fetch(generation, page, deadline, load: false));
        });
        return;
      }
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() {
        _status = status is String ? status : 'unavailable';
        _page = response['page'] as int? ?? 0;
        _pageCount = response['pageCount'] as int? ?? 1;
        _items =
            (response['items'] as List?)?.whereType<JsonObject>().toList() ??
            const [];
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _status = 'unavailable');
      }
    }
  }

  void _changePage(int page, {bool load = false, bool debounce = false}) {
    setState(() => _status = 'loading');
    _start(page, load: load, debounce: debounce);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: TextField(
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: widget.kind == DiscordTriggerKind.sound
                ? tr('Search sounds or servers')
                : tr('Search channels or servers'),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (value) {
            _search = value.trim();
            _changePage(0, debounce: true);
          },
        ),
      ),
      if (_status == 'loading') const LinearProgressIndicator(),
      Expanded(child: _content(context)),
      if (_status == 'partial')
        Padding(
          padding: EdgeInsets.all(8),
          child: Text(tr('Could not load channels from some servers.')),
        ),
      if (_status != 'loading' && _pageCount > 1)
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: tr('Previous page'),
              onPressed: _page > 0 ? () => _changePage(_page - 1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${_page + 1} / $_pageCount'),
            IconButton(
              tooltip: tr('Next page'),
              onPressed: _page + 1 < _pageCount
                  ? () => _changePage(_page + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
    ],
  );

  Widget _content(BuildContext context) {
    if (_status == 'loading') {
      return Center(child: Text(tr('Loading Discord list…')));
    }
    if (_status != 'ready' && _status != 'partial') {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _status == 'unavailable'
                  ? tr('Could not load Discord list.')
                  : tr('Check the Discord RPC connection.'),
            ),
            TextButton(
              onPressed: () => _changePage(0, load: true),
              child: Text(tr('Retry')),
            ),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          _search.isEmpty ? tr('Nothing to select.') : tr('No results.'),
        ),
      );
    }
    final grouped = widget.kind == DiscordTriggerKind.sound;
    return ListView.builder(
      controller: _scroll,
      itemCount: _items.length,
      itemBuilder: (context, index) {
        final item = _items[index];
        final action = DiscordTriggerAction.fromJson({
          ...item,
          'kind': widget.kind.name,
        });
        if (action == null) return const SizedBox.shrink();
        final selected = action.id == widget.selected;
        final tile = ListTile(
          dense: true,
          title: Text(action.name),
          subtitle: grouped || action.guildName == null
              ? null
              : Text(action.guildName!),
          leading: Icon(switch (widget.kind) {
            DiscordTriggerKind.voice => Icons.call_outlined,
            DiscordTriggerKind.text => Icons.tag,
            DiscordTriggerKind.sound => Icons.volume_up_outlined,
          }),
          trailing: selected ? const Icon(Icons.check) : null,
          selected: selected,
          onTap: () => widget.onSelected(action),
        );
        if (!grouped ||
            (index > 0 && item['guild'] == _items[index - 1]['guild'])) {
          return tile;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                action.guildName ??
                    (item['guild'] == null
                        ? tr('Default Discord sounds')
                        : tr('Unnamed server')),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            tile,
          ],
        );
      },
    );
  }
}
