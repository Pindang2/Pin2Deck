import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:flutter/material.dart';

import 'nano_stream_settings.dart';

class NanoStreamDialog extends StatefulWidget {
  const NanoStreamDialog({
    super.key,
    required this.name,
    required this.initial,
    required this.viewport,
    required this.onSave,
  });

  final String name;
  final NanoStreamSettings initial;
  final Size? viewport;
  final Future<bool> Function(NanoStreamSettings) onSave;

  @override
  State<NanoStreamDialog> createState() => _NanoStreamDialogState();
}

class _NanoStreamDialogState extends State<NanoStreamDialog> {
  late NanoStreamSettings _settings = widget.initial;
  bool _saving = false;
  bool _saveFailed = false;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      if (await widget.onSave(_settings)) {
        if (mounted) Navigator.pop(context, true);
        return;
      }
    } on Exception {
      // Keep the selected values available if the host disconnects.
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewport = widget.viewport;
    final frame = viewport == null
        ? null
        : nanoFrameSize(viewport, _settings.resolutionPercent);
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(tr('Nano connection settings')),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.name, style: theme.textTheme.titleSmall),
              const SizedBox(height: 20),
              _label(tr('Resolution'), '${_settings.resolutionPercent}%'),
              Slider(
                value: _settings.resolutionPercent.toDouble(),
                min: nanoMinResolution.toDouble(),
                max: nanoMaxResolution.toDouble(),
                divisions:
                    (nanoMaxResolution - nanoMinResolution) ~/
                    nanoResolutionStep,
                label: '${_settings.resolutionPercent}%',
                semanticFormatterCallback: (value) =>
                    tr('Resolution {p0}%', [value.round()]),
                onChanged: _saving
                    ? null
                    : (value) => setState(
                        () => _settings = (
                          resolutionPercent: value.round(),
                          fps: _settings.fps,
                        ),
                      ),
              ),
              Text(
                frame != null && viewport != null
                    ? tr('Device {p0} · Max stream {p1}', [
                        _dimensions(viewport),
                        _dimensions(frame),
                      ])
                    : tr('Based on device resolution · Up to 1280 × 960'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 20),
              _label(tr('Maximum FPS'), '${_settings.fps} fps'),
              Slider(
                value: _settings.fps.toDouble(),
                min: nanoMinFps.toDouble(),
                max: nanoMaxFps.toDouble(),
                divisions: nanoMaxFps - nanoMinFps,
                label: '${_settings.fps} fps',
                semanticFormatterCallback: (value) =>
                    tr('Up to {p0} FPS', [value.round()]),
                onChanged: _saving
                    ? null
                    : (value) => setState(
                        () => _settings = (
                          resolutionPercent: _settings.resolutionPercent,
                          fps: value.round(),
                        ),
                      ),
              ),
              if (_saveFailed)
                Text(
                  tr('Could not save Nano connection settings.'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: _saving || _settings == widget.initial ? null : _save,
            child: Text(tr('Apply')),
          ),
        ],
      ),
    );
  }

  Widget _label(String name, String value) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [Text(name), Text(value)],
  );

  String _dimensions(Size size) =>
      '${size.width.ceil()} × ${size.height.ceil()}';
}
