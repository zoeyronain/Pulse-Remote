import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';

void main() {
  group('DeviceTypeInfo', () {
    test('parses a DeviceType reply', () {
      final info = DeviceTypeInfo.parse('C:11:0082059AD3BD;')!;
      expect(info.identifier, 'C');
      expect(info.firmware, 11);
      expect(info.address, '0082059AD3BD');
      expect(info.model.name, 'Nora');
    });

    test('Flexer needs firmware 3 for the multi-motor model', () {
      expect(DeviceTypeInfo.parse('EI:2:AA;')!.model.name, 'Flexer (update firmware)');
      expect(DeviceTypeInfo.parse('EI:3:AA;')!.model.outputs.length, 3);
    });

    test('unknown identifiers fall back to a generic vibrator', () {
      expect(DeviceTypeInfo.parse('ZZZ:1:AA;')!.model, ToyModel.generic);
    });

    test('rejects garbage', () {
      expect(DeviceTypeInfo.parse('OK;'), isNull);
    });

    test('falls back to the advertised name', () {
      expect(DeviceTypeInfo.fromAdvertisedName('LVS-S001')!.model.name, 'Lush');
      expect(DeviceTypeInfo.fromAdvertisedName('Phone'), isNull);
    });
  });

  test('parseBattery handles plain and s-prefixed replies', () {
    expect(parseBattery('85;'), 85);
    expect(parseBattery('s42;'), 42);
    expect(parseBattery('C:11:AA;'), isNull);
    expect(parseBattery('300;'), isNull);
  });

  group('CommandEncoder', () {
    CommandEncoder enc(String id) => CommandEncoder(toyCatalog[id]!);

    test('single vibrator', () {
      expect(enc('S').encode([7]), ['Vibrate:7;']);
      expect(enc('S').encode([7], previous: [7]), isEmpty);
      expect(enc('S').encode([99]), ['Vibrate:20;']);
    });

    test('dual vibrator only sends changed motors', () {
      expect(enc('P').encode([3, 4]), ['Vibrate1:3;', 'Vibrate2:4;']);
      expect(enc('P').encode([3, 9], previous: [3, 4]), ['Vibrate2:9;']);
    });

    test('Nora uses Vibrate and Rotate', () {
      expect(enc('A').encode([5, 10]), ['Vibrate:5;', 'Rotate:10;']);
    });

    test('Max air pump caps at 3', () {
      expect(enc('B').encode([5, 9]), ['Vibrate:5;', 'Air:Level:3;']);
    });

    test('Lapis sends Mply with every level', () {
      expect(enc('U').encode([1, 2, 3], previous: [1, 2, 0]), ['Mply:1:2:3;']);
      expect(enc('U').encode([1, 2, 3], previous: [1, 2, 3]), isEmpty);
    });

    test('Solace stroker', () {
      expect(enc('H').encode([12]), ['Mply:12:20;']);
    });

    test('stopAll zeroes every output', () {
      expect(enc('B').stopAll(), ['Vibrate:0;', 'Air:Level:0;']);
    });
  });

  group('LovenseGatt', () {
    test('recognises service UUIDs', () {
      expect(LovenseGatt.isLovenseService('53300001-0023-4BD4-BBD5-A6920E4C5653'), isTrue);
      expect(LovenseGatt.isLovenseService(LovenseGatt.legacyService), isTrue);
      expect(LovenseGatt.isLovenseService('0000180f-0000-1000-8000-00805f9b34fb'), isFalse);
    });

    test('derives tx/rx characteristics', () {
      expect(LovenseGatt.endpointsFor('53300001-0023-4bd4-bbd5-a6920e4c5653'), (
        '53300002-0023-4bd4-bbd5-a6920e4c5653',
        '53300003-0023-4bd4-bbd5-a6920e4c5653',
      ));
      expect(LovenseGatt.endpointsFor('50300011-0023-4bd4-bbd5-a6920e4c5653'), (
        '50300012-0023-4bd4-bbd5-a6920e4c5653',
        '50300013-0023-4bd4-bbd5-a6920e4c5653',
      ));
      expect(LovenseGatt.endpointsFor(LovenseGatt.legacyService)!.$1, '0000fff2-0000-1000-8000-00805f9b34fb');
    });
  });
}
