import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pulse_relay/relay.dart';
import 'package:test/test.dart';

class FakePeer implements RelayPeer {
  final _in = StreamController<String>();
  final out = <Map<String, dynamic>>[];
  bool closed = false;

  @override
  Stream<String> get messages => _in.stream;
  @override
  void send(String text) => out.add(jsonDecode(text) as Map<String, dynamic>);
  @override
  void close() => closed = true;

  void say(Map<String, Object?> m) => _in.add(jsonEncode(m));
  Future<void> leave() => _in.close();
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('host gets a code, controller joins, messages pass both ways', () async {
    final relay = Relay();
    final host = FakePeer(), ctl = FakePeer();
    relay.handle(host);
    relay.handle(ctl);
    host.say({'t': 'host'});
    await settle();
    final code = host.out.single['code'] as String;
    expect(code, matches(RegExp(r'^[A-Z2-9]{5}-[A-Z2-9]{5}$')));

    ctl.say({'t': 'join', 'code': code.toLowerCase().replaceAll('-', ' ')});
    await settle();
    expect(ctl.out.map((m) => m['t']), ['joined', 'peer']);
    expect(host.out.last, {'t': 'peer', 'online': true});

    ctl.say({
      't': 'msg',
      'd': {'set': 1},
    });
    host.say({
      't': 'msg',
      'd': {'toys': []},
    });
    await settle();
    expect(host.out.last, {
      't': 'msg',
      'd': {'set': 1},
    });
    expect(ctl.out.last, {
      't': 'msg',
      'd': {'toys': []},
    });
  });

  test('wrong codes and a second controller are refused', () async {
    final relay = Relay();
    final host = FakePeer(), a = FakePeer(), b = FakePeer(), c = FakePeer();
    for (final p in [host, a, b, c]) {
      relay.handle(p);
    }
    host.say({'t': 'host'});
    await settle();
    final code = host.out.single['code'];
    c.say({'t': 'join', 'code': 'AAAAA-AAAAA'});
    a.say({'t': 'join', 'code': code});
    await settle();
    b.say({'t': 'join', 'code': code});
    await settle();
    expect(c.out.single['msg'], 'no such code');
    expect(b.out.single['msg'], contains('already'));
  });

  test('controller leaving is reported; host can resume after a drop', () async {
    final relay = Relay(resumeWindow: const Duration(milliseconds: 50));
    final host = FakePeer(), ctl = FakePeer();
    relay
      ..handle(host)
      ..handle(ctl);
    host.say({'t': 'host'});
    await settle();
    final room = host.out.single;
    ctl.say({'t': 'join', 'code': room['code']});
    await settle();

    await host.leave();
    await settle();
    expect(ctl.out.last, {'t': 'peer', 'online': false});

    final host2 = FakePeer();
    relay.handle(host2);
    host2.say({'t': 'host', 'code': room['code'], 'key': 'wrong'});
    await settle();
    expect(host2.out.single['t'], 'error');

    final host3 = FakePeer();
    relay.handle(host3);
    host3.say({'t': 'host', 'code': room['code'], 'key': room['key']});
    await settle();
    expect(host3.out.first['code'], room['code']);
    expect(ctl.out.last, {'t': 'peer', 'online': true});

    await ctl.leave();
    await settle();
    expect(host3.out.last, {'t': 'peer', 'online': false});
  });

  test('room closes when the host does not come back', () async {
    final relay = Relay(resumeWindow: const Duration(milliseconds: 20));
    final host = FakePeer(), ctl = FakePeer();
    relay
      ..handle(host)
      ..handle(ctl);
    host.say({'t': 'host'});
    await settle();
    ctl.say({'t': 'join', 'code': host.out.single['code']});
    await settle();
    await host.leave();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(relay.roomCount, 0);
    expect(ctl.closed, isTrue);
  });

  test('guessing codes is rate limited', () async {
    final relay = Relay();
    final p = FakePeer();
    relay.handle(p, address: '1.2.3.4');
    for (var i = 0; i < Relay.joinsPerMinute + 1; i++) {
      final q = FakePeer();
      relay.handle(q, address: '1.2.3.4');
      q.say({'t': 'join', 'code': 'AAAAA-AAAAA'});
      await settle();
      if (i == Relay.joinsPerMinute) expect(q.out.single['msg'], contains('too many'));
    }
  });

  test('serves over a real WebSocket', () async {
    final server = await serveRelay(Relay(), port: 0);
    addTearDown(() => server.close(force: true));
    final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
    final first = ws.first;
    ws.add(jsonEncode({'t': 'host'}));
    expect(jsonDecode(await first as String)['t'], 'room');
    await ws.close();
  });
}
