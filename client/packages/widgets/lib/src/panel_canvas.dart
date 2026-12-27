import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'dashboard_palette.dart';
import 'discord_status.dart';
import 'image_corners.dart';
import 'panel_audio.dart';
import 'panel_button.dart';
import 'panel_discord.dart';
import 'panel_media.dart';
import 'panel_metrics.dart';
import 'panel_obs.dart';
import 'remote_layout_image.dart';
import 'vector_image.dart';
import 'web_view_source.dart';

export 'panel_metrics.dart' show MetricBinding, metricBindingOf;

typedef LoadLayoutImage = Future<Uint8List?> Function(String hash);

extension PanelRectangle on WidgetLayout {
  static const radiusKey = 'cornerRadius';

  bool coversCanvas(CanvasSize canvas) =>
      bounds.x == 0 &&
      bounds.y == 0 &&
      (bounds.width - canvas.width).abs() < .001 &&
      (bounds.height - canvas.height).abs() < .001;

  int get maxCornerRadius =>
      math.max(0, (math.min(bounds.width, bounds.height) / 2).floor());

  int cornerRadius(CanvasSize? canvas) {
    // Match album artwork to the card behind it without cropping existing
    // icons, photos or full-canvas backgrounds.
    final fallback = switch (type) {
      'background' when canvas != null && coversCanvas(canvas) => 0,
      'image'
          when metricBindingOf(this) != (feature: 'media', field: 'artHash') =>
        0,
      _ => 24,
    };
    final value = style[radiusKey];
    final radius = value is num && value.isFinite ? value : fallback;
    return radius.clamp(0, maxCornerRadius).round();
  }
}

class PanelCanvas extends StatelessWidget {
  static const backgroundColor = Color(0xFF15231F);
  static const widgetOverridesFeature = 'widget.overrides';

  const PanelCanvas({
    super.key,
    required this.canvas,
    required this.panel,
    this.profileText = tr,
    required this.loadImage,
    this.loadTransientImage,
    this.states = const {},
    this.history = const {},
    this.sendCommand,
    this.palette,
    this.audioDevices = const AudioDeviceLayout(),
    this.remoteImagesActive = true,
    this.webViewBuilder,
    this.webViewWidgetId,
  });

  final CanvasSize canvas;
  final Panel panel;
  final String Function(String) profileText;
  final LoadLayoutImage loadImage;
  final LoadLayoutImage? loadTransientImage;
  final Map<String, JsonObject> states;
  final Map<MetricBinding, List<double>> history;
  final bool Function(Command)? sendCommand;
  final DashboardPalette? palette;
  final AudioDeviceLayout audioDevices;
  final bool remoteImagesActive;
  final PanelWebViewBuilder? webViewBuilder;
  final String? webViewWidgetId;

