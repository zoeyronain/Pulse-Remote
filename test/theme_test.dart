import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/ui/theme.dart';

void main() {
  for (final b in Brightness.values) {
    test('$b theme uses a purple primary colour', () {
      final hue = HSVColor.fromColor(buildTheme(b).colorScheme.primary).hue;
      // ignore: avoid_print
      print('$b primary hue ${hue.toStringAsFixed(0)}');
      expect(hue, inInclusiveRange(250, 300));
    });
  }
}
