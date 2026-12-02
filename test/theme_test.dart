import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:pulse_remote/ui/appearance_page.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/theme.dart';
import 'package:pulse_remote/ui/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _hue(Color c) => HSVColor.fromColor(c).hue;

void main() {
  for (final b in Brightness.values) {
    test('$b default theme is purple', () {
      expect(_hue(buildTheme(b).colorScheme.primary), inInclusiveRange(250, 300));
    });
  }

  test('a custom colour drives the palette in light and dark', () {
    const green = Color(0xFF22AA44);
    for (final b in Brightness.values) {
      expect(_hue(buildTheme(b, seed: green).colorScheme.primary), inInclusiveRange(100, 160), reason: '$b');
    }
  });

  test('pure black only affects dark mode', () {
    expect(buildTheme(Brightness.dark, trueBlack: true).scaffoldBackgroundColor, const Color(0xFF000000));
    expect(buildTheme(Brightness.dark).scaffoldBackgroundColor, isNot(const Color(0xFF000000)));
  });

  test('every theme keeps the status colours', () {
    for (final t in [buildTheme(Brightness.light, seed: Colors.orange), MotorControlTheme.dark()]) {
      expect(t.extension<HardwareStatusTheme>(), isNotNull);
    }
  });

  test('hex codes convert both ways', () {
    expect(hexOf(const Color(0xFF7C4DFF)), '7C4DFF');
    expect(colorFromHex('#7c4dff'), const Color(0xFF7C4DFF));
    expect(colorFromHex('12345'), isNull);
    expect(colorFromHex('GGGGGG'), isNull);
  });

  group('ThemeController', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('starts purple and dark, as before', () async {
      final t = ThemeController();
      await t.load();
      expect(t.preset, 'Purple');
      expect(t.themeMode, ThemeMode.dark);
    });

    test('older saved "purple" still loads as the colour theme', () async {
      SharedPreferences.setMockInitialValues({'app_theme': 'purple'});
      final t = ThemeController();
      await t.load();
      expect(t.theme, AppTheme.accent);
    });

    test('choices are remembered, and reset clears them', () async {
      final t = ThemeController();
      await t.load();
      await t.selectCustom(const Color(0xFF22AA44));
      await t.setMode(ThemeMode.light);
      await t.setTrueBlack(true);

      final again = ThemeController();
      await again.load();
      expect(again.customColor, const Color(0xFF22AA44));
      expect(again.preset, isNull);
      expect(again.themeMode, ThemeMode.light);
      expect(again.trueBlack, isTrue);

      await again.selectPreset('Teal');
      expect(again.customColor, isNull);
      final third = ThemeController();
      await third.load();
      expect(third.preset, 'Teal');

      await third.reset();
      final fourth = ThemeController();
      await fourth.load();
      expect(
        (fourth.preset, fourth.customColor, fourth.themeMode, fourth.trueBlack),
        ('Purple', null, ThemeMode.dark, false),
      );
    });

    test('motor control is always dark', () async {
      final t = ThemeController();
      await t.load();
      await t.setMode(ThemeMode.light);
      await t.select(AppTheme.motorControl);
      expect(t.themeMode, ThemeMode.dark);
    });
  });

  testWidgets('tapping a swatch re-colours the app', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final t = ThemeController();
    await tester.runAsync(t.load);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: t,
        child: Builder(
          builder: (context) {
            final c = context.watch<ThemeController>();
            return MaterialApp(theme: c.light, darkTheme: c.dark, themeMode: c.themeMode, home: const AppearancePage());
          },
        ),
      ),
    );
    final before = Theme.of(tester.element(find.text('Preview'))).colorScheme.primary;
    await tester.runAsync(() async {
      await tester.tap(find.text('Green'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();
    final after = Theme.of(tester.element(find.text('Preview'))).colorScheme.primary;
    expect(after, isNot(before));
    expect(_hue(after), inInclusiveRange(90, 170));
    expect(t.preset, 'Green');
  });
}
