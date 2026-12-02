import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/lovense_protocol.dart';
import 'lovense_cloud.dart';
import 'remote_target.dart';
import 'socket_io_v2.dart';

enum RemoteState {
  /// No developer token or Website Name saved yet.
  notSetUp,

  /// Set up, not connected.
  idle,
  connecting,

  /// Connected; showing the QR code for the partner to scan.
  waitingForScan,

  /// The partner's Lovense Remote app is linked.
  linked,
  error,
}

/// A toy on the partner's phone, as the Lovense app reports it.
class RemoteToy {
  RemoteToy({
    required this.id,
    required this.name,
    required this.model,
    this.nickname,
    this.battery,
    this.connected = true,
  }) : levels = List.filled(model.outputs.length, 0);

  final String id;
  final String name;
  final String? nickname;
  final ToyModel model;
  int? battery;
  bool connected;

  /// Current level of each motor in device steps (0..20, pump 0..3).
  List<int> levels;

  String get displayName => (nickname?.isNotEmpty ?? false) ? '$nickname ($name)' : name;

  List<int> get percents => [for (var i = 0; i < levels.length; i++) (levels[i] * 100 / model.outputs[i].max).round()];
}

/// Remote play through Lovense's Standard Socket API: your partner scans a QR
/// code in Lovense Remote, then this app drives their toys over the internet.
class RemoteSession extends ChangeNotifier implements RemoteTarget {
  RemoteSession({JsonPoster? poster, TextSocketConnector? connector, FlutterSecureStorage? secureStorage})
    : _post = poster ?? postJson,
      _connector = connector ?? connectWebSocket,
      _secure = secureStorage ?? const FlutterSecureStorage();

  final JsonPoster _post;
  final TextSocketConnector _connector;
  final FlutterSecureStorage _secure;

  static const _tokenKey = 'lovense_developer_token';
  static const _platformKey = 'remote_platform';
  static const _uidKey = 'remote_uid';
  static const _followKey = 'remote_follow_controls';

  /// Minimum gap between commands, so the link isn't flooded.
  static const sendGap = Duration(milliseconds: 200);

  /// How long each command runs. Commands are refreshed while a toy is on,
  /// so if this app or the internet drops, toys stop within this time.
  static const runFor = Duration(seconds: 4);
  static const refreshEvery = Duration(milliseconds: 2500);

  static const reconnectDelay = Duration(seconds: 5);
  static const reconnectAttempts = 12;

  RemoteState state = RemoteState.notSetUp;
  String? error;
  String? platform;
  bool hasToken = false;

  /// When on, the touch pad, patterns and Stop all also drive remote toys.
  @override
  bool followControls = true;

  @override
  bool get usesNetwork => true;

  @override
  String? get backgroundStatus => switch (state) {
    RemoteState.linked => 'Lovense remote play linked',
    RemoteState.waitingForScan => 'Lovense remote play waiting for scan',
    RemoteState.connecting when reconnecting => 'Lovense remote play reconnecting',
    _ => null,
  };

  String? qrUrl;
  String? qrCode;

  /// Whether the partner's Lovense app is online, when known.
  bool? partnerOnline;
  final List<RemoteToy> toys = [];

  /// True while retrying after the connection dropped.
  bool reconnecting = false;

  String? _uid;
  SocketIoV2Client? _client;
  StreamSubscription<SioEvent>? _eventSub;
  final Set<String> _dirty = {};
  Timer? _flushTimer;
  Timer? _refreshTimer;
  Timer? _reconnectTimer;
  int _reconnectsLeft = 0;
  bool _disposed = false;
  String? _qrAck;

  bool get isSetUp => hasToken && (platform?.isNotEmpty ?? false);

