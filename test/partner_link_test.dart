import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/ble/toy_manager.dart';
import 'package:pulse_remote/partner/partner_link.dart';
import 'package:pulse_remote/partner/pattern_transfer.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/patterns/pattern_store.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';
import 'package:pulse_remote/remote/socket_io_v2.dart' show TextSocket;
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/partner_page.dart';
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
    // The real relay refuses messages over 16 KiB (server/lib/relay.dart).
    expect(text.length, lessThanOrEqualTo(16 * 1024), reason: 'relay message limit');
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

  test('relay address: Firebase default, app setting wins, Use default goes back', () async {
    final link = PartnerLink(ToyManager(ble: _FakeBle()), connector: (_) async => throw StateError('unused'));
    await link.load();
    expect(link.relayUrl, PartnerLink.defaultRelayUrl);

    link.applyCloudRelay('wss://cloud.test/ws');
    expect(link.relayUrl, 'wss://cloud.test/ws');
    expect(link.hasDefaultRelay, isTrue);

    link.applyCloudRelay('not a url');
    expect(link.relayUrl, PartnerLink.defaultRelayUrl, reason: 'malformed values fall back to the build');
    link.applyCloudRelay('wss://cloud.test/ws');

    expect(await link.setRelayUrl('wss://mine.test/ws'), isNull);
    link.applyCloudRelay('wss://cloud2.test/ws');
    expect(link.relayUrl, 'wss://mine.test/ws');
    expect(link.hasSavedRelay, isTrue);

    await link.resetRelayUrl();
    expect(link.relayUrl, 'wss://cloud2.test/ws');
    expect(link.hasSavedRelay, isFalse);

    // A restart keeps using the default, not a stale saved address.
    final again = PartnerLink(ToyManager(ble: _FakeBle()), connector: (_) async => throw StateError('unused'));
    await again.load();
    expect(again.hasSavedRelay, isFalse);
  });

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

  group('PatternTransfer', () {
    Pattern long() {
      final r = Random(1);
      return Pattern.channels(
        name: 'Long anal game',
        functions: const ['v1', 'v2'],
        frames: [
          for (var i = 0; i < 36000; i++) [r.nextInt(21), r.nextInt(21)],
        ],
        author: 'someone',
        toy: 'Edge',
      );
    }

    test('an hour-long pattern survives the trip in relay-sized chunks', () {
      final p = long();
      final packed = PatternTransfer.encode(p);
      expect(packed.chunks.length, greaterThan(1));
      expect(packed.chunks.every((c) => c.length <= PatternTransfer.chunkChars), isTrue);
      expect(PatternTransfer.encode(p).id, packed.id, reason: 'same pattern, same id');

      final inbox = PatternInbox();
      Pattern? got;
      // Chunks in any order.
      for (final i in List.generate(packed.chunks.length, (i) => i).reversed) {
        got = inbox.add(packed.id, i, packed.chunks.length, packed.chunks[i]);
      }
      expect(got, isNotNull);
      expect(got!.name, p.name);
      expect(got.author, 'someone');
      expect(got.toy, 'Edge');
      expect(got.frames, p.frames);
      expect(inbox[packed.id], same(got));
    });

    test('garbage and silly sizes are refused', () {
      final inbox = PatternInbox();
      expect(inbox.add('x', 0, 1, 'not base64 gzip!'), isNull);
      expect(inbox.add('x', 0, PatternTransfer.maxChunks + 1, 'a'), isNull);
      expect(inbox.add('x', 3, 2, 'a'), isNull);
      expect(inbox.add('', 0, 1, 'a'), isNull);
      expect(PatternTransfer.decode([base64.encode(gzip.encode(utf8.encode('{"functions":[],"frames":[]}')))]), isNull);
    });
  });

  test('patterns are sent whole and play on the partner\'s phone: picker, Patterns tab, seek, stop', () {
    fakeAsync((async) {
      final relay = _MiniRelay();
      final hostManager = ToyManager(ble: _FakeBle());
      final edge = ToyConnection(_FakeBle(), id: 'AA:BB:CC', advertisedName: 'LVS-P1')
        ..debugMarkReady(const DeviceTypeInfo('P', 1, null));
      hostManager.toys.add(edge..addListener(hostManager.notifyListeners));
      final host = PartnerLink(hostManager, connector: (_) async => _Sock(relay));
      hostManager.attachRemote(host);
      final ctlManager = ToyManager(ble: _FakeBle());
      final ctl = PartnerLink(ctlManager, connector: (_) async => _Sock(relay));
      ctlManager.attachRemote(ctl);
      host.setRelayUrl('wss://r/ws');
      ctl.setRelayUrl('wss://r/ws');
      async.flushMicrotasks();
      host.startSharing();
      async.flushMicrotasks();
      ctl.joinPartner(host.code!);
      async.flushMicrotasks();
      expect(ctl.partnerPlaysPatterns, isTrue);
      expect(ctl.canSendPatterns, isTrue);

      // A long pattern from the partner screen's picker.
      final r = Random(2);
      final big = Pattern.channels(
        name: 'Big',
        functions: const ['v1', 'v2'],
        frames: [
          [20, 0],
          [0, 20],
          for (var i = 0; i < 20000; i++) [r.nextInt(21), r.nextInt(21)],
        ],
      );
      expect(ctl.playOnPartner(big), isTrue);
      async.flushMicrotasks();
      final chunks = relay.fromController.where((m) => m['k'] == 'pat').length;
      expect(chunks, greaterThan(1));
      expect(relay.fromController.where((m) => m['k'] == 'set'), isEmpty, reason: 'no per-frame messages');
      expect(hostManager.player.current?.name, 'Big');
      expect(host.partnerPattern?.name, 'Big');
      expect(edge.levels, [20, 0]);
      async.elapse(const Duration(milliseconds: 100));
      expect(edge.levels, [0, 20], reason: 'the host steps through it itself');
      expect(ctl.sentPattern, same(big));
      expect(ctl.sentPosition, 1);

      // Seek, then play it again: the host already has it, so no new chunks.
      ctl.seekOnPartner(0);
      async.flushMicrotasks();
      expect(edge.levels, [20, 0]);
      relay.fromController.clear();
      ctl.playOnPartner(big);
      async.flushMicrotasks();
      expect(relay.fromController.where((m) => m['k'] == 'pat'), isEmpty);

      ctl.stopOnPartner();
      async.flushMicrotasks();
      expect(hostManager.player.current, isNull);
      expect(edge.levels, [0, 0]);
      expect(ctl.sentPattern, isNull);

      // From the Patterns tab (Follow controls on): sent whole too, and its
      // seek and stop follow.
      final small = Pattern.channels(
        name: 'Small',
        functions: const ['v1', 'v2'],
        frames: const [
          [5, 5],
          [10, 10],
          [15, 15],
        ],
      );
      ctlManager.playPattern(small);
      async.flushMicrotasks();
      expect(hostManager.player.current?.name, 'Small');
      expect(edge.levels, [5, 5]);
      ctlManager.seekPattern(1);
      async.flushMicrotasks();
      expect(edge.levels, [15, 15]);
      // Pause, speed and loop from the Patterns tab reach their phone too.
      ctlManager.pausePattern();
      async.flushMicrotasks();
      expect(hostManager.player.isPaused, isTrue);
      expect(edge.levels, [0, 0]);
      ctlManager.setPatternSpeed(1.5);
      ctlManager.setPatternLoop(false);
      ctlManager.resumePattern();
      async.flushMicrotasks();
      expect(hostManager.player.isPaused, isFalse);
      expect(hostManager.player.speed, 1.5);
      expect(hostManager.player.loop, isFalse);
      ctlManager.setPatternLoop(true);
      ctlManager.setPatternSpeed(1);
      async.elapse(const Duration(milliseconds: 600));
      ctlManager.stopPattern();
      async.flushMicrotasks();
      expect(hostManager.player.current, isNull);
      expect(edge.levels, [0, 0]);

      // If the host stops it on their phone, the controller notices.
      ctl.playOnPartner(small);
      async.elapse(const Duration(milliseconds: 700)); // host confirms in its toy list
      hostManager.stopPattern();
      async.elapse(const Duration(milliseconds: 700));
      expect(ctl.sentPattern, isNull);

      // Pausing stops it and ignores new ones.
      ctl.playOnPartner(small);
      async.flushMicrotasks();
      host.setPaused(true);
      expect(hostManager.player.current, isNull);
      ctl.playOnPartner(big);
      async.flushMicrotasks();
      expect(hostManager.player.current, isNull, reason: 'paused');
      host.setPaused(false);
      async.elapse(const Duration(milliseconds: 700));

      // Moving a slider takes over from the pattern.
      ctl.playOnPartner(small);
      async.flushMicrotasks();
      ctl.setPercent(ctl.toys.single.id, 0, 50);
      async.elapse(const Duration(milliseconds: 150));
      expect(hostManager.player.current, isNull);
      expect(ctl.sentPattern, isNull);
      expect(edge.levels, [10, 0]);

      // Silence stops a pattern too.
      ctl.playOnPartner(small);
      async.flushMicrotasks();
      expect(hostManager.player.current, isNotNull);
      for (final s in [relay.ctl!]) {
        s.closed = true;
      }
      async.elapse(const Duration(seconds: 8));
      expect(hostManager.player.current, isNull, reason: 'silence');

      host.dispose();
      ctl.dispose();
      edge.dispose();
      hostManager.player.stop(silent: true);
      ctlManager.player.stop(silent: true);
      async.flushMicrotasks();
    });
  });

  testWidgets('the Partner screen picks a pattern and plays it on their toys', (tester) async {
    final relay = _MiniRelay();
    final hostManager = ToyManager(ble: _FakeBle());
    final hush = ToyConnection(_FakeBle(), id: 'h', advertisedName: 'LVS-Z1')
      ..debugMarkReady(const DeviceTypeInfo('Z', 1, null));
    hostManager.toys.add(hush);
    final host = PartnerLink(hostManager, connector: (_) async => _Sock(relay));
    final ctlManager = ToyManager(ble: _FakeBle());
    final ctl = PartnerLink(ctlManager, connector: (_) async => _Sock(relay));
    ctlManager.attachRemote(ctl);
    final store = PatternStore();
    await tester.runAsync(() async {
      await store.load();
      await host.setRelayUrl('wss://r/ws');
      await ctl.setRelayUrl('wss://r/ws');
      await host.startSharing();
      await Future<void>.delayed(Duration.zero);
      await ctl.joinPartner(host.code!);
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    expect(ctl.canSendPatterns, isTrue);

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: ctl),
          ChangeNotifierProvider.value(value: store),
        ],
        child: MaterialApp(theme: MotorControlTheme.dark(), home: const PartnerPage()),
      ),
    );
    await tester.tap(find.text('Play a pattern'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'stair');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Staircase'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();

    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }

    // Choosing a pattern opens the player, playing on their toys only.
    expect(hostManager.player.current?.name, 'Staircase');
    expect(ctlManager.player.current, isNull, reason: 'plays on their toys only');
    expect(find.text('Pattern play'), findsOneWidget);
    expect(find.text('Your partner\'s toys'), findsOneWidget);
    expect(find.text('Staircase'), findsWidgets);
    expect(find.text('Speed'), findsOneWidget);

    // Pause and resume reach their phone.
    await tester.tap(find.byTooltip('Pause'));
    await settle();
    expect(hostManager.player.isPaused, isTrue);
    expect(hush.levels, [0], reason: 'paused toys are still');
    await tester.tap(find.byTooltip('Play'));
    await settle();
    expect(hostManager.player.isPaused, isFalse);

    // Speed.
    await tester.tap(find.text('Speed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2×'));
    await tester.pumpAndSettle();
    await settle();
    expect(hostManager.player.speed, 2);
    expect(find.text(' · 2×'), findsOneWidget);

    // Loop off.
    await tester.tap(find.byTooltip('Looping (tap for once)'));
    await settle();
    expect(hostManager.player.loop, isFalse);

    // Skip forward 15 s moves their position too.
    final before = ctl.partnerPlayer.position;
    await tester.tap(find.byTooltip('Forward 15 seconds'));
    await settle();
    expect(ctl.partnerPlayer.position, greaterThan(before));
    expect(hostManager.player.position, ctl.partnerPlayer.position);

    // Stop. Their phone gets its own speed and loop back.
    await tester.tap(find.byTooltip('Stop pattern'));
    await settle();
    expect(hostManager.player.current, isNull);
    expect(ctl.sentPattern, isNull);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    expect(hostManager.player.speed, 1);
    expect(hostManager.player.loop, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await host.stop();
      await ctl.stop();
    });
    hostManager.player.stop(silent: true);
    host.dispose();
    ctl.dispose();
    hush.dispose();
  });
}

extension<T> on T {
  T let(void Function(T) f) {
    f(this);
    return this;
  }
}
