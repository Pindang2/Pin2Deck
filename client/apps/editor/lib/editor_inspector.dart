import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'editor_binding_picker.dart';
import 'editor_colors.dart';
import 'editor_discord_action.dart';
import 'editor_obs_action.dart';
import 'editor_media_styles.dart';
import 'editor_templates.dart';

class EditorInspector extends StatelessWidget {
  const EditorInspector({
    super.key,
    required this.item,
    this.canvas,
    this.onRadiusDrag,
    required this.onChanged,
    required this.onImage,
    required this.onAction,
    this.discordCatalog,
    this.obsCatalog,
    this.legacyFavoriteName,
    this.onAudioDevices,
    this.onWebViewPreview,
    this.livePreviewEnabled = true,
    this.webViewPreviewActive = false,
    this.palette,
  });

  final WidgetLayout item;
  final CanvasSize? canvas;
  final ValueChanged<bool>? onRadiusDrag;
  final ValueChanged<WidgetLayout> onChanged;
  final VoidCallback onImage;
  final VoidCallback onAction;
  final DiscordCatalog? discordCatalog;
  final ObsCatalog? obsCatalog;
  final String? legacyFavoriteName;
  final VoidCallback? onAudioDevices;
  final VoidCallback? onWebViewPreview;
  final bool livePreviewEnabled;
  final bool webViewPreviewActive;
  final DashboardPalette? palette;

  DashboardPalette get _palette => palette ?? DashboardPalette.classic;

  void _replace({
    String? type,
    Bounds? bounds,
    JsonObject? style,
    JsonObject? binding,
    bool replaceBinding = false,
  }) => onChanged(
    WidgetLayout(
      id: item.id,
      type: type ?? item.type,
      bounds: bounds ?? item.bounds,
      style: style ?? item.style,
      binding: replaceBinding ? binding : item.binding,
      layer: item.layer,
    ),
  );

  void _style(String key, Object? next) {
    final style = {...item.style};
    if (item.stockText?.$1 == key) {
      style['customText'] = true;
      style.remove('stockTextId');
    }
    if (next == null || next == '') {
      style.remove(key);
    } else {
      style[key] = next;
    }
    _replace(style: style);
  }

  void _bounds(int component, num value) {
    final bounds = item.bounds;
    if (!value.isFinite ||
        value.abs() > 16000 ||
        (component >= 2 && value <= 0)) {
      return;
    }
    _replace(
      bounds: Bounds(
        x: component == 0 ? value : bounds.x,
        y: component == 1 ? value : bounds.y,
        width: component == 2 ? value : bounds.width,
        height: component == 3 ? value : bounds.height,
      ),
    );
  }

  Widget _text(String field, String label) => TextFormField(
    key: ValueKey((
      field,
      field == 'totalField' ? item.binding : null,
      deckLanguage,
    )),
    initialValue: item.displayStyle[field]?.toString(),
    decoration: InputDecoration(labelText: label),
    onChanged: (value) => _style(field, value),
  );

  Widget _color(String field, String label, Color fallback, {String? reset}) =>
      EditorColorControl(
        label: label,
        color:
            _palette.styleColor(
              item.style,
              field,
              matchLegacyColors: item.type != 'background',
            ) ??
            fallback,
        palette: _palette,
        onChanged: (color) => _replace(
          style: withCustomWidgetColor(
            item.style,
            field,
            color,
            fallback: reset,
          ),
        ),
      );

  Widget _numericStyle(String field, String label) => TextFormField(
    key: ValueKey(field),
    initialValue: item.displayStyle[field]?.toString(),
    decoration: InputDecoration(labelText: label),
    keyboardType: TextInputType.number,
    onChanged: (text) {
      if (text.isEmpty) _style(field, null);
      if (num.tryParse(text) case final num value
          when value.isFinite && value > 0) {
        _style(field, value);
      }
    },
  );

