import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/remote/lovense_cloud.dart';
import 'package:pulse_remote/remote/remote_session.dart';
import 'package:pulse_remote/remote/socket_io_v2.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stand-in for Lovense's socket server.
class _FakeSocket implements TextSocket {
  final _in = StreamController<String>();
  final sent = <String>[];
  bool closed = false;

  @override
  Stream<String> get messages => _in.stream;

  @override
  void send(String text) => sent.add(text);

  @override
  Future<void> close() async {
    closed = true;
  }

  void server(String frame) => _in.add(frame);
  void serverEvent(String name, Object data) => server(encodeSioEvent(name, jsonEncode(data)));
  void drop() => _in.close();

  /// Events the app sent, decoded.
  List<SioEvent> get events => sent.map(SioPacket.decode).whereType<SioEvent>().toList();
}

void main() {
  group('Socket.IO 2.x frames', () {
    test('decode open, connect, pong, events and errors', () {
      final open = SioPacket.decode('0{"sid":"x","pingInterval":25000,"pingTimeout":5000}') as SioOpen;
      expect(open.pingInterval, const Duration(seconds: 25));
      expect(SioPacket.decode('40'), isA<SioConnected>());
      expect(SioPacket.decode('3'), isA<SioPong>());
      final e = SioPacket.decode('42["basicapi_get_qrcode_tc","{\\"code\\":0}"]') as SioEvent;
      expect(e.name, 'basicapi_get_qrcode_tc');
      expect(e.data, '{"code":0}');
      expect((SioPacket.decode('4212["a",{"b":1}]') as SioEvent).data, {'b': 1});
      expect(SioPacket.decode('44"nope"'), isA<SioError>());
      expect(SioPacket.decode('41'), isA<SioDisconnected>());
    });

    test('encode events', () {
      expect(encodeSioEvent('x', {'a': 1}), '42["x",{"a":1}]');
      expect(encodeSioEvent('x', null), '42["x"]');
    });
  });

  test('socket address follows Lovense\'s format', () {
    final uri = buildSocketUri(
      socketIoUrl: 'https://c.lovense-api.com/abc?ntoken=T%2B1',
      socketIoPath: 'dev',
      authToken: 'A',
    );
    expect(uri.scheme, 'wss');
    expect(uri.host, 'c.lovense-api.com');
    expect(uri.path, '/dev/');
    expect(uri.queryParameters, {'ntoken': 'T+1', 'EIO': '3', 'transport': 'websocket'});
    expect(
      buildSocketUri(socketIoUrl: 'c.lovense-api.com', socketIoPath: '/x/', authToken: 'A').queryParameters['ntoken'],
      'A',
    );
  });

  group('remote toys', () {
    test('models are matched from the Lovense app\'s names', () {
      expect(modelForRemoteToy(toyType: 'edge').name, 'Edge');
      expect(modelForRemoteToy(name: 'Lush 3').name, 'Lush');
      expect(modelForRemoteToy(toyType: 'solace pro').name, 'Solace Pro');
      expect(modelForRemoteToy(toyType: 'mystery'), same(ToyModel.generic));
    });

    test('commands name each motor the Standard API way', () {
      expect(remoteActionNames(toyCatalog['P']!), ['Vibrate1', 'Vibrate2']);
      expect(remoteActionNames(toyCatalog['B']!), ['Vibrate', 'Pump']);
      expect(remoteActionNames(toyCatalog['A']!), ['Vibrate', 'Rotate']);
      expect(remoteActionNames(toyCatalog['EI-FW3']!), ['Vibrate1', 'Vibrate2', 'Fingering']);
      expect(remoteActionNames(toyCatalog['BA']!), ['Thrusting']);

      final edge = remoteFunctionCommand('t1', toyCatalog['P']!, [10, 0]);
      expect(edge, {'command': 'Function', 'action': 'Vibrate1:10', 'timeSec': 4.0, 'toy': 't1', 'apiVer': 1});
      expect(remoteFunctionCommand('t1', toyCatalog['P']!, [0, 0])['action'], 'Stop');
      expect(remoteFunctionCommand('t1', toyCatalog['P']!, [0, 0])['timeSec'], 0);
    });
  });

  group('session', () {
    late _FakeSocket socket;
    late List<(Uri, Map<String, Object?>)> posts;

    RemoteSession newSession({String builtInToken = '', String builtInWebsiteName = ''}) {
      socket = _FakeSocket();
      posts = [];
      return RemoteSession(
        builtInToken: builtInToken,
        builtInWebsiteName: builtInWebsiteName,
        poster: (url, body) async {
          posts.add((url, body));
          if (url == LovenseCloud.getTokenUrl) {
            return {
              'code': 0,
              'data': {'authToken': 'AUTH'},
            };
          }
          return {
            'code': 0,
            'data': {'socketIoUrl': 'https://sock.example', 'socketIoPath': '/io'},
          };
        },
        connector: (uri) async {
          expect(uri.toString(), 'wss://sock.example/io/?ntoken=AUTH&EIO=3&transport=websocket');
          return socket;
        },
      );
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('set up, connect, get a QR code, link a toy and control it', () {
      fakeAsync((async) {
        final s = newSession();
        s.load();
        async.flushMicrotasks();
        expect(s.state, RemoteState.notSetUp);

        s.saveSettings(developerToken: 'DEV', websiteName: 'My Site');
        async.flushMicrotasks();
        expect(s.state, RemoteState.idle);

        s.connect();
        async.flushMicrotasks();
        expect(posts.first.$2, containsPair('token', 'DEV'));
        expect(posts.last.$2, {'platform': 'My Site', 'authToken': 'AUTH'});
        socket
          ..server('0{"sid":"s","pingInterval":25000,"pingTimeout":5000}')
          ..server('40');
        async.flushMicrotasks();
        expect(s.state, RemoteState.waitingForScan);
        final ask = socket.events.single;
        expect(ask.name, LovenseCloud.qrEvent);

        socket.serverEvent(LovenseCloud.qrReply, {
          'code': 0,
          'data': {'qrcodeUrl': 'https://qr.example/1.jpg', 'qrcode': 'QR', 'ackId': (ask.data as Map)['ackId']},
        });
        async.flushMicrotasks();
        expect(s.qrUrl, 'https://qr.example/1.jpg');

        socket.serverEvent(LovenseCloud.deviceInfo, {
          'online': true,
          'toyList': [
            {'id': 'e1', 'name': 'Edge 2', 'toyType': 'edge', 'battery': 90, 'connected': true},
          ],
        });
        async.flushMicrotasks();
        expect(s.state, RemoteState.linked);
        expect(s.toys.single.model.name, 'Edge');
        expect(s.canControl, isTrue);

        socket.sent.clear();
        s.setPercent('e1', 1, 50);
        async.elapse(const Duration(milliseconds: 250));
        expect(socket.events.single.data, containsPair('action', 'Vibrate2:10'));

        // Refreshed while running, so a dropped app stops the toy soon.
        socket.sent.clear();
        async.elapse(const Duration(seconds: 3));
        expect(socket.events.map((e) => (e.data as Map)['action']), contains('Vibrate2:10'));

        // Patterns and the touch pad follow along.
        socket.sent.clear();
        s.applyFrame({'v1': 20, 'v2': 0});
        async.elapse(const Duration(milliseconds: 250));
        expect(socket.events.last.data, containsPair('action', 'Vibrate1:20'));

        // Its own pattern player drives only the remote toys, with pause and speed.
        expect(s.patternPlayer.canPlay, isTrue);
        socket.sent.clear();
        s.patternPlayer.play(
          Pattern.channels(
            name: 'p',
            functions: const ['v1', 'v2'],
            frames: const [
              [10, 0],
              [0, 15],
            ],
          ),
        );
        async.elapse(const Duration(milliseconds: 250));
        // Sent at most every 200 ms, so the newest frame wins.
        expect(socket.events.map((e) => (e.data as Map)['action']), contains('Vibrate2:15'));
        // Frames from the Patterns tab don't fight it while it plays.
        s.applyFrame({'v1': 3, 'v2': 3});
        expect(s.toys.single.levels, isNot([3, 3]));
        s.patternPlayer.pause();
        async.elapse(const Duration(milliseconds: 250));
        expect(s.toys.single.levels, [0, 0]);
        s.patternPlayer.setSpeed(2);
        s.patternPlayer.resume();
        expect(s.patternPlayer.speed, 2);
        async.elapse(const Duration(milliseconds: 100));
        expect(s.toys.single.levels.any((l) => l > 0), isTrue);
        // A slider takes over.
        s.setPercent('e1', 0, 100);
        expect(s.patternPlayer.pattern, isNull);
        async.elapse(const Duration(milliseconds: 250));

        socket.sent.clear();
        s.stopAll();
        expect(socket.events.single.data, containsPair('action', 'Stop'));

        // Keep-alive pings.
        socket.sent.clear();
        async.elapse(const Duration(seconds: 26));
        expect(socket.sent, contains('2'));
        socket.server('3');

        s.disconnect();
        async.flushMicrotasks();
        expect(socket.closed, isTrue);
        expect(s.state, RemoteState.idle);
        s.dispose();
      });
    });

    test('a build with a built-in token and Website Name is ready at once; saved ones win', () {
      fakeAsync((async) {
        final s = newSession(builtInToken: 'BUILT', builtInWebsiteName: 'Built Site');
        s.load();
        async.flushMicrotasks();
        expect(s.isSetUp, isTrue);
        expect(s.state, RemoteState.idle);
        expect(s.usingBuiltInToken, isTrue);
        expect(s.platform, 'Built Site');
        expect(s.hasSavedToken, isFalse);

        s.connect();
        async.flushMicrotasks();
        expect(posts.first.$2, containsPair('token', 'BUILT'));
        expect(posts.last.$2, containsPair('platform', 'Built Site'));
        s.disconnect();
        async.flushMicrotasks();

        // Your own token and name take over…
        s.saveSettings(developerToken: 'MINE', websiteName: 'My Site');
        async.flushMicrotasks();
        expect(s.usingBuiltInToken, isFalse);
        posts.clear();
        s.connect();
        async.flushMicrotasks();
        expect(posts.first.$2, containsPair('token', 'MINE'));
        expect(posts.last.$2, containsPair('platform', 'My Site'));
        s.disconnect();
        async.flushMicrotasks();

        // …until you go back to the built-in ones.
        s.forgetSettings();
        async.flushMicrotasks();
        expect(s.state, RemoteState.idle);
        expect(s.usingBuiltInToken, isTrue);
        expect(s.platform, 'Built Site');
        posts.clear();
        s.connect();
        async.flushMicrotasks();
        expect(posts.first.$2, containsPair('token', 'BUILT'));
        s.disconnect();
        async.flushMicrotasks();
        s.dispose();
      });
    });

    test('Firebase defaults override the build and are overridden by app settings', () {
      fakeAsync((async) {
        final s = newSession(builtInToken: 'BUILT', builtInWebsiteName: 'Built Site');
        s.load();
        async.flushMicrotasks();
        expect(s.defaultSource, 'build');

        s.applyCloudDefaults(token: 'CLOUD', websiteName: 'Cloud Site');
        expect(s.defaultSource, 'Firebase');
        expect(s.platform, 'Cloud Site');
        s.connect();
        async.flushMicrotasks();
        expect(posts.first.$2, containsPair('token', 'CLOUD'));
        expect(posts.last.$2, containsPair('platform', 'Cloud Site'));
        s.disconnect();
        async.flushMicrotasks();

        s.saveSettings(developerToken: 'MINE', websiteName: 'My Site');
        async.flushMicrotasks();
        s.applyCloudDefaults(token: 'CLOUD2', websiteName: 'Cloud Site 2');
        expect(s.platform, 'My Site');
        posts.clear();
        s.connect();
        async.flushMicrotasks();
        expect(posts.first.$2, containsPair('token', 'MINE'));
        s.disconnect();
        async.flushMicrotasks();

        // Empty Firebase values fall back to the build's.
        s.forgetSettings();
        async.flushMicrotasks();
        s.applyCloudDefaults(token: '', websiteName: '');
        expect(s.platform, 'Built Site');
        expect(s.usingBuiltInToken, isTrue);
        s.dispose();
      });
    });

    test('Firebase defaults alone make remote play ready', () {
      fakeAsync((async) {
        final s = newSession();
        s.load();
        async.flushMicrotasks();
        expect(s.state, RemoteState.notSetUp);
        s.applyCloudDefaults(token: 'CLOUD', websiteName: 'Cloud Site');
        expect(s.state, RemoteState.idle);
        s.applyCloudDefaults(token: '', websiteName: '');
        expect(s.state, RemoteState.notSetUp);
        s.dispose();
      });
    });

    test('without built-in settings, Forget leaves it not set up', () {
      fakeAsync((async) {
        final s = newSession();
        s.load();
        async.flushMicrotasks();
        expect(s.state, RemoteState.notSetUp);
        s.saveSettings(developerToken: 'MINE', websiteName: 'My Site');
        async.flushMicrotasks();
        expect(s.state, RemoteState.idle);
        s.forgetSettings();
        async.flushMicrotasks();
        expect(s.state, RemoteState.notSetUp);
        expect(s.hasToken, isFalse);
        s.dispose();
      });
    });

    test('a dropped connection retries', () {
      fakeAsync((async) {
        final s = newSession();
        s.saveSettings(developerToken: 'DEV', websiteName: 'Site');
        async.flushMicrotasks();
        s.connect();
        async.flushMicrotasks();
        socket.server('40');
        async.flushMicrotasks();
        expect(s.state, RemoteState.waitingForScan);

        final first = socket;
        first.drop();
        async.flushMicrotasks();
        expect(s.reconnecting, isTrue);
        expect(s.state, RemoteState.connecting);

        // The next attempt opens a new socket.
        socket = _FakeSocket();
        async.elapse(RemoteSession.reconnectDelay);
        async.flushMicrotasks();
        expect(posts.where((p) => p.$1 == LovenseCloud.getTokenUrl), hasLength(2));
        s.dispose();
      });
    });

    test('Lovense errors are shown, not thrown', () {
      fakeAsync((async) {
        final s = RemoteSession(
          poster: (url, body) async => {'code': 50001, 'message': 'Invalid token'},
          connector: (_) async => throw StateError('unused'),
        );
        s.saveSettings(developerToken: 'BAD', websiteName: 'Site');
        async.flushMicrotasks();
        s.connect();
        async.flushMicrotasks();
        expect(s.state, RemoteState.error);
        expect(s.error, contains('Invalid token'));
        s.dispose();
      });
    });
  });
}
