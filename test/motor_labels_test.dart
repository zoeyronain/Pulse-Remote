import 'package:fake_async/fake_async.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/motor_dashboard_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoBle implements FlutterReactiveBle {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('no Bluetooth in tests');
}

ToyConnection _toy(String type) =>
    ToyConnection(_NoBle(), id: 'AA:BB', advertisedName: 'LVS-$type')..debugMarkReady(DeviceTypeInfo(type, 1, null));

void main() {
  test('duplicate motor kinds are numbered; distinct or labelled ones keep their names', () {
    final edge = toyCatalog['P']!;
    expect([edge.motorLabel(0), edge.motorLabel(1)], ['Vibration 1', 'Vibration 2']);
    expect(edge.motorHint, isNotNull);
    final nora = toyCatalog['A']!;
    expect([nora.motorLabel(0), nora.motorLabel(1)], ['Vibration', 'Rotation']);
    final max = toyCatalog['B']!;
    expect(max.motorLabel(1), 'Air pump');
    final lapis = toyCatalog['U']!;
    expect(lapis.motorLabel(0), 'Tip vibe');
  });

  test('find buzzes only one motor, then restores the others', () {
    fakeAsync((async) {
      final toy = _toy('P')..setChannelPercent(0, 50);
      async.elapse(const Duration(milliseconds: 100));
      toy.findMotor(1);
      expect(toy.levels, [0, 12]);
      expect(toy.findingMotor, 1);
      async.elapse(const Duration(seconds: 1));
      expect(toy.levels, [10, 0]);
      expect(toy.findingMotor, isNull);
      toy.dispose();
    });
  });

  test('motor names are saved per toy and can be reset', () async {
    SharedPreferences.setMockInitialValues({});
    final toy = _toy('P');
    await toy.renameMotor(0, '  Arm ');
    expect(toy.motorLabel(0), 'Arm');
    expect((await SharedPreferences.getInstance()).getString('motor_names_AA:BB'), '{"0":"Arm"}');
    await toy.renameMotor(0, '');
    expect(toy.motorLabel(0), 'Vibration 1');
    expect((await SharedPreferences.getInstance()).getString('motor_names_AA:BB'), isNull);
  });

  testWidgets('dashboard shows numbered motors, the hint, and find/rename buttons', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final toy = _toy('P');
    await tester.pumpWidget(
      MaterialApp(
        theme: MotorControlTheme.dark(),
        home: MotorDashboardScreen(toy: toy),
      ),
    );
    expect(find.text('Vibration 1'), findsOneWidget);
    expect(find.text('Vibration 2'), findsOneWidget);
    expect(find.textContaining('insertable arm'), findsOneWidget);
    expect(find.byTooltip('Find this motor'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Rename motor').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Arm');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Arm'), findsOneWidget);
    toy.dispose();
  });

  testWidgets('single-motor toys get no find or rename buttons', (tester) async {
    final toy = _toy('Z');
    await tester.pumpWidget(
      MaterialApp(
        theme: MotorControlTheme.dark(),
        home: MotorDashboardScreen(toy: toy),
      ),
    );
    expect(find.text('Vibration'), findsOneWidget);
    expect(find.byTooltip('Find this motor'), findsNothing);
    toy.dispose();
  });
}
