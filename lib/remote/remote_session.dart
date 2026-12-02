import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../patterns/pattern.dart';
import '../patterns/pattern_transport.dart';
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
  RemoteSession({
    JsonPoster? poster,
    TextSocketConnector? connector,
    FlutterSecureStorage? secureStorage,
    String builtInToken = defaultDeveloperToken,
    String builtInWebsiteName = defaultWebsiteName,
  }) : _post = poster ?? postJson,
       _connector = connector ?? connectWebSocket,
       _secure = secureStorage ?? const FlutterSecureStorage(),
       _buildToken = builtInToken.trim(),
       _buildWebsiteName = builtInWebsiteName.trim();

  /// Developer token and Website Name built into this app, if any. Set them
  /// at build time (kept out of the source):
  ///   --dart-define=LOVENSE_DEVELOPER_TOKEN=… --dart-define=LOVENSE_WEBSITE_NAME=…
  /// or in a --dart-define-from-file JSON. Ones saved in the app win.
  static const defaultDeveloperToken = String.fromEnvironment('LOVENSE_DEVELOPER_TOKEN');
  static const defaultWebsiteName = String.fromEnvironment('LOVENSE_WEBSITE_NAME');

  final String _buildToken;
  final String _buildWebsiteName;
  String _cloudToken = '';
  String _cloudWebsiteName = '';

  /// Defaults: Firebase Remote Config's when set, else the build's.
  String get _builtInToken => _cloudToken.isNotEmpty ? _cloudToken : _buildToken;
  String get _builtInWebsiteName => _cloudWebsiteName.isNotEmpty ? _cloudWebsiteName : _buildWebsiteName;

  /// Where the default token comes from: 'Firebase', 'build' or null.
  String? get defaultSource => _cloudToken.isNotEmpty || _cloudWebsiteName.isNotEmpty
      ? 'Firebase'
      : _buildToken.isNotEmpty || _buildWebsiteName.isNotEmpty
      ? 'build'
      : null;

  /// Takes the token and Website Name from Firebase Remote Config. Settings
  /// saved in the app still win; empty values fall back to the build's.
  void applyCloudDefaults({required String token, required String websiteName}) {
    final t = token.trim(), w = websiteName.trim();
    if (t == _cloudToken && w == _cloudWebsiteName) return;
    _cloudToken = t;
    _cloudWebsiteName = w;
    if (!hasSavedWebsiteName) platform = _builtInWebsiteName.isEmpty ? null : _builtInWebsiteName;
    if (state == RemoteState.notSetUp && isSetUp) state = RemoteState.idle;
    if (state == RemoteState.idle && !isSetUp) state = RemoteState.notSetUp;
    _notify();
  }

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

  /// A token saved in the app (rather than the built-in one).
  bool hasSavedToken = false;

  /// A Website Name saved in the app (rather than the built-in one).
  bool hasSavedWebsiteName = false;

  /// Whether there's a token to use: saved, or built in.
  bool get hasToken => hasSavedToken || _builtInToken.isNotEmpty;

  bool get hasBuiltInSettings => _builtInToken.isNotEmpty || _builtInWebsiteName.isNotEmpty;

  /// True when the built-in token is the one in use.
  bool get usingBuiltInToken => !hasSavedToken && _builtInToken.isNotEmpty;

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

  /// Plays patterns on the remote toys only (the Remote play screen's player).
  late final OwnPatternTransport patternPlayer = _RemotePatternTransport(this);

  void _playerFrame(Map<String, int> frame) {
    for (final t in toys) {
      _setLevels(t, frame.isEmpty ? List.filled(t.levels.length, 0) : mapPatternFrame(t.model, frame));
    }
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_platformKey);
      hasSavedWebsiteName = saved?.isNotEmpty ?? false;
      platform = hasSavedWebsiteName ? saved : (_builtInWebsiteName.isEmpty ? null : _builtInWebsiteName);
      followControls = prefs.getBool(_followKey) ?? true;
      _uid = prefs.getString(_uidKey);
      if (_uid == null) {
        final r = Random.secure();
        _uid = 'pulse-${List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join()}';
        await prefs.setString(_uidKey, _uid!);
      }
      hasSavedToken = (await _secure.read(key: _tokenKey))?.isNotEmpty ?? false;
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
    hasSavedWebsiteName = platform!.isNotEmpty && platform != _builtInWebsiteName;
    if (hasSavedWebsiteName) {
      await prefs.setString(_platformKey, platform!);
    } else {
      await prefs.remove(_platformKey);
    }
    final token = developerToken?.trim();
    if (token != null && token.isNotEmpty) {
      await _secure.write(key: _tokenKey, value: token);
      hasSavedToken = true;
    }
    if (state == RemoteState.notSetUp && isSetUp) state = RemoteState.idle;
    _notify();
  }

  /// Deletes the saved token and Website Name, and disconnects. Built-in
  /// ones (if this build has them) are used again.
  Future<void> forgetSettings() async {
    await disconnect();
    await _secure.delete(key: _tokenKey);
    (await SharedPreferences.getInstance()).remove(_platformKey);
    hasSavedToken = false;
    hasSavedWebsiteName = false;
    platform = _builtInWebsiteName.isEmpty ? null : _builtInWebsiteName;
    state = isSetUp ? RemoteState.idle : RemoteState.notSetUp;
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
      final saved = await _secure.read(key: _tokenKey);
      final devToken = saved != null && saved.isNotEmpty ? saved : _builtInToken;
      if (devToken.isEmpty) throw const LovenseCloudException('No developer token saved');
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
    patternPlayer.halt();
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
    patternPlayer.halt(); // a slider takes over from the pattern
    final next = List.of(t.levels)..[index] = (percent.clamp(0, 100) * t.model.outputs[index].max / 100).round();
    _setLevels(t, next);
  }

  /// Sets every motor of every remote toy to [fraction] (touch pad).
  @override
  void drive(double fraction) {
    if (!followControls) return;
    patternPlayer.halt();
    for (final t in toys) {
      _setLevels(t, [for (final o in t.model.outputs) (fraction.clamp(0.0, 1.0) * o.max).round()]);
    }
  }

  /// Applies a pattern frame to every remote toy; an empty frame stops them.
  @override
  void applyFrame(Map<String, int> frame) {
    // Its own player has the toys while it plays.
    if (!followControls || patternPlayer.pattern != null) return;
    for (final t in toys) {
      _setLevels(t, frame.isEmpty ? List.filled(t.levels.length, 0) : mapPatternFrame(t.model, frame));
    }
  }

  /// Stops every remote toy right away.
  @override
  bool startPattern(Pattern pattern, int position, {double speed = 1, bool loop = true}) => false; // Lovense remote play gets frames

  @override
  void controlPattern({int? position, bool? paused, double? speed, bool? loop}) {}

  @override
  void endPattern() {}

  @override
  void stopAll() {
    patternPlayer.halt();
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
    patternPlayer.dispose();
    _reconnectTimer?.cancel();
    _teardown();
    super.dispose();
  }
}

class _RemotePatternTransport extends OwnPatternTransport {
  _RemotePatternTransport(this._session) : super(label: 'Remote play toys', output: _session._playerFrame);
  final RemoteSession _session;

  @override
  bool get canPlay => _session.canControl;
}
