import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'editor_templates.dart';

Map<String, String> get _categories => {
  'sysinfo': tr('PC info'),
  'media': tr('Media'),
  'audio': tr('Windows volume'),
  'discord': 'Discord',
  ObsWidget.feature: 'OBS',
  ObsWidget.previewFeature: tr('OBS video'),
};

typedef _Selection = ({MetricBinding? binding});

class EditorBindingField extends StatelessWidget {
  const EditorBindingField({
    super.key,
    required this.item,
    required this.onChanged,
  });

  final WidgetLayout item;
  final ValueChanged<MetricBinding?> onChanged;

  bool _supports(String feature, String field) {
    final format = defaultTextFormat(feature, field);
    final numeric =
        numericTextFormats.contains(format) || format == 'milliseconds';
    return switch (item.type) {
      'text' || 'value' =>
        numeric ||
            feature == ObsWidget.feature ||
            (feature == 'media' &&
                const {'title', 'artist', 'timeline'}.contains(field)) ||
            (feature == 'discord' &&
                const {
                  'status',
                  'channel',
                  'guild',
                  'hostname',
                }.contains(field)),
      'image' =>
        (feature == 'media' && field == 'artHash') ||
            (feature == ObsWidget.previewFeature && field == 'image'),
      'slider' || 'discordInputVolume' || 'discordOutputVolume' =>
        DiscordVoiceWidget.sliderFor(feature, field) != null,
      'gauge' || 'graph' => numeric,
      'diskList' => feature == 'sysinfo' && field == 'disks',
      'mediaSessions' => feature == 'media' && field == 'sessions',
      'mediaTransport' => feature == 'media' && field == 'controls',
      'mediaProgress' => feature == 'media' && field == 'timeline',
      'audioOutputs' => feature == 'audio' && field == 'outputs',
      'audioMixer' => feature == 'audio' && field == 'sessions',
      'discordMembers' => feature == 'discord' && field == 'members',
      _ =>
        feature == 'discord' &&
            DiscordVoiceWidget.fromType(item.type)?.field == field,
    };
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, Map<String, String>>{};
    for (final category in _categories.keys) {
      final options = {
        for (final entry in bindingLabels[category]!.entries)
          if (_supports(category, entry.key)) entry.key: entry.value,
      };
      if (options.isNotEmpty) groups[category] = options;
    }
    if (groups.isEmpty && item.binding == null) return const SizedBox.shrink();

    final current = metricBindingOf(item);
    final label = current == null
        ? tr('None')
        : bindingLabels[current.feature]?[current.field] ??
              '${current.feature} / ${current.field}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Text(tr('Data source'), style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            alignment: AlignmentDirectional.centerStart,
          ),
          onPressed: () async {
            final selection = await showDialog<_Selection>(
              context: context,
              builder: (_) => _BindingDialog(
                groups: groups,
                current: current,
                canDisconnect: item.binding != null,
              ),
            );
            if (context.mounted &&
                selection != null &&
                (selection.binding != current || current == null)) {
              onChanged(selection.binding);
            }
          },
          child: Row(
            children: [
              Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
              const Icon(Icons.arrow_drop_down),
            ],
          ),
        ),
      ],
    );
  }
}

class _BindingDialog extends StatelessWidget {
  const _BindingDialog({
    required this.groups,
    required this.current,
    required this.canDisconnect,
  });

  final Map<String, Map<String, String>> groups;
  final MetricBinding? current;
  final bool canDisconnect;

  @override
  Widget build(BuildContext context) {
    final categories = groups.keys.toList();
    final selectedCategory = categories.indexOf(current?.feature ?? '');
    return AlertDialog(
      title: Text(tr('Data source')),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      content: SizedBox(
        width: 470,
        height: 300,
        child: categories.isEmpty
            ? Center(child: Text(tr('No data available to select.')))
            : DefaultTabController(
                length: categories.length,
                initialIndex: selectedCategory < 0 ? 0 : selectedCategory,
                child: Column(
                  children: [
                    TabBar(
                      tabs: [
                        for (final category in categories)
                          Tab(text: _categories[category]),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          for (final category in categories)
                            ListView(
                              key: PageStorageKey(category),
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              children: [
                                for (final entry in groups[category]!.entries)
                                  ListTile(
                                    dense: true,
                                    title: Text(entry.value),
                                    selected:
                                        current ==
                                        (feature: category, field: entry.key),
                                    trailing:
                                        current ==
                                            (
                                              feature: category,
                                              field: entry.key,
                                            )
                                        ? const Icon(Icons.check, size: 18)
                                        : null,
                                    onTap: () =>
                                        Navigator.pop<_Selection>(context, (
                                          binding: (
                                            feature: category,
                                            field: entry.key,
                                          ),
                                        )),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
      actions: [
        if (canDisconnect)
          TextButton(
            onPressed: () =>
                Navigator.pop<_Selection>(context, (binding: null)),
            child: Text(tr('Unpair')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}
