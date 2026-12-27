import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

class EditorMediaStyleControl extends StatelessWidget {
  const EditorMediaStyleControl({
    super.key,
    required this.progress,
    required this.style,
    required this.palette,
    required this.onChanged,
  });

  final bool progress;
  final JsonObject style;
  final DashboardPalette palette;
  final void Function(String key, String? value) onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = palette.controls(style);
    if (progress) {
      return _picker(
        context,
        title: tr('Progress bar style'),
        styleKey: MediaProgressStyle.styleKey,
        current: MediaProgressStyle.of(style),
        options: MediaProgressStyle.values,
        label: (preset) => preset.label,
        preview: (preset) => MediaProgressBar(
          preset: preset,
          colors: colors,
          scale: .56,
          position: 49000,
          duration: 138000,
          onChanged: (_) {},
        ),
      );
    }
    return _picker(
      context,
      title: tr('Playback button style'),
      styleKey: MediaTransportStyle.styleKey,
      current: MediaTransportStyle.of(style),
      options: MediaTransportStyle.values,
      label: (preset) => preset.label,
      preview: (preset) => MediaTransportButtons(
        preset: preset,
        colors: colors,
        playing: false,
        onPrevious: _previewOnly,
        onPlayPause: _previewOnly,
        onNext: _previewOnly,
      ),
    );
  }

  Widget _picker<T extends Enum>(
    BuildContext context, {
    required String title,
    required String styleKey,
    required T current,
    required List<T> options,
    required String Function(T) label,
    required Widget Function(T) preview,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Theme.of(context).textTheme.labelMedium),
      const SizedBox(height: 4),
      OutlinedButton(
        onPressed: () async {
          final surface = palette.scheme.surface;
          final background = palette.styleColor(style, 'background');
          final next = await showDialog<T>(
            context: context,
            builder: (_) => _MediaStyleDialog(
              title: title,
              current: current,
              options: options,
              label: label,
              preview: preview,
              previewWidth: progress ? 214 : 158,
              previewBackground: background == null
                  ? surface
                  : Color.alphaBlend(background, surface),
            ),
          );
          if (!context.mounted || next == null || next == current) return;
          onChanged(styleKey, next == options.first ? null : next.name);
        },
        child: Row(
          children: [
            Expanded(child: Text(label(current))),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
      const SizedBox(height: 8),
    ],
  );
}

class _MediaStyleDialog<T extends Enum> extends StatelessWidget {
  const _MediaStyleDialog({
    required this.title,
    required this.current,
    required this.options,
    required this.label,
    required this.preview,
    required this.previewWidth,
    required this.previewBackground,
  });

  final String title;
  final T current;
  final List<T> options;
  final String Function(T) label;
  final Widget Function(T) preview;
  final double previewWidth;
  final Color previewBackground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final preset in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Semantics(
                  selected: preset == current,
                  child: Material(
                    color: preset == current
                        ? theme.colorScheme.secondaryContainer
                        : theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.pop(context, preset),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            Flexible(
                              flex: 3,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: ColoredBox(
                                  color: previewBackground,
                                  child: SizedBox(
                                    width: previewWidth,
                                    height: 52,
                                    child: ExcludeSemantics(
                                      child: ExcludeFocus(
                                        child: IgnorePointer(
                                          child: preview(preset),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                label(preset),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: preset == current
                                      ? theme.colorScheme.onSecondaryContainer
                                      : theme.colorScheme.onSurface,
                                ),
                              ),
                            ),
                            if (preset == current)
                              Icon(
                                Icons.check,
                                color: theme.colorScheme.onSecondaryContainer,
                              )
                            else
                              const SizedBox(width: 24),
                          ],
                        ),
                      ),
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
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}

void _previewOnly() {}
