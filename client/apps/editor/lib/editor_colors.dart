import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

JsonObject withCustomWidgetColor(
  JsonObject style,
  String field,
  Color? color, {
  String? fallback,
}) {
  final next = {...style};
  final raw = style['customColors'];
  final custom = <String, Object?>{if (raw is JsonObject) ...raw};
  if (color != null) {
    final hex = layoutColorHex(color);
    custom[field] = hex;
    next[field] = hex;
  } else {
    custom.remove(field);
    if (fallback == null) {
      next.remove(field);
    } else {
      next[field] = fallback;
    }
  }
  if (custom.isEmpty) {
    next.remove('customColors');
  } else {
    next['customColors'] = custom;
  }
  return next;
}

class EditorColorControl extends StatelessWidget {
  const EditorColorControl({
    super.key,
    required this.label,
    required this.color,
    required this.palette,
    required this.onChanged,
    this.unsetLabel,
  });

  final String label;
  final Color? color;
  final DashboardPalette palette;
  final ValueChanged<Color?> onChanged;
  final String? unsetLabel;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: () async {
      final choice = await _pickColor(
        context,
        label: label,
        initial: color ?? palette.scheme.primary,
        palette: palette,
        allowReset: true,
        resetLabel: unsetLabel ?? tr('Theme default'),
      );
      if (context.mounted && choice != null) onChanged(choice.color);
    },
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 11),
    ),
    child: Row(
      children: [
        if (color case final current?)
          _Swatch(current)
        else
          const Icon(Icons.format_color_reset_outlined, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 4),
        Text(
          color == null
              ? unsetLabel ?? tr('Theme default')
              : layoutColorHex(color!),
          style: const TextStyle(fontSize: 11),
        ),
      ],
    ),
  );
}

Future<({Color? color})?> _pickColor(
  BuildContext context, {
  required String label,
  required Color initial,
  required DashboardPalette palette,
  bool allowReset = false,
  bool opaque = false,
  String resetLabel = 'Theme default',
}) => showDialog<({Color? color})>(
  context: context,
  // Keep slider indicators and text overlays inside the dialog's semantics
  // subtree, including while the route is entering or leaving.
  builder: (_) => Overlay.wrap(
    child: _ColorDialog(
      label: label,
      initial: initial,
      palette: palette,
      allowReset: allowReset,
      opaque: opaque,
      resetLabel: resetLabel,
    ),
  ),
);

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({
    required this.label,
    required this.initial,
    required this.palette,
    required this.allowReset,
    required this.opaque,
    required this.resetLabel,
  });

  final String label;
  final Color initial;
  final DashboardPalette palette;
  final bool allowReset;
  final bool opaque;
  final String resetLabel;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late final _hex = TextEditingController(text: layoutColorHex(widget.initial));
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  bool _invalid = false;

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _select(HSVColor value) {
    final hex = layoutColorHex(value.toColor());
    setState(() {
      _hsv = value;
      _invalid = false;
      _hex.value = TextEditingValue(
        text: hex,
        selection: TextSelection.collapsed(offset: hex.length),
      );
    });
  }

  void _editHex(String input) {
    final text = input.trim();
    final hex = text.startsWith('#') ? text : '#$text';
    final color = widget.opaque && hex.length != 7
        ? null
        : parseLayoutColor(hex);
    setState(() {
      _invalid = color == null;
      if (color != null) _hsv = HSVColor.fromColor(color);
    });
  }

  Widget _slider(
    String label,
    double value,
    double max,
    ValueChanged<double> onChanged,
  ) => Row(
    children: [
      SizedBox(width: 48, child: Text(label)),
      Expanded(
        child: Slider(
          value: value,
          max: max,
          onChanged: onChanged,
          semanticFormatterCallback: (next) => '$label ${next.round()}',
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final colors = widget.palette.scheme;
    return AlertDialog(
      title: Text(widget.label),
      scrollable: true,
      content: SizedBox(
        width: 370,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final color in {
                  colors.primary,
                  colors.secondary,
                  colors.tertiary,
                  colors.surface,
                  colors.surfaceContainer,
                  colors.onSurface,
                  Colors.white,
                  Colors.black,
                })
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: layoutColorHex(color),
                    onPressed: () => _select(HSVColor.fromColor(color)),
                    icon: _Swatch(color),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _hex,
              onChanged: _editHex,
              decoration: InputDecoration(
                labelText: tr('HEX color'),
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(10),
                  child: _Swatch(_hsv.toColor()),
                ),
                errorText: _invalid
                    ? (widget.opaque
                          ? tr('Enter a color in #RRGGBB format.')
                          : tr('Enter a color in #RRGGBB or #AARRGGBB format.'))
                    : null,
              ),
            ),
            _slider(
              tr('Hue'),
              _hsv.hue,
              360,
              (value) => _select(_hsv.withHue(value)),
            ),
            _slider(
              tr('Saturation'),
              _hsv.saturation * 100,
              100,
              (value) => _select(_hsv.withSaturation(value / 100)),
            ),
            _slider(
              tr('Brightness'),
              _hsv.value * 100,
              100,
              (value) => _select(_hsv.withValue(value / 100)),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.allowReset)
          TextButton(
            onPressed: () => Navigator.pop(context, (color: null)),
            child: Text(widget.resetLabel),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _invalid
              ? null
              : () => Navigator.pop(context, (color: _hsv.toColor())),
          child: Text(tr('Apply')),
        ),
      ],
    );
  }
}