  DashboardPalette get _palette => palette ?? DashboardPalette.classic;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = math.min(
        constraints.maxWidth / canvas.width,
        constraints.maxHeight / canvas.height,
      );
      if (!scale.isFinite || scale <= 0) return const SizedBox.shrink();
      return Center(
        child: SizedBox(
          width: canvas.width * scale,
          height: canvas.height * scale,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: _palette.scheme.surface),
                for (final item in panel.widgets.where(
                  (item) => !item.layer.hidden,
                ))
                  Positioned(
                    key: ValueKey(item.id),
                    left: item.bounds.x * scale,
                    top: item.bounds.y * scale,
                    width: item.bounds.width * scale,
                    height: item.bounds.height * scale,
                    child: ClipRect(child: _buildWidget(item, scale)),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _buildWidget(WidgetLayout item, double scale) {
    final style = item.styleFor(profileText);
    final override = states[widgetOverridesFeature]?[item.id];
    final colors = _palette.scheme;
    final color = _palette.styleColor(style, 'color');
    final background = _palette.styleColor(style, 'background');
    late final controlColors = _palette.controls(style);
    final binding = metricBindingOf(item);
    late final radius = item.cornerRadius(canvas) * scale;
    final fields = binding == null ? null : states[binding.feature];
    final value = binding == null ? null : fields?[binding.field];
    final boundImage = value is String && value.isNotEmpty ? value : null;
    late final imageOverride = switch (override) {
      {'type': 'imageUrl', 'url': final String url} => ImageUrlSource.of({
        ...style,
        ImageUrlSource.urlKey: url,
      }),
      _ => null,
    };
    late final assetOverride = switch (override) {
      {'type': 'imageAsset', 'hash': final String hash} => hash,
      _ => null,
    };
    late final imageUrl =
        imageOverride ??
        (assetOverride == null && boundImage == null
            ? ImageUrlSource.of(style)
            : null);
    late final imageHash = assetOverride ?? boundImage ?? style['hash'];
    late final liveImage =
        assetOverride == null && binding?.feature == ObsWidget.previewFeature;
    late final imageTint = _palette.styleColor(
      style,
      'tint',
      matchLegacyColors: false,
    );
    late final imageAlt = style['alt'] is String
        ? style['alt'] as String
        : null;
    late final imageFit = switch (style['fit']) {
      'cover' => BoxFit.cover,
      'fill' => BoxFit.fill,
      _ => BoxFit.contain,
    };
    final slider = item.type == 'slider'
        ? DiscordVoiceWidget.sliderFor(binding?.feature, binding?.field)
        : null;
    final content = switch (item.type) {
      'text' => _buildText(style, binding, fields, value, color, scale),
      'shape' || 'background' => _shape(
        style,
        radius,
        _palette.styleColor(
              style,
              'fill',
              matchLegacyColors: item.type == 'shape',
            ) ??
            color ??
            (item.type == 'background' ? colors.surface : Colors.transparent),
      ),
      'button' => PanelButton(
        id: item.id,
        label: style['text'] is String ? style['text'] as String : item.id,
        icon: style['icon'],
        background: background ?? colors.secondaryContainer,
        foreground: color ?? colors.onSecondaryContainer,
        textSize: _fontSize(style['fontSize']) * scale,
        scale: scale,
        command: sendCommand,
        result: value,
      ),
      'value' ||
      'gauge' ||
      'graph' ||
      'diskList' => _metric(item, scale, color),
      'image' => switch (imageUrl) {
        final source? => RemoteLayoutImage(
          source: source,
          active: remoteImagesActive,
          radius: radius,
          alt: imageAlt,
          fit: imageFit,
          tint: imageTint,
        ),
        null when imageHash is String => _LayoutImage(
          hash: imageHash,
          radius: radius,
          alt: imageAlt,
          fit: imageFit,
          tint: imageTint,
          load: liveImage ? loadTransientImage ?? loadImage : loadImage,
          gaplessPlayback: liveImage,
        ),
        _ => const SizedBox.shrink(),
      },
      'webView' => _webView(item, scale, switch (override) {
        {'type': 'webUrl', 'url': final String url} => url,
        _ => null,
      }),
      _ when ObsWidget.titles.containsKey(item.type) => PanelObs(
        item: item,
        panelId: panel.id,
        data: fields ?? const {},
        scale: scale,
        send: sendCommand,
        previewImage: item.type == ObsWidget.preview && value is String
            ? _LayoutImage(
                hash: value,
                alt: tr('OBS program view'),
                fit: BoxFit.contain,
                load: loadTransientImage ?? loadImage,
                gaplessPlayback: true,
              )
            : null,
      ),
      'mediaSessions' || 'mediaTransport' || 'mediaProgress' => PanelMedia(
        type: item.type,
        data: fields ?? const {},
        scale: scale,
        command: sendCommand,
        style: style,
      ),
      'audioOutputs' || 'audioInputs' || 'audioMixer' => PanelAudio(
        type: item.type,
        data: fields ?? const {},
        scale: scale,
        command: sendCommand,
        style: style,
        audioDevices: audioDevices,
        icon: (hash) => _LayoutImage(
          hash: hash,
          alt: null,
          fit: BoxFit.contain,
          load: loadImage,
        ),
      ),
      'slider' when slider == null => Center(
        child: Text(
          tr('No data source'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 19 * scale,
          ),
        ),
      ),
      _
          when const {
                'slider',
                'discordSummary',
                'discordControls',
                'discordLevels',
                'discordMembers',
                DiscordTriggerAction.widgetType,
              }.contains(item.type) ||
              DiscordVoiceWidget.fromType(item.type) != null =>
        PanelDiscord(
          type: slider?.type ?? item.type,
          fields: fields ?? const {},
          scale: scale,
          send: sendCommand,
          panelId: panel.id,
          widgetId: item.id,
          style: style,
          colorScheme: controlColors,
          labelColor: color,
        ),
      _ => const SizedBox.shrink(),
    };
    if (item.type == 'button' ||
        item.type == 'shape' ||
        item.type == 'background') {
      return content;
    }
    if (item.type == 'image' && background != null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: content,
      );
    }
    final styled = background == null
        ? content
        : ColoredBox(color: background, child: content);
    return switch (content) {
      PanelAudio() ||
      PanelMedia() ||
      PanelDiscord() ||
      PanelObs() => PanelControlColors(
        scheme: controlColors,
        textOverride: color,
        child: styled,
      ),
      _ => styled,
    };
  }

  Widget _webView(WidgetLayout item, double scale, String? address) {
    final style = address == null
        ? item.style
        : {...item.style, WebViewSource.urlKey: address};
    final source = WebViewSource.of(style);
    final builder = webViewBuilder;
    if (source != null &&
        builder != null &&
        (webViewWidgetId == null || webViewWidgetId == item.id)) {
      return builder(source);
    }

    final colors = _palette.scheme;
    final label = switch (source) {
      final source? => tr('{p0} · Web view', [source.url.host]),
      null when style.containsKey(WebViewSource.urlKey) => tr(
        'Check the web address.',
      ),
      null => tr('Enter a web address.'),
    };
    return ColoredBox(
      color: style[WebViewSource.transparentKey] == true
          ? Colors.transparent
          : colors.surfaceContainerHighest,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 22 * scale,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildText(
    JsonObject style,
    MetricBinding? binding,
    JsonObject? fields,
    Object? value,
    Color? color,
    double scale,
  ) {
    final format =
        style['format'] ?? defaultTextFormat(binding?.feature, binding?.field);
    final numeric =
        numericTextFormats.contains(format) || (format == null && value is num);
    final alignment = switch (style['align']) {
      'center' => Alignment.center,
      'right' => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };
    final total = fields?[style['totalField']];
    final text = Text(
      numeric
          ? [
              if (style['label'] case final String label) label,
              formatMetricValue(value, format),
              if (total != null) '/ ${formatMetricValue(total, format)}',
            ].join(' ')
          : _text(value, style, fields, format),
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color:
            color ??
            (numeric
                ? _palette.scheme.primary
                : _palette.isClassic
                ? Colors.white
                : _palette.scheme.onSurface),
        fontSize: _fontSize(style['fontSize']) * scale,
        fontWeight: switch (style['bold']) {
          true => FontWeight.bold,
          false => FontWeight.normal,
          _ => numeric ? FontWeight.w600 : null,
        },
      ),
    );
    return Align(
      alignment: alignment,
      child: numeric
          ? FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: text)
          : text,
    );
  }

  Widget _metric(WidgetLayout item, double scale, Color? color) {
    final binding = metricBindingOf(item);
    final values = binding == null ? null : states[binding.feature];
    final size = _fontSize(item.style['fontSize']) * scale;
    return PanelMetric(
      type: item.type,
      style: item.styleFor(profileText),
      value: binding == null ? null : values?[binding.field],
      total: values?[item.style['totalField']],
      samples: history[binding] ?? const [],
      color: color ?? _palette.scheme.primary,
      trackColor: _palette.styleColor(item.style, 'track'),
      fontSize: size,
      scale: scale,
    );
  }
}

String _text(
  Object? value,
  JsonObject style,
  JsonObject? fields,
  Object? format,
) {
  final text = value is String && value.isNotEmpty ? value : null;
  final region = fields?['region'];
  return switch (format) {
    'discordStatus' => discordStatusText(value),
    'discordChannel' =>
      fields?['status'] == 'connected'
          ? text ?? tr('No voice channel connected')
          : discordStatusText(fields?['status']),
    'discordVoiceServer' => text ?? (region is String ? region : ''),
    'obsStatus' => obsConnectionLabel(value),
    'obsToggle' => switch (value) {
      true => tr('On'),
      false => tr('Off'),
      _ => '—',
    },
    'obsTime' => text?.split('.').first ?? '—',
    'milliseconds' =>
      value is num && value.isFinite ? '${value.round()} ms' : '',
    _ => switch (value) {
      String value when value.isNotEmpty => value,
      {'playing': true} when format == 'mediaStatus' => tr('Playing'),
      {'playing': false} when format == 'mediaStatus' => tr('Pause'),
      _ => style['text'] is String ? style['text'] as String : '',
    },
  };
}

Widget _shape(JsonObject style, double radius, Color color) {
  final fill = ColoredBox(color: color);
  if (style['shape'] == 'ellipse') return ClipOval(child: fill);
  if (radius == 0) return fill;
  return ClipRRect(borderRadius: BorderRadius.circular(radius), child: fill);
}

double _fontSize(Object? value) =>
    value is num && value.isFinite && value > 0 ? value.toDouble() : 24;

class _LayoutImage extends StatefulWidget {
  const _LayoutImage({
    required this.hash,
    required this.alt,
    required this.fit,
    required this.load,
    this.radius = 0,
    this.tint,
    this.gaplessPlayback = false,
  });