  Widget _choice(String field, String label, Map<String, String> options) =>
      DropdownButtonFormField<String>(
        key: ValueKey((field, item.style[field])),
        initialValue: options.containsKey(item.style[field])
            ? item.style[field] as String
            : '',
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem(value: '', child: Text(tr('Default'))),
          for (final entry in options.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: (value) => _style(field, value),
      );

  void _setBinding(MetricBinding? next) {
    final style = {...item.style};
    final legacySlider =
        item.type == 'discordInputVolume' || item.type == 'discordOutputVolume';
    if (item.type == 'text') {
      style.remove('format');
      style.remove('totalField');
    }
    _replace(
      type: legacySlider ? 'slider' : null,
      style: style,
      replaceBinding: true,
      binding: next == null
          ? null
          : {'feature': next.feature, 'field': next.field},
    );
  }

  Widget _discordAction(BuildContext context) {
    final action = DiscordTriggerAction.fromJson(
      item.style[DiscordTriggerAction.styleKey],
    );
    final legacy = item.type == DiscordVoiceWidget.favoriteSound.type;
    final name = action?.name ?? (legacy ? legacyFavoriteName : null);
    final catalog = discordCatalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (name != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(name),
            subtitle: Text(
              action?.kind.label ?? DiscordTriggerKind.sound.label,
            ),
          ),
        OutlinedButton.icon(
          icon: const Icon(Icons.bolt_outlined),
          label: Text(tr('Choose action')),
          onPressed: catalog == null
              ? null
              : () async {
                  final selection = await showDialog<DiscordActionSelection>(
                    context: context,
                    builder: (_) => EditorDiscordActionDialog(
                      catalog: catalog,
                      current: action,
                      legacyFavorite: legacy,
                    ),
                  );
                  if (!context.mounted || selection == null) return;
                  final style = {...item.style}
                    ..remove(DiscordTriggerAction.styleKey);
                  if (selection.action case final selected?) {
                    style[DiscordTriggerAction.styleKey] = selected.toJson();
                  }
                  _replace(
                    type: DiscordTriggerAction.widgetType,
                    binding: DiscordTriggerAction.binding,
                    replaceBinding: true,
                    style: style,
                  );
                },
        ),
      ],
    );
  }

  Widget _obsAction(BuildContext context) {
    final action = ObsAction.fromJson(item.style[ObsAction.styleKey]);
    final catalog = obsCatalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.bolt_outlined),
          label: Text(tr('Choose OBS action')),
          onPressed: catalog == null
              ? null
              : () async {
                  final selection = await showDialog<ObsActionSelection>(
                    context: context,
                    builder: (_) => EditorObsActionDialog(
                      catalog: catalog,
                      current: action,
                    ),
                  );
                  if (selection != null && context.mounted) {
                    _style(ObsAction.styleKey, selection.action?.toJson());
                  }
                },
        ),
        if (action != null)
          Padding(
            padding: const EdgeInsets.only(top: 5, bottom: 4),
            child: Text(
              action.summary,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        TextFormField(
          key: ValueKey(('obs-label', item.style['text'])),
          initialValue: obsString(item.style['text']),
          decoration: InputDecoration(labelText: tr('Button name (optional)')),
          onFieldSubmitted: (text) =>
              _style('text', text.trim().isEmpty ? null : text.trim()),
        ),
      ],
    );
  }

  Widget _memberOptions(BuildContext context) {
    final view = DiscordMemberLayout.view(item.style);
    final fields = DiscordMemberLayout.fields(item.style);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<DiscordMemberView>(
          key: ValueKey(view),
          initialValue: view,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('View')),
          items: [
            for (final option in DiscordMemberView.values)
              DropdownMenuItem(value: option, child: Text(option.label)),
          ],
          onChanged: (option) =>
              _style(DiscordMemberLayout.viewKey, option?.storageKey),
        ),
        const SizedBox(height: 12),
        Text(
          tr('Visible items'),
          style: Theme.of(context).textTheme.labelMedium,
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final field in DiscordMemberField.values)
              FilterChip(
                label: Text(field.label),
                selected: view.allows(field) && fields.contains(field),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: view.allows(field)
                    ? (selected) => _style(DiscordMemberLayout.fieldsKey, [
                        for (final option in DiscordMemberField.values)
                          if (option == field
                              ? selected
                              : fields.contains(option))
                            option.name,
                      ])
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (view == DiscordMemberView.list &&
            fields.contains(DiscordMemberField.name) &&
            fields.contains(DiscordMemberField.fader))
          _memberSliderWidth(),
      ],
    );
  }

  Widget _audioDeviceOptions() {
    final view = AudioDeviceView.of(item.style);
    return DropdownButtonFormField<AudioDeviceView>(
      key: ValueKey(view),
      initialValue: view,
      isExpanded: true,
      decoration: InputDecoration(labelText: tr('View')),
      items: [
        for (final option in AudioDeviceView.values)
          DropdownMenuItem(value: option, child: Text(option.label)),
      ],
      onChanged: (option) => _style(AudioDeviceView.styleKey, option?.name),
    );
  }

  Widget _audioMixerOptions(BuildContext context) {
    final view = AudioMixerLayout.view(item.style);
    final outputView = AudioMixerLayout.outputView(item.style);
    final fields = AudioMixerLayout.fields(item.style);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<VolumeListView>(
          key: ValueKey(view),
          initialValue: view,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('View')),
          items: [
            for (final option in VolumeListView.values)
              DropdownMenuItem(value: option, child: Text(option.label)),
          ],
          onChanged: (option) =>
              _style(AudioMixerLayout.viewKey, option?.storageKey),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<AudioOutputView>(
          key: ValueKey(outputView),
          initialValue: outputView,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('Group by output device')),
          items: [
            for (final option in AudioOutputView.values)
              DropdownMenuItem(value: option, child: Text(option.label)),
          ],
          onChanged: (option) =>
              _style(AudioMixerLayout.outputViewKey, option?.name),
        ),
        const SizedBox(height: 8),
        Text(
          tr('Visible items'),
          style: Theme.of(context).textTheme.labelMedium,
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final field in AudioMixerField.values)
              FilterChip(
                label: Text(field.label),
                selected:
                    (view.allowsName || field != AudioMixerField.name) &&
                    fields.contains(field),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: view.allowsName || field != AudioMixerField.name
                    ? (selected) => _style(AudioMixerLayout.fieldsKey, [
                        for (final option in AudioMixerField.values)
                          if (option == field
                              ? selected
                              : fields.contains(option))
                            option.name,
                      ])
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _cornerRadius() {
    final radius = item.cornerRadius(canvas);
    final max = item.maxCornerRadius;
    const key = PanelRectangle.radiusKey;
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(tr('Corner radius'))),
            Text('${radius}px'),
            IconButton(
              tooltip: tr('Reset corner radius'),
              icon: const Icon(Icons.restart_alt, size: 18),
              visualDensity: VisualDensity.compact,
              onPressed: item.style.containsKey(key)
                  ? () => _style(key, null)
                  : null,
            ),
          ],
        ),
        Semantics(
          label: tr('Corner radius'),
          child: Slider(
            max: max.toDouble(),
            value: radius.toDouble(),
            semanticFormatterCallback: (value) => '${value.round()}px',
            onChangeStart: (_) => onRadiusDrag?.call(true),
            onChanged: max == 0
                ? null
                : (value) {
                    final next = value.round();
                    if (next != radius) _style(key, next);
                  },
            onChangeEnd: (_) => onRadiusDrag?.call(false),
          ),
        ),
      ],
    );
  }

  Widget _memberSliderWidth() {
    final width = DiscordMemberLayout.sliderWidthPercent(item.style);
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(tr('Volume slider width'))),
            Text('${width.round()}%'),
          ],
        ),
        Semantics(
          label: tr('Volume slider width'),
          child: Slider(
            min: DiscordMemberLayout.minSliderWidth,
            max: DiscordMemberLayout.maxSliderWidth,
            value: width,
            divisions:
                (DiscordMemberLayout.maxSliderWidth -
                        DiscordMemberLayout.minSliderWidth)
                    .round(),
            semanticFormatterCallback: (value) => '${value.round()}%',
            onChanged: (value) =>
                _style(DiscordMemberLayout.sliderWidthKey, value.round()),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = [tr('Left'), tr('Top'), tr('Width'), tr('Height')];
    final values = [
      item.bounds.x,
      item.bounds.y,
      item.bounds.width,
      item.bounds.height,
    ];
    final metric = ['value', 'gauge', 'graph', 'diskList'].contains(item.type);
    final binding = metricBindingOf(item);
    final text = item.type == 'text';
    final numericText =
        text &&
        numericTextFormats.contains(
          item.style['format'] ??
              defaultTextFormat(binding?.feature, binding?.field),
        );
    final colors = _palette.scheme;
    final compound =
        const {
          'audioOutputs',
          'audioInputs',
          'audioMixer',
          'mediaSessions',
          'mediaTransport',
          'mediaProgress',
          'discordSummary',
          'discordControls',
          'discordLevels',
          'discordMembers',
          DiscordTriggerAction.widgetType,
          'slider',
        }.contains(item.type) ||
        DiscordVoiceWidget.fromType(item.type) != null ||
        ObsWidget.titles.containsKey(item.type);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        Text(
          widgetTitles[item.type] ?? widgetTypeTitle(item),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final row in [0, 2])
          Row(
            children: [
              for (final index in [row, row + 1]) ...[
                if (index.isOdd) const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('${labels[index]}-${values[index]}'),
                    initialValue: values[index].toString(),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: labels[index]),
                    onFieldSubmitted: (text) {
                      if (num.tryParse(text) case final num value) {
                        _bounds(index, value);
                      }
                    },
                  ),
                ),
              ],
            ],
          ),
        const SizedBox(height: 12),
        if (const {
          'text',
          'value',
          'image',
          'slider',
          'gauge',
          'graph',
          'discordInputVolume',
          'discordOutputVolume',
        }.contains(item.type))
          EditorBindingField(item: item, onChanged: _setBinding),
        if (DiscordTriggerAction.supports(item.type)) _discordAction(context),
        if (item.type == ObsWidget.button) _obsAction(context),
        if (item.type == ObsWidget.scenes)
          DropdownMenu<String>(
            label: Text(tr('Scene destination')),
            expandedInsets: EdgeInsets.zero,
            initialSelection:
                obsString(item.style[ObsWidget.sceneModeKey]) ?? 'program',
            onSelected: (mode) => _style(ObsWidget.sceneModeKey, mode),
            dropdownMenuEntries: [
              DropdownMenuEntry(value: 'program', label: tr('Program')),
              DropdownMenuEntry(value: 'preview', label: tr('Preview')),
            ],
          ),
        if (item.type == 'discordMembers') _memberOptions(context),
        if (item.type == 'mediaTransport' || item.type == 'mediaProgress')
          EditorMediaStyleControl(
            progress: item.type == 'mediaProgress',
            style: item.style,
            palette: _palette,
            onChanged: _style,
          ),
        if (item.type == 'audioOutputs' || item.type == 'audioInputs')
          _audioDeviceOptions(),
        if (item.type == 'audioMixer') _audioMixerOptions(context),
        if (item.type == 'audioInputs' ||
            item.type == 'audioOutputs' ||
            item.type == 'audioMixer')
          OutlinedButton.icon(
            onPressed: onAudioDevices,
            icon: const Icon(Icons.tune),
            label: Text(tr('Edit audio devices')),
          ),
        if ((text && !numericText) || item.type == 'button')
          _text('text', tr('Text')),
        if (metric || numericText) _text('label', tr('Label')),
        if (item.type == 'text' || item.type == 'button' || metric) ...[
          _color(
            'color',
            switch (item.type) {
              'gauge' || 'graph' => tr('Accent color'),
              'button' => tr('Text and icon color'),
              _ => tr('Text color'),
            },
            metric || numericText
                ? colors.primary
                : item.type == 'button'
                ? colors.onSecondaryContainer
                : _palette.isClassic
                ? Colors.white
                : colors.onSurface,
          ),
          _numericStyle('fontSize', tr('Font size')),
        ],
        if (compound) ...[
          if (item.type != 'mediaTransport')
            _color('color', tr('Text color'), colors.onSurface),
          _color('accent', tr('Control accent color'), colors.primary),
        ],
        if (compound || metric || item.type == 'text' || item.type == 'image')
          _color('background', tr('Background color'), Colors.transparent),
        if (item.type == 'gauge' || item.type == 'graph')
          _color(
            'track',
            tr('Track color'),
            (_palette.styleColor(item.style, 'color') ?? colors.primary)
                .withValues(alpha: .18),
          ),
        if (item.type == 'text') ...[
          _choice('align', tr('Alignment'), {
            'left': tr('Left'),
            'center': tr('Center'),
            'right': tr('Right'),
          }),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Bold')),
            value: item.style['bold'] == true,
            onChanged: (value) => _style('bold', value),
          ),
        ],
        if (item.type == 'shape' || item.type == 'background') ...[
          _color(
            'fill',
            tr('Fill color'),
            item.type == 'background' ? colors.surface : Colors.transparent,
            reset: item.type == 'shape' ? '#21332D' : null,
          ),
          _choice('shape', tr('Geometry'), {
            'rectangle': tr('Rectangle'),
            'ellipse': tr('Ellipse'),
          }),
          if (item.style['shape'] != 'ellipse') _cornerRadius(),
        ],
        if (item.type == 'image') ...[
          OutlinedButton(onPressed: onImage, child: Text(tr('Import image'))),
          EditorColorControl(
            label: tr('Image tint'),
            color: _palette.styleColor(
              item.style,
              'tint',
              matchLegacyColors: false,
            ),
            palette: _palette,
            unsetLabel: tr('Original colors'),
            onChanged: (color) => _replace(
              style: withCustomWidgetColor(item.style, 'tint', color),
            ),
          ),
          _text('alt', tr('Image description')),
          _choice('fit', tr('Fit'), {
            'contain': tr('Contain'),
            'cover': tr('Cover'),
            'fill': tr('Stretch'),
          }),
          _cornerRadius(),
        ],
        if (item.type == 'webView') ...[
          TextFormField(
            key: const ValueKey(WebViewSource.urlKey),
            initialValue: switch (item.style[WebViewSource.urlKey]) {
              final String url => url,
              _ => null,
            },
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: tr('Web address'),
              hintText: 'https://example.com',
              errorMaxLines: 2,
            ),
            autovalidateMode: AutovalidateMode.always,
            validator: (text) =>
                text != null &&
                    text.trim().isNotEmpty &&
                    WebViewSource.parseUrl(text) == null
                ? tr('Enter an HTTP or HTTPS URL.')
                : null,
            onChanged: (text) => _style(WebViewSource.urlKey, text.trim()),
          ),
          if (item.style[WebViewSource.urlKey] case final String url
              when WebViewSource.parseUrl(url)?.scheme == 'http')
            Text(
              tr(
                'HTTP is unencrypted and may be blocked on Android. Use HTTPS.',
              ),
            ),
          TextFormField(
            key: const ValueKey(WebViewSource.originKey),
            initialValue: switch (item.style[WebViewSource.originKey]) {
              final String value => value,
              _ => null,
            },
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: tr('Allowed origin (optional)'),
              hintText: 'https://example.com',
              helperText: tr(
                'Restrict top-level navigation on mobile and Nano to this origin.',
              ),
              helperMaxLines: 3,
              errorMaxLines: 2,
            ),
            autovalidateMode: AutovalidateMode.always,
            validator: (text) {
              final value = text?.trim() ?? '';
              if (value.isEmpty) return null;
              final origin = WebViewSource.parseOrigin(value);
              if (origin == null) {
                return tr('Enter only the scheme, host and optional port.');
              }
              final page = switch (item.style[WebViewSource.urlKey]) {
                final String value => WebViewSource.parseUrl(value),
                _ => null,
              };
              return page != null && page.origin != origin
                  ? tr('Use the same origin as the web address.')
                  : null;
            },
            onChanged: (text) => _style(
              WebViewSource.originKey,
              text.trim().isEmpty ? null : text.trim(),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(tr('Page zoom')),
              Text('${WebViewSource.zoomOf(item.style)}%'),
            ],
          ),
          Slider(
            value: WebViewSource.zoomOf(item.style).toDouble(),
            min: WebViewSource.minZoom.toDouble(),
            max: WebViewSource.maxZoom.toDouble(),
            divisions: (WebViewSource.maxZoom - WebViewSource.minZoom) ~/ 5,
            semanticFormatterCallback: (value) =>
                tr('Page zoom {p0}%', [value.round()]),
            onChanged: (value) => _style(
              WebViewSource.zoomKey,
              value.round() == 100 ? null : value.round(),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Transparent background')),
            subtitle: Text(
              tr('Backgrounds set by the page will still appear.'),
            ),
            value: item.style[WebViewSource.transparentKey] == true,
            onChanged: (enabled) =>
                _style(WebViewSource.transparentKey, enabled ? true : null),
          ),
          OutlinedButton.icon(
            onPressed:
                livePreviewEnabled &&
                    !item.layer.hidden &&
                    !item.style.containsKey(WebViewSource.originKey) &&
                    WebViewSource.of(item.style) != null
                ? onWebViewPreview
                : null,
            icon: Icon(
              webViewPreviewActive ? Icons.visibility_off : Icons.visibility,
            ),
            label: Text(
              webViewPreviewActive ? tr('Close preview') : tr('Preview'),
            ),
          ),
          Text(
            item.style.containsKey(WebViewSource.originKey)
                ? tr(
                    'Preview web views with restricted origins on your phone or Nano.',
                  )
                : livePreviewEnabled
                ? tr(
                    'The display may vary depending on the Android WebView version and site policies.',
                  )
                : tr('Enable live preview to see the page in the editor.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (metric || text)
          _choice('format', tr('Display unit'), {
            if (text) 'number': tr('Number'),
            'percent': '%',
            'ghz': 'GHz',
            'gib': 'GiB',
            'network': tr('Network speed'),
            'mediaStatus': tr('Playback status'),
            if (item.type == 'text') ...{
              'milliseconds': 'ms',
              'discordStatus': tr('Discord connection'),
              'discordChannel': tr('Discord channel status'),
              'discordVoiceServer': tr('Discord voice server address'),
            },
          }),
        if (item.type == 'graph' || item.type == 'gauge')
          _numericStyle('max', tr('Maximum')),
        if (item.type == 'value' || numericText)
          _text('totalField', tr('Total field')),
        if (item.type == 'button') ...[
          _color(
            'background',
            tr('Background color'),
            colors.secondaryContainer,
          ),
          _choice('icon', tr('Icon'), {
            'launch': tr('Run program'),
            'keyboard': tr('Shortcuts'),
            'file': tr('File'),
            'link': tr('Link'),
            'play': tr('Play'),
            'power': tr('Power'),
          }),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: onAction,
            child: Text(tr('Configure button actions')),
          ),
        ],
      ],
    );
  }
}
