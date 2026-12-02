import 'dart:math' as math;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/ble/motor_modulation.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';

/// Stand-in for the Bluetooth plugin: these tests never touch Bluetooth.
class _NoBle implements FlutterReactiveBle {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('no Bluetooth in tests');
}

void main() {
  group('modulatedPercents', () {
    test('pulse is on for the first half of each cycle', () {
      expect(modulatedPercents(MotorPatternMode.pulse, [80], 1.0, linked: false), [80]);
      expect(modulatedPercents(MotorPatternMode.pulse, [80], 4.0, linked: false), [0]);
    });

    test('wave runs from 0 to the ceiling', () {
      expect(modulatedPercents(MotorPatternMode.wave, [100], math.pi / 2, linked: false), [100]);
      expect(modulatedPercents(MotorPatternMode.wave, [100], 3 * math.pi / 2, linked: false), [0]);
    });

    test('ramp climbs over one cycle', () {
      expect(modulatedPercents(MotorPatternMode.ramp, [100], math.pi, linked: false), [50]);
    });

    test('a zero ceiling stays off', () {
      expect(modulatedPercents(MotorPatternMode.wave, [0, 60], 1.0, linked: true).first, 0);
    });

    test('motors are offset unless linked', () {
      final apart = modulatedPercents(MotorPatternMode.wave, [100, 100], 0.5, linked: false);
      final together = modulatedPercents(MotorPatternMode.wave, [100, 100], 0.5, linked: true);
      expect(apart[0], isNot(apart[1]));
      expect(together[0], together[1]);
    });
  });

  group('ToyConnection motor controls', () {
    ToyConnection edge() =>
        ToyConnection(_NoBle(), id: 'x', advertisedName: 'LVS-P1')..debugMarkReady(const DeviceTypeInfo('P', 1, null));

    test('manual: channel percent maps to toy levels', () {
      final t = edge()..setChannelPercent(1, 50);
      expect(t.levels, [0, 10]);
      expect(t.displayPercents, [0, 50]);
    });

    test('linking copies the first motor to all, then moves them together', () {
      final t = edge()
        ..setChannelPercent(0, 40)
        ..setChannelPercent(1, 90)
        ..setLinked(true);
      expect(t.levels, [8, 8]);
      t.setChannelPercent(1, 100);
      expect(t.levels, [20, 20]);
    });

    test('master sets every motor', () {
      final t = edge()..setMasterPercent(25);
      expect(t.levels, [5, 5]);
    });

    test('a mode takes the current levels as ceilings and modulates under them', () {
      fakeAsync((async) {
        final t = edge()
          ..setChannelPercent(0, 100)
          ..setChannelPercent(1, 50)
          ..setMode(MotorPatternMode.wave);
        expect(t.ceilings, [100, 50]);
        expect(t.displayPercents, [100, 50]);
        final seen = <List<int>>{};
        for (var i = 0; i < 40; i++) {
          async.elapse(modulationTick);
          seen.add(List.of(t.levels));
          expect(t.levels[0], lessThanOrEqualTo(20));
          expect(t.levels[1], lessThanOrEqualTo(10));
        }
        expect(seen.length, greaterThan(5));
        t.stopModulation();
        expect(t.mode, MotorPatternMode.manual);
      });
    });

    test('setting a ceiling to 0 returns to manual at the ceilings', () {
      fakeAsync((async) {
        final t = edge()
          ..setChannelPercent(0, 60)
          ..setChannelPercent(1, 80)
          ..setMode(MotorPatternMode.pulse);
        async.elapse(const Duration(milliseconds: 300));
        t.setChannelPercent(0, 0);
        expect(t.mode, MotorPatternMode.manual);
        expect(t.levels, [0, 16]);
      });
    });

    test('stop resets the mode and every motor', () {
      fakeAsync((async) {
        final t = edge()
          ..setMasterPercent(70)
          ..setMode(MotorPatternMode.ramp);
        t.stop();
        async.flushMicrotasks();
        expect(t.mode, MotorPatternMode.manual);
        expect(t.levels, [0, 0]);
        expect(t.ceilings, [0, 0]);
      });
    });
  });
}