  final String hash;
  final String? alt;
  final BoxFit fit;
  final LoadLayoutImage load;
  final double radius;
  final Color? tint;
  final bool gaplessPlayback;

  @override
  State<_LayoutImage> createState() => _LayoutImageState();
}

class _LayoutImageState extends State<_LayoutImage> {
  late Future<Uint8List?> _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = widget.load(widget.hash);
  }

  @override
  void didUpdateWidget(_LayoutImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hash != widget.hash || oldWidget.load != widget.load) {
      _bytes = widget.load(widget.hash);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _bytes,
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      if (bytes == null) return const SizedBox.shrink();
      if (isSvgImage(bytes)) {
        return clipImageCorners(
          widget.fit,
          widget.radius,
          svgLayoutImage(
            bytes,
            fit: widget.fit,
            alt: widget.alt,
            tint: widget.tint,
          ),
        );
      }
      return LayoutBuilder(
        builder: (context, size) {
          final density = MediaQuery.devicePixelRatioOf(context);
          return clipImageCorners(
            widget.fit,
            widget.radius,
            Image(
              image: ResizeImage(
                MemoryImage(bytes),
                width: (size.maxWidth * density).ceil().clamp(1, 2048),
                height: (size.maxHeight * density).ceil().clamp(1, 2048),
                policy: ResizeImagePolicy.fit,
              ),
              fit: widget.fit,
              gaplessPlayback: widget.gaplessPlayback,
              semanticLabel: widget.alt,
              color: widget.tint,
              colorBlendMode: BlendMode.srcIn,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          );
        },
      );
    },
  );
}
