import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'motor_control_theme.dart';
import 'theme.dart';

enum AppTheme {
  purple('Purple'),
  motorControl('Motor control (dark, cyan)');

  const AppTheme(this.label);
  final String label;
}

/// The chosen app theme, remembered on the device.
class ThemeController extends ChangeNotifier {
  static const _key = 'app_theme';

  AppTheme theme = AppTheme.purple;

  ThemeData get light => switch (theme) {
    AppTheme.purple => buildTheme(Brightness.light),
    AppTheme.motorControl => MotorControlTheme.dark(),
  };

  ThemeData get dark => switch (theme) {
    AppTheme.purple => buildTheme(Brightness.dark),
    AppTheme.motorControl => MotorControlTheme.dark(),
  };

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    theme = AppTheme.values.asNameMap()[prefs.getString(_key)] ?? AppTheme.purple;
    notifyListeners();
  }

  Future<void> select(AppTheme t) async {
    if (t == theme) return;
    theme = t;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, t.name);
  }
}
