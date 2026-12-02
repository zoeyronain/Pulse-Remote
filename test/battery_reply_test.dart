import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';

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
}
