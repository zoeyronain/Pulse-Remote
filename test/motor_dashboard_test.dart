import 'package:fake_async/fake_async.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';
import 'package:pulse_remote/ui/motor_channel_card.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/motor_dashboard_screen.dart';

/// Stand-in for the Bluetooth plugin: every call fails, like a toy out of range.
class _NoBle implements FlutterReactiveBle {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('no Bluetooth in tests');
}

ToyConnection _toy(String type) =>
    ToyConnection(_NoBle(), id: 'x', advertisedName: 'LVS-${type}1')..debugMarkReady(DeviceTypeInfo(type, 1, null));

Widget _app(ToyConnection toy) => MaterialApp(
  theme: MotorControlTheme.dark(),
  home: MotorDashboardScreen(toy: toy),
);

void main() {
  testWidgets('shows a card per motor, and linking swaps them for one master card', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final toy = _toy('P'); // Edge: two vibration motors
    await tester.pumpWidget(_app(toy));
    expect(find.text('Connected'), findsOneWidget);
    expect(find.byType(MotorChannelCard), findsNWidgets(2));
    expect(find.text('STOP ALL MOTORS'), findsOneWidget);

    await tester.tap(find.text('Link motors'));
    await tester.pump();
    expect(toy.linked, isTrue);
    expect(find.byType(MotorChannelCard), findsOneWidget);
    expect(find.text('All motors'), findsOneWidget);
  });

  testWidgets('single-motor toy: no link card, and stop zeroes it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final toy = _toy('S')..setChannelPercent(0, 60); // Lush
    await tester.pumpWidget(_app(toy));
    expect(find.text('Link motors'), findsNothing);
    expect(find.text('STOP MOTOR'), findsOneWidget);
    await tester.tap(find.text('STOP MOTOR'));
    await tester.pump();
    expect(toy.levels, [0]);
  });

  testWidgets('rotation card has a reverse button', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_toy('A'))); // Nora
    expect(find.byTooltip('Reverse direction'), findsOneWidget);
  });

  group('auto-reconnect', () {
    test('a dropped link retries, then gives up after the window', () {
      fakeAsync((async) {
        final toy = _toy('S')..debugSimulateDrop();
        expect(toy.reconnecting, isTrue);
        async.elapse(ToyConnection.reconnectInterval * 3);
        expect(toy.reconnecting, isTrue, reason: 'still inside the window');
        async.elapse(ToyConnection.reconnectWindow);
        expect(toy.reconnecting, isFalse);
        expect(toy.status, ToyStatus.disconnected);
      });
    });

    test('a disconnect you ask for never retries', () {
      fakeAsync((async) {
        final toy = _toy('S');
        toy.disconnect();
        async.flushMicrotasks();
        expect(toy.reconnecting, isFalse);
        expect(toy.status, ToyStatus.disconnected);
      });
    });

    testWidgets('dashboard shows the reconnect banner while retrying', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final toy = _toy('S');
      await tester.pumpWidget(_app(toy));
      toy.debugSimulateDrop();
      await tester.pump();
      expect(find.text('Reconnecting'), findsOneWidget);
      expect(find.textContaining('waiting to auto-reconnect'), findsOneWidget);
      toy.dispose(); // stops the retry timer
    });
  });
}
