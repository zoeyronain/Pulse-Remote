import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/ui/motor_channel_card.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/theme.dart';

Widget _host(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? MotorControlTheme.dark(),
  home: Scaffold(body: ListView(children: [child])),
);

void main() {
  testWidgets('preset buttons write their value and OFF writes 0', (tester) async {
    final writes = <int>[];
    await tester.pumpWidget(_host(MotorChannelCard(label: 'Vibe', value: 0, onWriteBle: writes.add)));
    expect(find.text('OFF'), findsOneWidget);
    await tester.tap(find.text('75%'));
    await tester.pump();
    await tester.tap(find.text('OFF'));
    await tester.pump();
    expect(writes, [75, 0]);
  });

  testWidgets('dragging writes throttled values and a final value', (tester) async {
    final writes = <int>[];
    await tester.pumpWidget(_host(MotorChannelCard(label: 'Vibe', value: 0, onWriteBle: writes.add)));
    final slider = find.byType(Slider);
    final gesture = await tester.startGesture(tester.getTopLeft(slider) + const Offset(30, 20));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(15, 0));
      await tester.pump(const Duration(milliseconds: 10));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));
    // Ten moves in 100 ms are throttled to a few writes, plus one on release.
    expect(writes.length, lessThan(8));
    expect(writes.last, greaterThan(0));
  });

  testWidgets('follows outside changes once a drag has finished', (tester) async {
    var value = 0.0;
    late StateSetter setOuter;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) {
            setOuter = setState;
            return MotorChannelCard(label: 'Vibe', value: value, onWriteBle: (_) {});
          },
        ),
      ),
    );
    await tester.tap(find.text('25%'));
    await tester.pump(const Duration(milliseconds: 200));
    setOuter(() => value = 50);
    await tester.pump();
    expect(find.text('50%'), findsWidgets);
  });

  test('both app themes provide hardware status colours', () {
    for (final t in [MotorControlTheme.dark(), buildTheme(Brightness.light), buildTheme(Brightness.dark)]) {
      expect(t.extension<HardwareStatusTheme>(), isNotNull);
    }
  });
}
