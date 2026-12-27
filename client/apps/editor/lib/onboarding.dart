import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:flutter/material.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'android_install_dialog.dart';
import 'device_settings.dart';
import 'editor_profiles.dart';
import 'editor_rpc.dart';

class EditorOnboarding extends StatefulWidget {
  const EditorOnboarding({
    super.key,
    required this.rpc,
    required this.onComplete,
    this.profiles,
    this.onAppearance,
    this.onLanguage,
  });

  final EditorRpc rpc;
  final EditorProfiles? profiles;
  final VoidCallback onComplete;
  final VoidCallback? onAppearance;
  final VoidCallback? onLanguage;

  @override
  State<EditorOnboarding> createState() => _EditorOnboardingState();
}

class _EditorOnboardingState extends State<EditorOnboarding> {
  bool _started = false;
  bool _saving = false;
  bool _switching = false;
  String? _error;

  Future<void> _switchProfile(String id) async {
    final active = widget.profiles?.active;
    if (active == null || id == active || _switching || _saving) return;
    setState(() {
      _switching = true;
      _error = null;
    });
    try {
      await widget.rpc.changeProfile(active, {'operation': 'switch', 'id': id});
    } on Exception {
      if (mounted) {
        setState(() => _error = 'Could not switch profiles. Try again.');
      }
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _finish() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final reply = await widget.rpc.request('editor.onboarding.complete');
      if (!mounted) return;
      if (reply['ok'] == true) {
        widget.onComplete();
        return;
      }
    } on Exception {
      if (!mounted) return;
    }
    setState(() {
      _saving = false;
      _error =
          'Could not save setup completion. Connect to the host and try again.';
    });
  }

  Future<void> _connectPhone(BuildContext context) async {
    final continueToEditor = await showDialog<bool>(
      context: context,
      builder: (_) => DeviceSettings.onboarding(rpc: widget.rpc),
    );
    if (mounted && continueToEditor == true) await _finish();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: Stack(
      fit: StackFit.expand,
      children: [
        LayoutBuilder(
          builder: (context, bounds) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: bounds.maxHeight),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 48,
                  ),
                  child: _step(context),
                ),
              ),
            ),
          ),
        ),
        if (widget.onLanguage != null || widget.onAppearance != null)
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.onLanguage case final onLanguage?)
                  Flexible(
                    child: TextButton.icon(
                      onPressed: onLanguage,
                      icon: const Icon(Icons.language),
                      label: Text(
                        tr('Language'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                if (widget.onAppearance case final onAppearance?)
                  IconButton(
                    onPressed: onAppearance,
                    tooltip: tr('Editor theme'),
                    icon: const Icon(Icons.brightness_6_outlined),
                  ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _step(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      key: ValueKey(_started),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_started) ...[
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Pin2DeckWordmark(color: colors.onSurface, height: 42),
          ),
          const SizedBox(height: 24),
        ],
        Semantics(
          header: true,
          child: Text(
            _started ? tr('Connect a device') : tr('Welcome!'),
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _started
              ? tr('Is your phone ready?')
              : tr('Discover more than a macro pad.'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        SizedBox(height: _started ? 28 : 48),
        if (widget.profiles case final profiles? when _started) ...[
          Text(tr('Initial profile'), style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in profiles.names.entries)
                ChoiceChip(
                  showCheckmark: false,
                  avatar: Icon(switch (entry.key) {
                    'portrait' => Icons.stay_current_portrait,
                    'landscape' || 'main' => Icons.stay_current_landscape,
                    _ => Icons.dashboard_outlined,
                  }, size: 18),
                  label: Text(profiles.displayName(entry.key)),
                  selected: profiles.active == entry.key,
                  onSelected: _saving || _switching
                      ? null
                      : (_) => _switchProfile(entry.key),
                ),
            ],
          ),
          const SizedBox(height: 24),
        ],
        SizedBox(
          width: 240,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_started)
                FilledButton(
                  autofocus: true,
                  onPressed: () => setState(() => _started = true),
                  child: Text(tr('Get started')),
                )
              else ...[
                OutlinedButton(
                  onPressed: _saving || _switching
                      ? null
                      : () => showAndroidInstallDialog(context, widget.rpc),
                  child: Text(tr('Install Pin2Deck on your phone')),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  autofocus: true,
                  onPressed: _saving || _switching
                      ? null
                      : () => _connectPhone(context),
                  child: Text(tr('Pair phone')),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _saving || _switching ? null : _finish,
                  child: Text(
                    _saving ? tr('Finishing setup…') : tr('Skip for now'),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_error case final error?) ...[
          const SizedBox(height: 16),
          Semantics(
            liveRegion: true,
            child: Text(
              tr(error),
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.error),
            ),
          ),
        ],
      ],
    );
  }
}
