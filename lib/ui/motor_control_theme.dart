import 'package:material_ui/material_ui.dart';

/// Colours for hardware state: connection status and the emergency stop.
@immutable
class HardwareStatusTheme extends ThemeExtension<HardwareStatusTheme> {
  const HardwareStatusTheme({
    required this.connected,
    required this.scanning,
    required this.disconnected,
    required this.emergencyStop,
  });

  final Color connected;
  final Color scanning;
  final Color disconnected;
  final Color emergencyStop;

  /// Status colours used when a theme does not define its own.
  static const fallback = HardwareStatusTheme(
    connected: Color(0xFF34D399),
    scanning: Color(0xFFFBBF24),
    disconnected: Color(0xFF94A3B8),
    emergencyStop: Color(0xFFEF4444),
  );

  static HardwareStatusTheme of(BuildContext context) => Theme.of(context).extension<HardwareStatusTheme>() ?? fallback;

  @override
  HardwareStatusTheme copyWith({Color? connected, Color? scanning, Color? disconnected, Color? emergencyStop}) {
    return HardwareStatusTheme(
      connected: connected ?? this.connected,
      scanning: scanning ?? this.scanning,
      disconnected: disconnected ?? this.disconnected,
      emergencyStop: emergencyStop ?? this.emergencyStop,
    );
  }

  @override
  HardwareStatusTheme lerp(ThemeExtension<HardwareStatusTheme>? other, double t) {
    if (other is! HardwareStatusTheme) return this;
    return HardwareStatusTheme(
      connected: Color.lerp(connected, other.connected, t)!,
      scanning: Color.lerp(scanning, other.scanning, t)!,
      disconnected: Color.lerp(disconnected, other.disconnected, t)!,
      emergencyStop: Color.lerp(emergencyStop, other.emergencyStop, t)!,
    );
  }
}

/// Dark, high-contrast theme with a cyan-blue accent.
class MotorControlTheme {
  static const _bg = Color(0xFF101318);
  static const _surface = Color(0xFF1A1F26);
  static const _surfaceHigh = Color(0xFF252C36);
  static const _accent = Color(0xFF38BDF8); // High-contrast cyan-blue

  static ThemeData dark() {
    const colorScheme = ColorScheme.dark(
      primary: _accent,
      onPrimary: Color(0xFF001E2C),
      secondary: Color(0xFF818CF8),
      surface: _surface,
      surfaceContainerHighest: _surfaceHigh,
      error: Color(0xFFF87171),
      onError: Color(0xFF2B0000),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: _bg,
      colorScheme: colorScheme,
      extensions: const [HardwareStatusTheme.fallback],
      cardTheme: CardThemeData(
        color: _surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF2A323D)),
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 14,
        activeTrackColor: _accent,
        inactiveTrackColor: _surfaceHigh,
        disabledActiveTrackColor: const Color(0xFF334155),
        disabledInactiveTrackColor: const Color(0xFF1E242D),
        thumbColor: Colors.white,
        disabledThumbColor: const Color(0xFF64748B),
        overlayColor: _accent.withValues(alpha: 0.2),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 15),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 26),
        valueIndicatorColor: _accent,
        valueIndicatorTextStyle: const TextStyle(
          color: Color(0xFF001E2C),
          fontWeight: FontWeight.bold,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.3),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          side: const BorderSide(color: Color(0xFF334155)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
        ),
      ),
      textTheme: const TextTheme(
        headlineMedium: TextStyle(fontWeight: FontWeight.bold, fontFeatures: [FontFeature.tabularFigures()]),
        titleMedium: TextStyle(fontWeight: FontWeight.w600),
      ),
    );
  }
}
