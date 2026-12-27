import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'app_fonts.dart';

class DashboardPalette {
  const DashboardPalette._(this.scheme, {this.isClassic = false});

  factory DashboardPalette.fromTheme(LayoutTheme? theme) {
    final seed = parseLayoutColor(theme?.seedColor);
    if (seed == null) return classic;
    return DashboardPalette._(
      ColorScheme.fromSeed(
        seedColor: seed,
        brightness: theme!.dark ? Brightness.dark : Brightness.light,
      ),
    );
  }

  static final classic = DashboardPalette._(
    ColorScheme.fromSeed(
      seedColor: const Color(0xff74d9b3),
      brightness: Brightness.dark,
    ).copyWith(
      primary: const Color(0xff74d9b3),
      tertiary: const Color(0xff88a9f8),
      surface: const Color(0xff15231f),
      surfaceContainerLow: const Color(0xff111613),
      surfaceContainer: const Color(0xff21332d),
      surfaceContainerHighest: const Color(0xff243931),
      outlineVariant: const Color(0xff455950),
      onSurface: const Color(0xffeff8f2),
      onSurfaceVariant: const Color(0xffb5cac0),
      secondaryContainer: const Color(0xff25483e),
      onSecondaryContainer: const Color(0xffe3f8f0),
    ),
    isClassic: true,
  );

  final ColorScheme scheme;
  final bool isClassic;

  ThemeData mobileTheme() => ThemeData(
    platform: TargetPlatform.android,
    fontFamily: AppFonts.family,
    fontFamilyFallback: AppFonts.fallback,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    splashFactory: InkRipple.splashFactory,
  );

  Color? styleColor(
    JsonObject style,
    String field, {
    bool matchLegacyColors = true,
  }) {
    final overrides = style['customColors'];
    if (overrides is JsonObject) {
      if (parseLayoutColor(overrides[field]) case final custom?) return custom;
    }
    final value = style[field];
    if (!isClassic && matchLegacyColors && value is String) {
      // The shipped layouts predate theme roles and use these literal colors.
      final themed = switch (value.toUpperCase()) {
        '#FFFFFF' || '#EFF8F2' || '#E8F8F0' => scheme.onSurface,
        '#ADC2B8' || '#B5CAC0' || '#BDCEC7' => scheme.onSurfaceVariant,
        '#74D9B3' => scheme.primary,
        '#88A9F8' => scheme.tertiary,
        '#21332D' => scheme.surfaceContainer,
        '#25483E' => scheme.secondaryContainer,
        _ => null,
      };
      if (themed != null) return themed;
    }
    return parseLayoutColor(value);
  }

  ColorScheme controls(JsonObject style) {
    final foreground = styleColor(style, 'color');
    final primary = styleColor(style, 'accent');
    final background = styleColor(style, 'background');
    if (foreground == null && primary == null && background == null)
      return scheme;
    return scheme.copyWith(
      primary: primary,
      onSurface: foreground,
      onSurfaceVariant: foreground,
      surfaceContainerHighest: background,
    );
  }
}

final _hexColor = RegExp(r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');

Color? parseLayoutColor(Object? value) {
  if (value is! String || !_hexColor.hasMatch(value)) return null;
  final digits = value.substring(1);
  final number = int.tryParse(digits, radix: 16);
  if (number == null || number < 0) return null;
  return switch (digits.length) {
    6 => Color(0xff000000 | number),
    8 => Color(number),
    _ => null,
  };
}

String layoutColorHex(Color color) {
  final argb = color.toARGB32();
  final alpha = argb >> 24;
  final value = alpha == 255 ? argb & 0xffffff : argb;
  return '#${value.toRadixString(16).padLeft(alpha == 255 ? 6 : 8, '0').toUpperCase()}';
}

class PanelControlColors extends InheritedWidget {
  const PanelControlColors({
    super.key,
    required this.scheme,
    this.textOverride,
    required super.child,
  });

  final ColorScheme scheme;
  final Color? textOverride;

  static ColorScheme of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PanelControlColors>()
          ?.scheme ??
      DashboardPalette.classic.scheme;

  static Color? textOverrideOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PanelControlColors>()
      ?.textOverride;

  @override
  bool updateShouldNotify(PanelControlColors oldWidget) =>
      scheme != oldWidget.scheme || textOverride != oldWidget.textOverride;
}