  /// True when there are linked toys that can take commands.
  @override
  bool get canControl => state == RemoteState.linked && toys.any((t) => t.connected);

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      platform = prefs.getString(_platformKey);
      followControls = prefs.getBool(_followKey) ?? true;
      _uid = prefs.getString(_uidKey);
      if (_uid == null) {
        final r = Random.secure();
        _uid = 'pulse-${List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join()}';
        await prefs.setString(_uidKey, _uid!);
      }
      hasToken = (await _secure.read(key: _tokenKey))?.isNotEmpty ?? false;
    } catch (e) {
      debugPrint('remote settings not loaded: $e');
    }
    if (state == RemoteState.notSetUp && isSetUp) state = RemoteState.idle;
    _notify();
  }

  /// Saves the developer token (on the phone's secure storage) and the
  /// Website Name. A null [developerToken] keeps the saved one.
  Future<void> saveSettings({String? developerToken, required String websiteName}) async {
    final prefs = await SharedPreferences.getInstance();
    platform = websiteName.trim();
    await prefs.setString(_platformKey, platform!);
    final token = developerToken?.trim();
    if (token != null && token.isNotEmpty) {
      await _secure.write(key: _tokenKey, value: token);
      hasToken = true;
    }
    if (state == RemoteState.notSetUp && isSetUp) state = RemoteState.idle;
    _notify();
  }

  /// Deletes the saved token and Website Name, and disconnects.
  Future<void> forgetSettings() async {
    await disconnect();
    await _secure.delete(key: _tokenKey);
    (await SharedPreferences.getInstance()).remove(_platformKey);
    hasToken = false;
    platform = null;
    state = RemoteState.notSetUp;
    _notify();
  }

  Future<void> setFollowControls(bool value) async {
    followControls = value;
    _notify();
    (await SharedPreferences.getInstance()).setBool(_followKey, value);
  }

  /// Connects to Lovense and asks for a QR code.
  Future<void> connect() async {
    if (!isSetUp || state == RemoteState.connecting) return;
    _reconnectTimer?.cancel();
    state = RemoteState.connecting;
    error = null;
    _notify();
    try {
      final devToken = await _secure.read(key: _tokenKey);
      if (devToken == null || devToken.isEmpty) throw const LovenseCloudException('No developer token saved');
      final auth = await fetchAuthToken(
        _post,
        developerToken: devToken,
        uid: _uid ?? 'pulse-remote',
        uname: 'Pulse Remote',
      );
      final uri = await fetchSocketUri(_post, authToken: auth, platform: platform!);
      final client = SocketIoV2Client(uri, connector: _connector, onClosed: _onClosed);
      _client = client;
      _eventSub = client.events.listen(_onEvent);
      await client.connect();
      if (_disposed || _client != client) return;
      reconnecting = false;
      _reconnectsLeft = reconnectAttempts;
      // Already-linked partners show up through device info; until then, show the QR code.
      if (state == RemoteState.connecting) state = toys.isEmpty ? RemoteState.waitingForScan : RemoteState.linked;
      requestQrCode();
      _notify();
    } catch (e) {
      _teardown();
      if (reconnecting && _reconnectsLeft > 0) {
        _scheduleReconnect();
        return;
      }
      reconnecting = false;
      state = RemoteState.error;
      error = '$e';
      _notify();
    }
  }

  /// Asks Lovense for a fresh QR code (they expire after a few hours).
  void requestQrCode() {
    _qrAck = 'qr${DateTime.now().millisecondsSinceEpoch}';
    _client?.emit(LovenseCloud.qrEvent, {'ackId': _qrAck});
  }

  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    reconnecting = false;
    if (_client?.isConnected ?? false) {
      for (final t in toys) {
        if (t.levels.any((l) => l > 0)) {
          _client!.emit(LovenseCloud.command, remoteFunctionCommand(t.id, t.model, const []));
        }
      }
    }
    _teardown();
    toys.clear();
    qrUrl = qrCode = null;
    partnerOnline = null;
    state = isSetUp ? RemoteState.idle : RemoteState.notSetUp;
    _notify();
  }

  // ---- controls ----

  /// Sets motor [index] of toy [toyId] to [percent] (0..100).
  void setPercent(String toyId, int index, int percent) {
    final t = _toy(toyId);
    if (t == null || index >= t.levels.length) return;
    final next = List.of(t.levels)..[index] = (percent.clamp(0, 100) * t.model.outputs[index].max / 100).round();
    _setLevels(t, next);
  }

  /// Sets every motor of every remote toy to [fraction] (touch pad).
  @override
  void drive(double fraction) {
    if (!followControls) return;
    for (final t in toys) {
      _setLevels(t, [for (final o in t.model.outputs) (fraction.clamp(0.0, 1.0) * o.max).round()]);
    }
  }

  /// Applies a pattern frame to every remote toy; an empty frame stops them.
  @override
  void applyFrame(Map<String, int> frame) {
    if (!followControls) return;
    for (final t in toys) {
      _setLevels(t, frame.isEmpty ? List.filled(t.levels.length, 0) : mapPatternFrame(t.model, frame));
    }
  }

  /// Stops every remote toy right away.
  @override
  void stopAll() {
    for (final t in toys) {
      t.levels = List.filled(t.levels.length, 0);
      _dirty.add(t.id);
    }
    _flush();
    _notify();
  }

  RemoteToy? _toy(String id) => toys.where((t) => t.id == id).firstOrNull;

  void _setLevels(RemoteToy t, List<int> next) {
    if (listEquals(next, t.levels)) return;
    t.levels = next;
    _dirty.add(t.id);
    _notify();
    _flushTimer ??= Timer(sendGap, _flush);
  }

  void _flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final client = _client;
    if (client == null || !client.isConnected) {
      _dirty.clear();
      return;
    }
    for (final id in _dirty) {
      final t = _toy(id);
      if (t != null) client.emit(LovenseCloud.command, remoteFunctionCommand(t.id, t.model, t.levels, runFor: runFor));
    }
    _dirty.clear();
    _updateRefresh();
  }

  /// Re-sends running toys' commands before they time out.
  void _updateRefresh() {
    final running = toys.any((t) => t.levels.any((l) => l > 0));
    if (!running) {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    } else {
      _refreshTimer ??= Timer.periodic(refreshEvery, (_) {
        for (final t in toys) {
          if (t.levels.any((l) => l > 0)) _dirty.add(t.id);
        }
        _flush();
      });
    }
  }

  // ---- socket events ----

  static Map<String, dynamic>? _asMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String && data.isNotEmpty) {
      try {
        final v = jsonDecode(data);
        if (v is Map<String, dynamic>) return v;
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  void _onEvent(SioEvent e) {
    final data = _asMap(e.data);
    if (data == null) return;
    switch (e.name) {
      case LovenseCloud.qrReply:
        final d = _asMap(data['data']);
        if (data['code'] != null && data['code'] != 0) {
          error = 'QR code: ${data['message'] ?? 'failed'}';
        } else if (d != null && (_qrAck == null || d['ackId'] == null || d['ackId'] == _qrAck)) {
          qrUrl = d['qrcodeUrl'] as String?;
          qrCode = d['qrcode'] as String?;
        }
      case LovenseCloud.deviceInfo:
        _updateToys(data);
      case LovenseCloud.appOnline:
        final d = _asMap(data['data']) ?? data;
        final v = d['online'] ?? d['status'];
        partnerOnline = v == true || v == 1 || v == '1';
      case LovenseCloud.appStatus:
        final d = _asMap(data['data']) ?? data;
        final v = d['status'];
        if (v == 1 || v == '1' || v == true) {
          if (state == RemoteState.waitingForScan) state = RemoteState.linked;
        }
    }
    _notify();
  }

  void _updateToys(Map<String, dynamic> info) {
    final d = info.containsKey('toyList') || info.containsKey('toys') ? info : (_asMap(info['data']) ?? info);
    if (d['online'] is bool) partnerOnline = d['online'] as bool;
    final raw = d['toyList'] ?? d['toys'];
    final list = <Map<String, dynamic>>[
      if (raw is List) ...raw.whereType<Map<String, dynamic>>(),
      if (raw is Map) ...raw.values.whereType<Map<String, dynamic>>(),
    ];
    final next = <RemoteToy>[];
    for (final m in list) {
      final id = '${m['id'] ?? ''}';
      if (id.isEmpty) continue;
      final name = '${m['name'] ?? m['toyType'] ?? 'Toy'}';
      final old = _toy(id);
      final connected = m['connected'] == true || m['status'] == 1 || m['status'] == '1';
      final battery = (m['battery'] as num?)?.toInt();
      if (old != null) {
        old
          ..connected = connected
          ..battery = battery ?? old.battery;
        next.add(old);
      } else {
        next.add(
          RemoteToy(
            id: id,
            name: name,
            nickname: m['nickname'] as String? ?? m['nickName'] as String?,
            model: modelForRemoteToy(toyType: m['toyType'] as String?, name: name),
            battery: battery,
            connected: connected,
          ),
        );
      }
    }
    toys
      ..clear()
      ..addAll(next);
    if (toys.isNotEmpty && (state == RemoteState.waitingForScan || state == RemoteState.connecting)) {
      state = RemoteState.linked;
    }
  }

  void _onClosed(String reason) {
    if (_disposed) return;
    final wasActive = state == RemoteState.linked || state == RemoteState.waitingForScan;
    _teardown();
    if (wasActive) {
      reconnecting = true;
      _reconnectsLeft = reconnectAttempts;
      error = 'Connection lost ($reason)';
      _scheduleReconnect();
    }
    _notify();
  }

  void _scheduleReconnect() {
    _reconnectsLeft--;
    state = RemoteState.connecting;
    _notify();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(reconnectDelay, () {
      state = RemoteState.idle;
      connect();
    });
  }

  void _teardown() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _dirty.clear();
    _eventSub?.cancel();
    _eventSub = null;
    final c = _client;
    _client = null;
    c?.close();
    for (final t in toys) {
      t.levels = List.filled(t.levels.length, 0);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _teardown();
    super.dispose();
  }
}
