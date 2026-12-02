import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'motor_control_theme.dart';
import 'theme.dart';

enum AppTheme {
  /// Material theme in your accent colour, light or dark.
  accent('Colour theme'),

  /// The fixed dark, cyan "motor control" look.
  motorControl('Motor control');

  const AppTheme(this.label);
  final String label;
}

/// Ready-made accent colours (curated FlexColorScheme palettes).
const accentPresets = <String, FlexScheme>{
  'Purple': FlexScheme.deepPurple,
  'Violet': FlexScheme.purpleM3,
  'Indigo': FlexScheme.indigoM3,
  'Blue': FlexScheme.blueM3,
  'Cyan': FlexScheme.cyanM3,
  'Teal': FlexScheme.tealM3,
  'Green': FlexScheme.greenM3,
  'Amber': FlexScheme.amber,
  'Orange': FlexScheme.orangeM3,
  'Red': FlexScheme.redM3,
  'Pink': FlexScheme.pinkM3,
  'Sakura': FlexScheme.sakura,
};

/// Swatch colour shown for a preset.
Color presetSwatch(FlexScheme s) => FlexColor.schemes[s]!.light.primary;

/// The chosen look, remembered on the device.
class ThemeController extends ChangeNotifier {
  static const _styleKey = 'app_theme';
  static const _presetKey = 'theme_accent';
  static const _customKey = 'theme_custom_color';
  static const _modeKey = 'theme_mode';
  static const _blackKey = 'theme_true_black';

  AppTheme theme = AppTheme.accent;

  /// Name of the accent preset, or null when [customColor] is used.
  String? preset = 'Purple';
  Color? customColor;

  /// Dark by default, as the app always was.
  ThemeMode mode = ThemeMode.dark;
  bool trueBlack = false;

  FlexScheme get _scheme => accentPresets[preset] ?? defaultScheme;

  /// The colour that stands for the current accent (for swatches).
  Color get accentColor => customColor ?? presetSwatch(_scheme);

  ThemeData get light => switch (theme) {
    AppTheme.accent => buildTheme(Brightness.light, scheme: _scheme, seed: customColor),
    AppTheme.motorControl => MotorControlTheme.dark(),
  };

  ThemeData get dark => switch (theme) {
    AppTheme.accent => buildTheme(Brightness.dark, scheme: _scheme, seed: customColor, trueBlack: trueBlack),
    AppTheme.motorControl => MotorControlTheme.dark(),
  };

  /// Motor control is dark only.
  ThemeMode get themeMode => theme == AppTheme.motorControl ? ThemeMode.dark : mode;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final style = prefs.getString(_styleKey);
    // 'purple' is what older versions saved for the accent theme.
    theme = style == AppTheme.motorControl.name ? AppTheme.motorControl : AppTheme.accent;
    final custom = prefs.getInt(_customKey);
    customColor = custom == null ? null : Color(custom);
    preset = customColor != null
        ? null
        : (accentPresets.containsKey(prefs.getString(_presetKey)) ? prefs.getString(_presetKey) : 'Purple');
    mode = ThemeMode.values.asNameMap()[prefs.getString(_modeKey)] ?? ThemeMode.dark;
    trueBlack = prefs.getBool(_blackKey) ?? false;
    notifyListeners();
  }

  Future<SharedPreferences> _changed() {
    notifyListeners();
    return SharedPreferences.getInstance();
  }

  Future<void> select(AppTheme t) async {
    if (t == theme) return;
    theme = t;
    (await _changed()).setString(_styleKey, t.name);
  }

  Future<void> selectPreset(String name) async {
    if (!accentPresets.containsKey(name)) return;
    preset = name;
    customColor = null;
    theme = AppTheme.accent;
    final prefs = await _changed();
    await prefs.setString(_presetKey, name);
    await prefs.remove(_customKey);
    await prefs.setString(_styleKey, theme.name);
  }

  Future<void> selectCustom(Color color) async {
    customColor = color.withValues(alpha: 1);
    preset = null;
    theme = AppTheme.accent;
    final prefs = await _changed();
    await prefs.setInt(_customKey, customColor!.toARGB32());
    await prefs.setString(_styleKey, theme.name);
  }

  Future<void> setMode(ThemeMode m) async {
    mode = m;
    (await _changed()).setString(_modeKey, m.name);
  }

  Future<void> setTrueBlack(bool v) async {
    trueBlack = v;
    (await _changed()).setBool(_blackKey, v);
  }

  /// Back to purple, dark, no pure black.
  Future<void> reset() async {
    theme = AppTheme.accent;
    preset = 'Purple';
    customColor = null;
    mode = ThemeMode.dark;
    trueBlack = false;
    final prefs = await _changed();
    for (final k in [_styleKey, _presetKey, _customKey, _modeKey, _blackKey]) {
      await prefs.remove(k);
    }
  }
}
