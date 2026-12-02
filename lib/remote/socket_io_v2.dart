import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// A minimal Socket.IO 2.x client (Engine.IO protocol 3) over a WebSocket,
/// which is what Lovense's Standard Socket API expects. It supports just what
/// that API uses: the default namespace, events in both directions, and the
/// ping/pong keep-alive. No acknowledgements, binary data or polling.

/// One decoded Engine.IO / Socket.IO packet.
sealed class SioPacket {
  const SioPacket();

  /// Decodes a WebSocket text frame. Unknown frames decode to [SioOther].
  static SioPacket decode(String frame) {
    if (frame.isEmpty) return const SioOther('');
    switch (frame[0]) {
      case '0':
        final info = frame.length > 1 ? jsonDecode(frame.substring(1)) as Map<String, dynamic> : const {};
        return SioOpen(
          pingInterval: Duration(milliseconds: (info['pingInterval'] as num?)?.toInt() ?? 25000),
          pingTimeout: Duration(milliseconds: (info['pingTimeout'] as num?)?.toInt() ?? 20000),
        );
      case '1':
        return const SioClose();
      case '3':
        return const SioPong();
      case '4':
        // Socket.IO packet inside an Engine.IO message.
        if (frame.length < 2) return SioOther(frame);
        final rest = frame.substring(2);
        switch (frame[1]) {
          case '0':
            return const SioConnected();
          case '1':
            return const SioDisconnected();
          case '4':
            return SioError(rest);
          case '2':
            // Optional ack id digits before the JSON array.
            final start = rest.indexOf('[');
            if (start < 0) return SioOther(frame);
            final list = jsonDecode(rest.substring(start)) as List<dynamic>;
            if (list.isEmpty || list.first is! String) return SioOther(frame);
            return SioEvent(list.first as String, list.length > 1 ? list[1] : null);
        }
    }
    return SioOther(frame);
  }
}

class SioOpen extends SioPacket {
  const SioOpen({required this.pingInterval, required this.pingTimeout});
  final Duration pingInterval;
  final Duration pingTimeout;
}

class SioClose extends SioPacket {
  const SioClose();
}

class SioPong extends SioPacket {
  const SioPong();
}

class SioConnected extends SioPacket {
  const SioConnected();
}

class SioDisconnected extends SioPacket {
  const SioDisconnected();
}

class SioError extends SioPacket {
  const SioError(this.message);
  final String message;
}

class SioEvent extends SioPacket {
  const SioEvent(this.name, this.data);
  final String name;
  final Object? data;
}

class SioOther extends SioPacket {
  const SioOther(this.frame);
  final String frame;
}

/// Encodes an event for sending.
String encodeSioEvent(String name, Object? data) => '42${jsonEncode([name, ?data])}';

/// Engine.IO ping frame.
const sioPing = '2';

/// A text WebSocket, so tests can stand in for the network.
abstract class TextSocket {
  Stream<String> get messages;
  void send(String text);
  Future<void> close();
}

/// Opens a [TextSocket] to a URL.
typedef TextSocketConnector = Future<TextSocket> Function(Uri uri);

Future<TextSocket> connectWebSocket(Uri uri) async => _IoTextSocket(await WebSocket.connect(uri.toString()));

class _IoTextSocket implements TextSocket {
  _IoTextSocket(this._ws);
  final WebSocket _ws;

  @override
  Stream<String> get messages => _ws.where((m) => m is String).cast<String>();

  @override
  void send(String text) => _ws.add(text);

  @override
  Future<void> close() => _ws.close();
}

/// Connection to one Socket.IO 2.x endpoint. Call [connect]; listen to
/// [events]; [onClosed] fires once when the link ends for any reason.
class SocketIoV2Client {
  SocketIoV2Client(this.uri, {TextSocketConnector? connector, this.onClosed})
    : _connector = connector ?? connectWebSocket;

  final Uri uri;
  final TextSocketConnector _connector;

  /// Called once when the connection ends, with the reason.
  final void Function(String reason)? onClosed;

  final _events = StreamController<SioEvent>.broadcast();
  Stream<SioEvent> get events => _events.stream;

  TextSocket? _socket;
  StreamSubscription<String>? _sub;
  Timer? _pingTimer;
  Timer? _pongTimer;
  bool _closed = false;
  final _ready = Completer<void>();

  /// True once Socket.IO says the namespace is connected.
  bool get isConnected => _ready.isCompleted && !_closed;

  /// Opens the WebSocket and waits for Socket.IO's connect packet.
  Future<void> connect({Duration timeout = const Duration(seconds: 15)}) async {
    final socket = await _connector(uri).timeout(timeout);
    _socket = socket;
    _sub = socket.messages.listen(_onFrame, onDone: () => _end('connection closed'), onError: (Object e) => _end('$e'));
    await _ready.future.timeout(
      timeout,
      onTimeout: () {
        _end('no reply from the server');
        throw TimeoutException('Socket.IO handshake timed out');
      },
    );
  }

  void emit(String event, [Object? data]) {
    if (_closed) return;
    _socket?.send(encodeSioEvent(event, data));
  }

  void _onFrame(String frame) {
    final SioPacket packet;
    try {
      packet = SioPacket.decode(frame);
    } on FormatException catch (e) {
      debugPrint('bad Socket.IO frame: $e');
      return;
    }
    switch (packet) {
      case SioOpen(:final pingInterval, :final pingTimeout):
        _pingTimer?.cancel();
        _pingTimer = Timer.periodic(pingInterval, (_) {
          _socket?.send(sioPing);
          _pongTimer ??= Timer(pingTimeout, () => _end('server stopped answering'));
        });
      case SioPong():
        _pongTimer?.cancel();
        _pongTimer = null;
      case SioConnected():
        if (!_ready.isCompleted) _ready.complete();
      case SioEvent():
        _events.add(packet);
      case SioError(:final message):
        _end('server error: $message');
      case SioClose() || SioDisconnected():
        _end('server closed the connection');
      case SioOther():
        break;
    }
  }

  void _end(String reason) {
    if (_closed) return;
    _closed = true;
    _pingTimer?.cancel();
    _pongTimer?.cancel();
    _sub?.cancel();
    unawaited(_socket?.close());
    if (!_ready.isCompleted) _ready.completeError(StateError(reason));
    // A failed handshake is reported by connect(); don't leave it unhandled.
    _ready.future.ignore();
    onClosed?.call(reason);
    _events.close();
  }

  /// Closes the connection. [onClosed] still fires.
  void close() => _end('closed by app');
}
