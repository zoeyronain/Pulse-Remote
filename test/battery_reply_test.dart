import 'package:fake_async/fake_async.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';
import 'package:pulse_remote/ui/battery_badge.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';

class _NoBle implements FlutterReactiveBle {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('no Bluetooth in tests');
}

ToyConnection _hush() =>
    ToyConnection(_NoBle(), id: 'x', advertisedName: 'LVS-Z1')..debugMarkReady(const DeviceTypeInfo('Z', 1, null));

void main() {
  test('a stray number the app did not ask for does not change the battery', () async {
    final toy = _hush();
    final check = toy.refreshBattery();
    toy.debugReceive('100;');
    await check;
    expect(toy.battery, 100);

    toy.debugReceive('1;'); // unsolicited
    expect(toy.battery, 100);
  });

  test('a battery check skips other replies (e.g. OK after a motor command)', () async {
    final toy = _hush();
    final check = toy.refreshBattery();
    toy
      ..debugReceive('OK;')
      ..debugReceive('s100;');
    await check;
    expect(toy.battery, 100);
  });

  test('replies split across packets are joined before parsing', () async {
    final toy = _hush();
    final check = toy.refreshBattery();
    toy
      ..debugReceive('1')
      ..debugReceive('00;');
    await check;
    expect(toy.battery, 100);
  });

  test('replies are logged', () {
    final toy = _hush()
      ..debugReceive('OK;')
      ..debugReceive('1;');
    expect(toy.log.map((e) => e.text), ['OK;', '1;']);
    expect(toy.log.every((e) => !e.sent), isTrue);
    expect(toy.log.first.toString(), contains('← OK;'));
  });

  test('a check retries when the toy doesn\'t answer, and says it is checking meanwhile', () {
    fakeAsync((async) {
      final toy = _hush();
      toy.refreshBattery(attempts: 3);
      expect(toy.batteryChecking, isTrue);
      async.elapse(const Duration(milliseconds: 900)); // first ask times out
      expect(toy.battery, isNull);
      expect(toy.batteryChecking, isTrue);
      toy.debugReceive('42;');
      async.flushMicrotasks();
      expect(toy.battery, 42);
      expect(toy.batteryChecking, isFalse);

      // All attempts unanswered: stops checking, level stays as it was.
      toy.refreshBattery(attempts: 2);
      async.elapse(const Duration(seconds: 2));
      expect(toy.batteryChecking, isFalse);
      expect(toy.battery, 42);
      toy.dispose();
    });
  });

  testWidgets('the badge shows the level, checking, unknown, and checks again on tap', (tester) async {
    final toy = _hush();
    Future<void> show() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: MotorControlTheme.dark(),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: toy,
              builder: (_, _) => BatteryBadge(toy: toy),
            ),
          ),
        ),
      );
    }

    await show();
    expect(find.text('Battery ?'), findsOneWidget);
    await tester.tap(find.byType(BatteryBadge));
    await tester.pump();
    expect(find.text('Checking…'), findsOneWidget);
    toy.debugReceive('15;');
    await tester.pump();
    expect(find.text('15%'), findsOneWidget);
    expect(find.byIcon(Icons.battery_alert), findsOneWidget, reason: 'low');

    toy.refreshBattery();
    toy.debugReceive('95;');
    await tester.pump();
    expect(find.text('95%'), findsOneWidget);
    expect(find.byIcon(Icons.battery_full), findsOneWidget);
    toy.dispose();
  });
}