class ClientThemeDialog extends StatefulWidget {
  const ClientThemeDialog({super.key, required this.initial});

  final LayoutTheme? initial;

  @override
  State<ClientThemeDialog> createState() => _ClientThemeDialogState();
}

class _ClientThemeDialogState extends State<ClientThemeDialog> {
  static final _presets = {
    tr('Purple'): '#6750A4',
    tr('Blue'): '#3F64BA',
    tr('Teal'): '#007C75',
    tr('Green'): '#46753C',
    tr('Orange'): '#B65F20',
    tr('Pink'): '#B4447C',
  };

  late LayoutTheme? _theme = widget.initial;

  void _setSeed(String seed) => setState(
    () => _theme = LayoutTheme(seedColor: seed, dark: _theme?.dark ?? true),
  );

  @override
  Widget build(BuildContext context) {
    final selected = _theme?.seedColor;
    final palette = DashboardPalette.fromTheme(_theme);
    final colors = palette.scheme;
    return AlertDialog(
      title: Text(tr('Client color theme')),
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Material 3 presets')),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text(tr('Pin2Deck default')),
                  selected: selected == null,
                  onSelected: (_) => setState(() => _theme = null),
                ),
                for (final entry in _presets.entries)
                  ChoiceChip(
                    avatar: _Swatch(parseLayoutColor(entry.value)!),
                    label: Text(entry.key),
                    selected: selected == entry.value,
                    onSelected: (_) => _setSeed(entry.value),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.colorize_outlined),
              label: Text(tr('Primary color  {p0}', [selected ?? '#74D9B3'])),
              onPressed: () async {
                final picked = await _pickColor(
                  context,
                  label: tr('Primary color'),
                  initial: parseLayoutColor(selected) ?? colors.primary,
                  palette: palette,
                  opaque: true,
                );
                if (!mounted) return;
                if (picked?.color case final color?) {
                  _setSeed(layoutColorHex(color));
                }
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Dark theme')),
              value: _theme?.dark ?? true,
              onChanged: (dark) => setState(
                () => _theme = LayoutTheme(
                  seedColor: selected ?? '#74D9B3',
                  dark: dark,
                ),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: ColoredBox(
                color: colors.surface,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Pin2Deck',
                          style: TextStyle(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      _Swatch(colors.surfaceContainer),
                      const SizedBox(width: 8),
                      _Swatch(colors.primary),
                      const SizedBox(width: 8),
                      _Swatch(colors.tertiary),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (theme: _theme)),
          child: Text(tr('Apply')),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 19,
    height: 19,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
  );
}
