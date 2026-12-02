import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/background/keep_alive.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/ble/toy_manager.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';

class _FakeBle implements FlutterReactiveBle {
  @override
  Stream<BleStatus> get statusStream => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('no Bluetooth in tests');
}

class _FakeBackend implements KeepAliveBackend {
  final calls = <String>[];
  @override
  Future<void> start(KeepAliveStatus s) async => calls.add('start ${s.text}');
  @override
  Future<void> update(KeepAliveStatus s) async => calls.add('update ${s.text}');
  @override
  Future<void> stop() async => calls.add('stop');
}

void main() {
  test('runs only while a toy is connected, and updates its text', () async {
    final manager = ToyManager(ble: _FakeBle());
    final backend = _FakeBackend();
    final keep = BackgroundKeeper(manager, backend: backend);
    await pumpEventQueue();
    expect(backend.calls, isEmpty);
    expect(keep.running, isFalse);

    final hush = ToyConnection(_FakeBle(), id: 'a', advertisedName: 'LVS-Z1')
      ..debugMarkReady(const DeviceTypeInfo('Z', 1, null));
    manager.toys.add(hush);
    manager.notifyListeners();
    await pumpEventQueue();
    expect(backend.calls, ['start Hush connected']);

    final edge = ToyConnection(_FakeBle(), id: 'b', advertisedName: 'LVS-P1')
      ..debugMarkReady(const DeviceTypeInfo('P', 1, null));
    manager.toys.add(edge);
    manager.notifyListeners();
    await pumpEventQueue();
    expect(backend.calls.last, 'update 2 toys connected');

    manager.toys.clear();
    manager.notifyListeners();
    await pumpEventQueue();
    expect(backend.calls.last, 'stop');
    expect(keep.running, isFalse);
    keep.dispose();
  });
}
