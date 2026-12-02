import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Pairs a host (the phone with the toys) with one controller and forwards
/// messages between them. It never looks inside forwarded messages and
/// keeps nothing once a room closes.
///
/// Protocol (JSON text frames):
///   host → {"t":"host"}                        ← {"t":"room","code":C,"key":K}
///   host → {"t":"host","code":C,"key":K}       (resume after a drop) ← {"t":"room",...}
///   controller → {"t":"join","code":C}         ← {"t":"joined"}
///   either → {"t":"msg","d":…}                 → other side gets {"t":"msg","d":…}
///   relay → {"t":"peer","online":bool}         when the other side comes or goes
///   relay → {"t":"error","msg":…}
class Relay {
  Relay({this.resumeWindow = const Duration(minutes: 2), this.maxMessageBytes = 16 * 1024, Random? random})
    : _random = random ?? Random.secure();

  final Duration resumeWindow;
  final int maxMessageBytes;
  final Random _random;

  final Map<String, _Room> _rooms = {};
  final Map<String, List<DateTime>> _joinAttempts = {};

  /// Joins allowed per address per minute, to stop code guessing.
  static const joinsPerMinute = 20;

  int get roomCount => _rooms.length;

  // No 0/O, 1/I/L, so codes read cleanly aloud or in a message.
  static const _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  String _newCode() {
    String code;
    do {
      code = List.generate(10, (_) => _alphabet[_random.nextInt(_alphabet.length)]).join();
    } while (_rooms.containsKey(code));
    return '${code.substring(0, 5)}-${code.substring(5)}';
  }

  String _newKey() => base64Url.encode(List.generate(24, (_) => _random.nextInt(256)));

  static String normaliseCode(String raw) {
    final c = raw.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    return c.length == 10 ? '${c.substring(0, 5)}-${c.substring(5)}' : c;
  }

  /// Handles one connected client until it disconnects.
  void handle(RelayPeer peer, {String address = ''}) {
    _Room? room;
    var isHost = false;

    void send(RelayPeer p, Map<String, Object?> m) => p.send(jsonEncode(m));

    peer.messages.listen(
      (text) {
        if (text.length > maxMessageBytes) {
          send(peer, {'t': 'error', 'msg': 'message too large'});
          return;
        }
        Map<String, dynamic> m;
        try {
          m = jsonDecode(text) as Map<String, dynamic>;
        } catch (_) {
          send(peer, {'t': 'error', 'msg': 'bad message'});
          return;
        }
        switch (m['t']) {
          case 'host' when room == null:
            final code = m['code'] is String ? normaliseCode(m['code'] as String) : null;
            final existing = code == null ? null : _rooms[code];
            if (existing != null) {
              if (existing.hostKey != m['key'] || existing.host != null) {
                send(peer, {'t': 'error', 'msg': 'cannot resume that room'});
                return;
              }
              room = existing..closeTimer?.cancel();
            } else {
              final c = _newCode();
              room = _rooms[c] = _Room(c, _newKey());
            }
            isHost = true;
            room!.host = peer;
            send(peer, {'t': 'room', 'code': room!.code, 'key': room!.hostKey});
            if (room!.controller != null) {
              send(peer, {'t': 'peer', 'online': true});
              send(room!.controller!, {'t': 'peer', 'online': true});
            }
          case 'join' when room == null:
            if (!_allowJoin(address)) {
              send(peer, {'t': 'error', 'msg': 'too many attempts, wait a minute'});
              return;
            }
            final r = _rooms[normaliseCode('${m['code'] ?? ''}')];
            if (r == null) {
              send(peer, {'t': 'error', 'msg': 'no such code'});
              return;
            }
            if (r.controller != null) {
              send(peer, {'t': 'error', 'msg': 'someone is already in control'});
              return;
            }
            room = r..controller = peer;
            send(peer, {'t': 'joined'});
            if (r.host != null) {
              send(peer, {'t': 'peer', 'online': true});
              send(r.host!, {'t': 'peer', 'online': true});
            }
          case 'msg' when room != null:
            final other = isHost ? room!.controller : room!.host;
            if (other != null) send(other, {'t': 'msg', 'd': m['d']});
          case 'ping':
            send(peer, {'t': 'pong'});
          default:
            send(peer, {'t': 'error', 'msg': 'unexpected message'});
        }
      },
      onDone: () {
        final r = room;
        if (r == null) return;
        if (isHost && r.host == peer) {
          r.host = null;
          if (r.controller != null) send(r.controller!, {'t': 'peer', 'online': false});
          // Keep the room briefly so the host can resume after a network blip.
          r.closeTimer = Timer(resumeWindow, () {
            if (r.host != null) return;
            if (r.controller != null) {
              send(r.controller!, {'t': 'error', 'msg': 'the host left'});
              r.controller!.close();
            }
            _rooms.remove(r.code);
          });
        } else if (!isHost && r.controller == peer) {
          r.controller = null;
          if (r.host != null) send(r.host!, {'t': 'peer', 'online': false});
        }
      },
      cancelOnError: true,
    );
  }

  bool _allowJoin(String address) {
    final now = DateTime.now();
    final list = _joinAttempts.putIfAbsent(address, () => [])
      ..removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    if (list.length >= joinsPerMinute) return false;
    list.add(now);
    if (_joinAttempts.length > 10000) _joinAttempts.removeWhere((_, v) => v.isEmpty);
    return true;
  }
}

class _Room {
  _Room(this.code, this.hostKey);
  final String code;
  final String hostKey;
  RelayPeer? host;
  RelayPeer? controller;
  Timer? closeTimer;
}

/// One client connection; a WebSocket in production, a fake in tests.
abstract class RelayPeer {
  Stream<String> get messages;
  void send(String text);
  void close();
}

class WebSocketPeer implements RelayPeer {
  WebSocketPeer(this.ws);
  final WebSocket ws;

  @override
  Stream<String> get messages => ws.where((m) => m is String).cast<String>();

  @override
  void send(String text) {
    if (ws.readyState == WebSocket.open) ws.add(text);
  }

  @override
  void close() => ws.close();
}

/// Serves the relay on [port]: WebSocket at /ws, health check at /health.
Future<HttpServer> serveRelay(Relay relay, {required int port, InternetAddress? address}) async {
  final server = await HttpServer.bind(address ?? InternetAddress.anyIPv4, port);
  server.listen((req) async {
    if (req.uri.path == '/health') {
      req.response
        ..headers.contentType = ContentType.text
        ..write('ok ${relay.roomCount}');
      await req.response.close();
      return;
    }
    if (req.uri.path == '/ws' && WebSocketTransformer.isUpgradeRequest(req)) {
      // Behind a reverse proxy the client address arrives in X-Forwarded-For.
      final forwarded = req.headers.value('x-forwarded-for')?.split(',').first.trim();
      final ip = forwarded ?? req.connectionInfo?.remoteAddress.address ?? '';
      final ws = await WebSocketTransformer.upgrade(req)
        ..pingInterval = const Duration(seconds: 20);
      relay.handle(WebSocketPeer(ws), address: ip);
      return;
    }
    req.response.statusCode = HttpStatus.notFound;
    await req.response.close();
  });
  return server;
}
