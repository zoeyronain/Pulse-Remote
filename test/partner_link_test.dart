import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/ble/toy_manager.dart';
import 'package:pulse_remote/partner/partner_link.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';
import 'package:pulse_remote/remote/socket_io_v2.dart' show TextSocket;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBle implements FlutterReactiveBle {
  @override
  Stream<BleStatus> get statusStream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('no Bluetooth in tests');
}

/// One end of a phone↔relay link.
class _Sock implements TextSocket {
  _Sock(this.relay);
  final _MiniRelay relay;
  final _in = StreamController<String>();
  bool closed = false;
  @override
  Stream<String> get messages => _in.stream;
  @override
  void send(String text) {
    if (!closed) relay.receive(this, jsonDecode(text) as Map<String, dynamic>);
  }

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    relay.left(this);
    await _in.close();
  }

  void push(Map<String, Object?> m) {
    if (!closed) _in.add(jsonEncode(m));
  }

  /// Simulates the network dropping.
  void drop() => close();
}

/// The same pairing rules as server/lib/relay.dart, in memory.
class _MiniRelay {
  _Sock? host, ctl;
  String code = 'ABCDE-FGHJK';
  final fromController = <Map<String, dynamic>>[];

  void receive(_Sock s, Map<String, dynamic> m) {
    switch (m['t']) {
      case 'host':
        host = s;
        s.push({'t': 'room', 'code': code, 'key': 'K'});
        if (ctl != null) {
          s.push({'t': 'peer', 'online': true});
          ctl!.push({'t': 'peer', 'online': true});
        }
      case 'join':
        if (m['code'] != code) {
          s.push({'t': 'error', 'msg': 'no such code'});
          return;
        }
        ctl = s;
        s.push({'t': 'joined'});
        if (host != null) {
          s.push({'t': 'peer', 'online': true});
          host!.push({'t': 'peer', 'online': true});
        }
      case 'msg':
        if (s == ctl) fromController.add(m['d'] as Map<String, dynamic>);
        (s == host ? ctl : host)?.push({'t': 'msg', 'd': m['d']});
    }
  }

  void left(_Sock s) {
    if (s == host) {
      host = null;
      ctl?.push({'t': 'peer', 'online': false});
    } else if (s == ctl) {
      ctl = null;
      host?.push({'t': 'peer', 'online': false});
    }
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('share, join with the code, control the toy, pause, and stop on silence', () {
    fakeAsync((async) {
      final relay = _MiniRelay();
      _Sock? hostSock, ctlSock;

      final hostManager = ToyManager(ble: _FakeBle());
      final edge = ToyConnection(_FakeBle(), id: 'AA:BB:CC', advertisedName: 'LVS-P1')
        ..debugMarkReady(const DeviceTypeInfo('P', 1, null));
      hostManager.toys.add(edge..addListener(hostManager.notifyListeners));
      final host = PartnerLink(hostManager, connector: (_) async => hostSock = _Sock(relay));

      final ctlManager = ToyManager(ble: _FakeBle());
      final ctl = PartnerLink(ctlManager, connector: (_) async => ctlSock = _Sock(relay));
      ctlManager.attachRemote(ctl);

      for (final p in [host, ctl]) {
        p.setRelayUrl('wss://relay.example/ws');
      }
      async.flushMicrotasks();

      host.startSharing();
      async.flushMicrotasks();
      expect(host.code, 'ABCDE-FGHJK');
      expect(host.state, PartnerState.waiting);

      ctl.joinPartner('wrong');
      async.flushMicrotasks();
      expect(ctl.state, PartnerState.error);
      expect(ctl.error, contains('isn\'t active'));

      ctl.joinPartner('abcde-fghjk');
      async.flushMicrotasks();
      expect(ctl.state, PartnerState.connected);
      expect(host.state, PartnerState.connected);
      expect(ctl.toys.single.name, 'Edge');
      expect(ctl.toys.single.labels, ['Vibration 1', 'Vibration 2']);
      expect(ctlManager.canPlay, isTrue);

      // A slider on the controller drives the host's real toy.
      ctl.setPercent(ctl.toys.single.id, 1, 50);
      async.elapse(const Duration(milliseconds: 150));
      expect(edge.levels, [0, 10]);

      // Patterns on the controller follow through to the partner.
      ctlManager.player.play(
        Pattern.channels(
          name: 'p',
          functions: const ['v1', 'v2'],
          frames: const [
            [20, 0],
          ],
        ),
      );
      async.elapse(const Duration(milliseconds: 150));
      expect(edge.levels, [20, 0]);
      ctlManager.player.stop(silent: true);

      // Pausing stops the toy and ignores commands.
      host.setPaused(true);
      async.elapse(const Duration(milliseconds: 700));
      expect(edge.levels, [0, 0], reason: 'pause');
      expect(ctl.partnerPaused, isTrue);
      expect(ctl.canControl, isFalse);
      host.setPaused(false);
      async.elapse(const Duration(milliseconds: 700));

      // If the controller goes quiet (no heartbeat), the host stops the toy.
      ctl.setPercent(ctl.toys.single.id, 0, 100);
      async.elapse(const Duration(milliseconds: 150));
      expect(edge.levels, [20, 0]);
      ctlSock!.closed = true; // silently dead: nothing sent, nothing closed
      async.elapse(const Duration(seconds: 8));
      expect(edge.levels, [0, 0], reason: 'silence');

      for (final p in [host, ctl]) {
        p.dispose();
      }
      edge.dispose();
      hostSock?.close();
      async.flushMicrotasks();
    });
  });

  test('the host stops toys right away when the controller disconnects, and reconnects after a drop', () {
    fakeAsync((async) {
      final relay = _MiniRelay();
      final socks = <_Sock>[];
      final hostManager = ToyManager(ble: _FakeBle());
      final hush = ToyConnection(_FakeBle(), id: 'h', advertisedName: 'LVS-Z1')
        ..debugMarkReady(const DeviceTypeInfo('Z', 1, null));
      hostManager.toys.add(hush);
      final host = PartnerLink(hostManager, connector: (_) async => _Sock(relay)..let(socks.add));
      final ctl = PartnerLink(ToyManager(ble: _FakeBle()), connector: (_) async => _Sock(relay)..let(socks.add));
      host.setRelayUrl('wss://r/ws');
      ctl.setRelayUrl('wss://r/ws');
      async.flushMicrotasks();
      host.startSharing();
      async.flushMicrotasks();
      ctl.joinPartner(host.code!);
      async.flushMicrotasks();

      ctl.setPercent(ctl.toys.single.id, 0, 100);
      async.elapse(const Duration(milliseconds: 150));
      expect(hush.levels, [20]);

      // Controller's network drops: host stops at once.
      socks.last.drop();
      async.flushMicrotasks();
      expect(hush.levels, [0]);
      expect(ctl.reconnecting, isTrue);

      // And the controller rejoins with the same code.
      async.elapse(PartnerLink.reconnectDelay);
      async.flushMicrotasks();
      expect(ctl.state, PartnerState.connected);
      expect(host.partnerOnline, isTrue);

      host.dispose();
      ctl.dispose();
      hush.dispose();
    });
  });
}

extension<T> on T {
  T let(void Function(T) f) {
    f(this);
    return this;
  }
}
