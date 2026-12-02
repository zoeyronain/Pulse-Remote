import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';

import 'motor_control_theme.dart';

/// Default accent: the original purple.
const defaultScheme = FlexScheme.deepPurple;

const _subThemes = FlexSubThemesData(
  defaultRadius: 20,
  sliderTrackHeight: 10,
  sliderValueIndicatorType: FlexSliderIndicatorType.rectangular,
  chipRadius: 12,
  navigationBarIndicatorRadius: 16,
);

/// The app theme, built with FlexColorScheme. Uses the curated [scheme], or
/// a palette generated from [seed] when given. [trueBlack] makes dark
/// backgrounds pure black (saves battery on OLED screens).
ThemeData buildTheme(Brightness brightness, {FlexScheme scheme = defaultScheme, Color? seed, bool trueBlack = false}) {
  final colors = seed == null ? null : FlexSchemeColor.from(primary: seed);
  // Generate full Material 3 tones from a custom colour so any pick works.
  final keyColors = seed == null ? null : const FlexKeyColors(useSecondary: true, useTertiary: true);
  final base = brightness == Brightness.dark
      ? FlexThemeData.dark(
          scheme: seed == null ? scheme : null,
          colors: colors,
          keyColors: keyColors,
          darkIsTrueBlack: trueBlack,
          subThemesData: _subThemes,
          surfaceMode: FlexSurfaceMode.highScaffoldLowSurface,
          blendLevel: 12,
        )
      : FlexThemeData.light(
          scheme: seed == null ? scheme : null,
          colors: colors,
          keyColors: keyColors,
          subThemesData: _subThemes,
          surfaceMode: FlexSurfaceMode.highScaffoldLowSurface,
          blendLevel: 8,
        );
  return base.copyWith(
    extensions: const [HardwareStatusTheme.fallback],
    sliderTheme: base.sliderTheme.copyWith(showValueIndicator: ShowValueIndicator.onDrag),
    cardTheme: base.cardTheme.copyWith(elevation: 0, color: base.colorScheme.surfaceContainerHigh),
  );
}
