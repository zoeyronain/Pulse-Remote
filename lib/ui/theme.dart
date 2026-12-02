import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';

import 'motor_control_theme.dart';

/// Purple app theme built with FlexColorScheme.
const _scheme = FlexScheme.deepPurple;

const _subThemes = FlexSubThemesData(
  defaultRadius: 20,
  sliderTrackHeight: 10,
  sliderValueIndicatorType: FlexSliderIndicatorType.rectangular,
  chipRadius: 12,
  navigationBarIndicatorRadius: 16,
);

ThemeData buildTheme(Brightness brightness) {
  final base = brightness == Brightness.dark
      ? FlexThemeData.dark(
          scheme: _scheme,
          subThemesData: _subThemes,
          surfaceMode: FlexSurfaceMode.highScaffoldLowSurface,
          blendLevel: 12,
        )
      : FlexThemeData.light(
          scheme: _scheme,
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
