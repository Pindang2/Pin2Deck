import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

const defaultPanelZoom = 100;
const minPanelZoom = 75;
const maxPanelZoom = 200;
const panelZoomStep = 5;

enum AppScreenOrientation {
  automatic('Use device settings', []),
  portrait('Portrait', [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]),
  landscape('Landscape', [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  const AppScreenOrientation(this._label, this.orientations);

  final String _label;
  String get label => tr(_label);
  final List<DeviceOrientation> orientations;

  static AppScreenOrientation restore(String? value) =>
      values.where((orientation) => orientation.name == value).firstOrNull ??
      automatic;
}

int restorePanelZoom(String? value) {
  final percent = int.tryParse(value ?? '');
  if (percent == null ||
      percent < minPanelZoom ||
      percent > maxPanelZoom ||
      percent % panelZoomStep != 0) {
    return defaultPanelZoom;
  }
  return percent;
}

class AppSettingsPage extends StatefulWidget {
  const AppSettingsPage({
    super.key,
    required this.panelZoom,
    required this.onPanelZoomChanged,
    required this.orientation,
    required this.onOrientationChanged,
    this.appVersion,
    this.language,
    this.onLanguageChanged,
  });

  final int panelZoom;
  final ValueChanged<int> onPanelZoomChanged;
  final AppScreenOrientation orientation;
  final Future<bool> Function(AppScreenOrientation) onOrientationChanged;
  final String? appVersion;
  final String? language;
  final Future<void> Function(String?)? onLanguageChanged;

  @override
  State<AppSettingsPage> createState() => _AppSettingsPageState();
}

class _AppSettingsPageState extends State<AppSettingsPage> {
  late int _zoom = widget.panelZoom;
  late AppScreenOrientation _orientation = widget.orientation;
  bool _changingOrientation = false;
  late String? _language = widget.language;
  bool _changingLanguage = false;

  Future<void> _chooseLanguage() async {
    if (_changingLanguage) return;
    _changingLanguage = true;
    try {
      final choice = await showDialog<String>(
        context: context,
        builder: (_) => DeckLanguageDialog(selected: _language),
      );
      if (!mounted || choice == null) return;
      final tag = choice == DeckLanguageDialog.system ? null : choice;
      if (tag == _language) return;
      await widget.onLanguageChanged!(tag);
      if (mounted) setState(() => _language = tag);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Could not save the language setting.'))),
        );
      }
    } finally {
      _changingLanguage = false;
    }
  }

  Future<void> _changeOrientation(AppScreenOrientation? next) async {
    if (next == null || next == _orientation || _changingOrientation) return;
    setState(() => _changingOrientation = true);
    final applied = await widget.onOrientationChanged(next);
    if (!mounted) return;
    setState(() {
      if (applied) _orientation = next;
      _changingOrientation = false;
    });
  }

  void _reset() {
    setState(() => _zoom = defaultPanelZoom);
    widget.onPanelZoomChanged(_zoom);
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(
      context,
    ); // Rebuild this open route on language changes.
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 540;
    final orientationPicker = DropdownButton<AppScreenOrientation>(
      isExpanded: true,
      value: _orientation,
      items: [
        for (final orientation in AppScreenOrientation.values)
          DropdownMenuItem(
            value: orientation,
            child: Text(
              orientation.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: _changingOrientation ? null : _changeOrientation,
    );
    return Scaffold(
      appBar: AppBar(title: Text(tr('App settings'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.onLanguageChanged != null)
                      ListTile(
                        leading: const Icon(Icons.language),
                        title: Text(tr('Language')),
                        subtitle: Text(
                          deckLanguageNames[_language] ?? tr('System default'),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _chooseLanguage,
                      ),
                    ListTile(
                      leading: const Icon(Icons.screen_rotation_outlined),
                      title: Text(tr('Screen orientation')),
                      subtitle: narrow ? orientationPicker : null,
                      trailing: narrow
                          ? null
                          : SizedBox(width: 225, child: orientationPicker),
                    ),
                    const SizedBox(height: 8),
                    Card(
                      margin: EdgeInsets.zero,
                      elevation: 0,
                      color: colors.surfaceContainer,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.zoom_in, color: colors.primary),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    tr('Panel zoom'),
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                Text(
                                  '$_zoom%',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: colors.primary,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: _zoom.toDouble(),
                              min: minPanelZoom.toDouble(),
                              max: maxPanelZoom.toDouble(),
                              divisions:
                                  (maxPanelZoom - minPanelZoom) ~/
                                  panelZoomStep,
                              label: '$_zoom%',
                              semanticFormatterCallback: (value) =>
                                  '${value.round()}%',
                              onChanged: (value) =>
                                  setState(() => _zoom = value.round()),
                              onChangeEnd: (value) =>
                                  widget.onPanelZoomChanged(value.round()),
                            ),
                            Text(
                              tr(
                                '100% fits the screen. After zooming in, enable pan mode at the top and drag the panel.',
                              ),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: TextButton(
                                onPressed: _zoom == defaultPanelZoom
                                    ? null
                                    : _reset,
                                child: Text(tr('Fit to screen')),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(tr('Open source licenses')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => showPin2DeckLicenses(context),
                    ),
                    if (widget.appVersion case final version?
                        when version.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.info_outline),
                        title: Text(tr('App version')),
                        subtitle: Text(tr('Version {p0}', [version])),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
