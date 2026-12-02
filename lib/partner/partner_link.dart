import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/toy_connection.dart';
import '../ble/toy_manager.dart';
import '../patterns/pattern.dart';
import '../patterns/pattern_transport.dart';
import '../protocol/lovense_protocol.dart';
import '../remote/remote_target.dart';
import '../remote/socket_io_v2.dart' show TextSocket, TextSocketConnector, connectWebSocket;
import 'pattern_transfer.dart';

/// Pulse Remote to Pulse Remote over your own relay (see `server/`).
///
/// One phone **shares** its Bluetooth toys and gets a pairing code; the other
/// **controls** them after entering that code. Messages inside the relay's
/// `{"t":"msg","d":…}` envelope:
///   host → controller: {"k":"toys","paused":bool,"caps":["pattern"],"pat":play number|null,
///                       "toys":[{id,name,type,labels,battery,pct}]}
///   controller → host: {"k":"set","toy":id,"pct":[…]}, {"k":"stop"}, {"k":"hb"}
/// Patterns (when the host lists the "pattern" cap) are sent whole and played
/// on the host's phone, so they stay smooth over a slow link:
///   {"k":"pat","id":id,"i":n,"n":count,"z":chunk}  (see [PatternTransfer])
///   {"k":"play","id":id,"pos":frame,"n":play number,"speed":x,"loop":bool,"paused":bool}
///   {"k":"pctl","pos"?:frame,"paused"?:bool,"speed"?:x,"loop"?:bool}, {"k":"pstop"}
/// The host echoes the play number in "pat" while it plays, so the controller
/// can tell when the host stopped it there.
enum PartnerRole { none, host, controller }

enum PartnerState {
  idle,
  connecting,

  /// Connected to the relay, waiting for the other phone.
  waiting,

  /// Both phones are on the link.
  connected,
  error,
}

/// One of the partner's toys, as their phone describes it.
class PartnerToy {
  PartnerToy({required this.id, required this.name, required this.model, required this.labels, this.battery})
    : percents = List.filled(model.outputs.length, 0);

  final String id;
  final String name;
  final ToyModel model;
  final List<String> labels;
  int? battery;
  List<int> percents;

  String label(int i) => i < labels.length ? labels[i] : model.motorLabel(i);
}

class PartnerLink extends ChangeNotifier implements RemoteTarget {
  PartnerLink(this.manager, {TextSocketConnector? connector}) : _connector = connector ?? connectWebSocket {
    manager.addListener(_onManagerChanged);
  }

  final ToyManager manager;
  final TextSocketConnector _connector;

  static const _relayKey = 'partner_relay_url';
  static const _followKey = 'partner_follow_controls';

  /// Relay address to start with. Empty unless the build sets one with
  /// `--dart-define=PULSE_RELAY_URL=wss://…/ws`; changeable in the app.
  static const defaultRelayUrl = String.fromEnvironment('PULSE_RELAY_URL');

  /// Controller: gap between level updates; heartbeat while connected.
  static const sendGap = Duration(milliseconds: 100);
  static const heartbeat = Duration(seconds: 2);

  /// Host: stop toys the partner set if nothing is heard for this long.
  static const silenceLimit = Duration(seconds: 6);
  static const reconnectDelay = Duration(seconds: 3);
  static const reconnectAttempts = 40; // about two minutes

  String relayUrl = '';
  PartnerRole role = PartnerRole.none;
  PartnerState state = PartnerState.idle;
  String? error;

  /// Pairing code: the host's own, or the one the controller entered.
  String? code;
  bool partnerOnline = false;
  bool reconnecting = false;

  // Host side.
  bool paused = false;
  final Set<String> _driven = {};
  final PatternInbox _inbox = PatternInbox();

  /// The pattern the partner is playing on this phone's toys, if any.
  Pattern? get partnerPattern {
    final p = _partnerPattern;
    return p != null && identical(manager.player.current, p) ? p : null;
  }

  Pattern? _partnerPattern;
  int? _partnerPlayNo;

  /// This phone's own speed and loop, put back when the partner's pattern ends.
  (double, bool)? _ownSettings;

  /// Watchdog ticks (one a second) since the partner was last heard.
  int _silentTicks = 0;
  Timer? _watchdog;
  Timer? _toysTimer;
  String? _lastToysJson;
  String? _hostKey;

  // Controller side.
  /// Whether the partner's app can take whole patterns (newer versions).
  bool partnerPlaysPatterns = false;

  /// Plays patterns on the partner's toys only (the Partner screen's player).
  late final PartnerPatternTransport partnerPlayer = PartnerPatternTransport._(this);

  /// What started the pattern now playing on the partner's toys.
  _SentBy _sentBy = _SentBy.none;
  Pattern? _managerPattern;
  int? _sentNo;
  int _playCounter = 0;
  bool _hostConfirmed = false;

  /// Pattern ids the partner's phone already has.
  final Set<String> _partnerHas = {};

  // Controller side, toys.
  final List<PartnerToy> toys = [];
  @override
  bool followControls = true;
  bool partnerPaused = false;
  final Set<String> _dirty = {};
  Timer? _flushTimer;
  Timer? _hbTimer;

  TextSocket? _socket;
  StreamSubscription<String>? _sub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  int _reconnectsLeft = 0;
  bool _disposed = false;

  bool get hasRelay => relayUrl.isNotEmpty;

  bool _hasSavedRelay = false;
  String _cloudRelay = '';

  /// The default relay: Firebase Remote Config's when set, else the build's.
  String get _defaultRelay => _cloudRelay.isNotEmpty ? _cloudRelay : defaultRelayUrl;

  /// Whether there's a default relay (Firebase or built in).
  bool get hasDefaultRelay => _defaultRelay.isNotEmpty;

  /// True when the address in use was entered in the app.
  bool get hasSavedRelay => _hasSavedRelay;

  /// Takes the relay address from Firebase Remote Config. One entered in the
  /// app still wins; an empty or malformed value falls back to the build's.
  void applyCloudRelay(String url) {
    final u = url.trim();
    final uri = Uri.tryParse(u);
    final ok = uri != null && (uri.scheme == 'wss' || uri.scheme == 'ws') && uri.host.isNotEmpty;
    final next = ok ? u : '';
    if (next == _cloudRelay) return;
    _cloudRelay = next;
    if (!_hasSavedRelay) {
      relayUrl = _defaultRelay;
      _notify();
    }
  }

  /// Forgets the address entered in the app and goes back to the default.
  Future<void> resetRelayUrl() async {
    _hasSavedRelay = false;
    relayUrl = _defaultRelay;
    (await SharedPreferences.getInstance()).remove(_relayKey);
    _notify();
  }

  bool get active => role != PartnerRole.none;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_relayKey);
      _hasSavedRelay = saved != null && saved.isNotEmpty;
      relayUrl = _hasSavedRelay ? saved! : _defaultRelay;
      followControls = prefs.getBool(_followKey) ?? true;
    } catch (e) {
      debugPrint('partner settings not loaded: $e');
    }
    _notify();
  }

  /// Saves the relay address, e.g. `wss://relay.example.com/ws`.
  /// Returns an error message when it isn't a usable address.
  Future<String?> setRelayUrl(String raw) async {
    final url = raw.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'wss' || uri.scheme == 'ws') || uri.host.isEmpty) {
      return 'Use an address like wss://relay.example.com/ws';
    }
    relayUrl = url;
    _hasSavedRelay = true;
    (await SharedPreferences.getInstance()).setString(_relayKey, url);
    _notify();
    return null;
  }

  Future<void> setFollowControls(bool v) async {
    followControls = v;
    if (!v && _sentBy == _SentBy.manager) {
      _sendData({'k': 'pstop'});
      _clearSent();
    }
    _notify();
    (await SharedPreferences.getInstance()).setBool(_followKey, v);
  }

  // ---------------------------------------------------------------- session

  /// Shares this phone's toys and gets a pairing code.
  Future<void> startSharing() => _start(PartnerRole.host);

  /// Controls the partner's toys with their pairing [pairingCode].
  Future<void> joinPartner(String pairingCode) {
    code = pairingCode.trim().toUpperCase();
    return _start(PartnerRole.controller);
  }

  Future<void> _start(PartnerRole r) async {
    if (!hasRelay || state == PartnerState.connecting) return;
    if (role != r) _resetSession();
    role = r;
    _reconnectsLeft = reconnectAttempts;
    await _connect();
  }

  Future<void> _connect() async {
    state = PartnerState.connecting;
    error = null;
    _notify();
    try {
      final socket = await _connector(Uri.parse(relayUrl)).timeout(const Duration(seconds: 15));
      if (_disposed || role == PartnerRole.none) {
        await socket.close();
        return;
      }
      _socket = socket;
      _sub = socket.messages.listen(_onFrame, onDone: _onDrop, onError: (Object _) => _onDrop());
      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) => _send({'t': 'ping'}));
      if (role == PartnerRole.host) {
        _send({'t': 'host', 'code': ?(_hostKey == null ? null : code), 'key': ?_hostKey});
      } else {
        _send({'t': 'join', 'code': code});
      }
    } catch (e) {
      _closeSocket();
      if (_reconnectsLeft > 0 && reconnecting) {
        _scheduleReconnect();
      } else {
        _fail('Could not reach the relay: $e');
      }
    }
  }

  /// Ends sharing or controlling. Toys the partner was driving stop.
  Future<void> stop() async {
    if (role == PartnerRole.controller) {
      _zeroControllerToys();
      _send({
        't': 'msg',
        'd': {'k': 'stop'},
      });
    }
    _stopDriven();
    _resetSession();
    role = PartnerRole.none;
    state = PartnerState.idle;
    _notify();
  }

  void _resetSession() {
    _reconnectTimer?.cancel();
    reconnecting = false;
    _closeSocket();
    _watchdog?.cancel();
    _watchdog = null;
    _toysTimer?.cancel();
    _toysTimer = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _hbTimer?.cancel();
    _hbTimer = null;
    _dirty.clear();
    _driven.clear();
    _inbox.clear();
    _partnerPattern = null;
    _partnerPlayNo = null;
    _partnerHas.clear();
    partnerPlaysPatterns = false;
    partnerPlayer.halt();
    _clearSent();
    _restoreOwnSettings();
    _lastToysJson = null;
    _hostKey = null;
    toys.clear();
    partnerOnline = false;
    partnerPaused = false;
    paused = false;
    if (role == PartnerRole.host) code = null;
  }

  void _closeSocket() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _sub?.cancel();
    _sub = null;
    final s = _socket;
    _socket = null;
    if (s != null) unawaited(s.close());
  }

  void _fail(String message) {
    _resetSession();
    role = PartnerRole.none;
    state = PartnerState.error;
    error = message;
    _notify();
  }

  void _onDrop() {
    if (_socket == null) return; // already closed on purpose
    _closeSocket();
    // Safety first: the host stops anything the partner was driving.
    _stopDriven();
    partnerOnline = false;
    if (role == PartnerRole.none || _disposed) return;
    reconnecting = true;
    _reconnectsLeft = reconnectAttempts;
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_reconnectsLeft-- <= 0) {
      _fail('Lost the relay connection.');
      return;
    }
    state = PartnerState.connecting;
    _notify();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(reconnectDelay, _connect);
  }

  void _send(Map<String, Object?> m) => _socket?.send(jsonEncode(m));

  void _sendData(Map<String, Object?> d) => _send({'t': 'msg', 'd': d});

  void _onFrame(String text) {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'room':
        code = m['code'] as String?;
        _hostKey = m['key'] as String?;
        _onLinked();
      case 'joined':
        _onLinked();
      case 'peer':
        partnerOnline = m['online'] == true;
        if (partnerOnline) {
          state = PartnerState.connected;
          if (role == PartnerRole.host) {
            _lastToysJson = null;
            _sendToys();
          } else {
            _partnerHas.clear(); // their phone may have restarted
            _resumeSent();
          }
        } else {
          state = PartnerState.waiting;
          _stopDriven();
        }
      case 'msg':
        final d = m['d'];
        if (d is Map<String, dynamic>) role == PartnerRole.host ? _hostReceive(d) : _controllerReceive(d);
      case 'error':
        final msg = '${m['msg'] ?? 'relay error'}';
        if (state == PartnerState.connecting || msg == 'the host left') {
          _fail(_friendlyError(msg));
          return;
        }
        error = msg;
    }
    _notify();
  }

  static String _friendlyError(String msg) => switch (msg) {
    'no such code' => 'That code isn\'t active. Check it, or ask your partner to share again.',
    'cannot resume that room' => 'The old code expired. Start sharing again for a new code.',
    'the host left' => 'Your partner stopped sharing.',
    _ => msg,
  };

  void _onLinked() {
    reconnecting = false;
    _reconnectsLeft = reconnectAttempts;
    state = partnerOnline ? PartnerState.connected : PartnerState.waiting;
    if (role == PartnerRole.host) {
      _silentTicks = 0;
      _watchdog ??= Timer.periodic(const Duration(seconds: 1), (_) => _checkSilence());
    } else {
      _hbTimer ??= Timer.periodic(heartbeat, (_) => _sendData({'k': 'hb'}));
    }
  }

  // ------------------------------------------------------------------- host

  static String _shortId(ToyConnection t) => t.id.hashCode.toUnsigned(32).toRadixString(36);

  ToyConnection? _hostToy(String id) => manager.readyToys.where((t) => _shortId(t) == id).firstOrNull;

  void _hostReceive(Map<String, dynamic> d) {
    _silentTicks = 0;
    switch (d['k']) {
      case 'set':
        if (paused) return;
        final toy = _hostToy('${d['toy']}');
        final pct = d['pct'];
        if (toy == null || pct is! List) return;
        // The partner takes over from anything playing here.
        if (manager.player.current != null) {
          manager.player.stop(silent: true);
          manager.history.clear();
        }
        toy.stopModulation();
        for (var i = 0; i < pct.length && i < toy.levels.length; i++) {
          final v = pct[i];
          if (v is num) toy.setOutput(i, v.clamp(0, 100) / 100);
        }
        _driven.add(toy.id);
        _partnerPattern = null;
        _partnerPlayNo = null;
      case 'stop':
        _stopDriven();
      case 'pat':
        final id = d['id'], i = d['i'], n = d['n'], z = d['z'];
        if (id is String && i is int && n is int && z is String) _inbox.add(id, i, n, z);
      case 'play':
        final id = d['id'];
        final p = id is String ? _inbox[id] : null;
        if (paused || p == null) return;
        final pos = d['pos'];
        // The partner takes over from anything playing or set here.
        for (final t in manager.readyToys) {
          t.stopModulation();
        }
        _ownSettings ??= (manager.player.speed, manager.player.loop);
        manager.player.loop = d['loop'] != false;
        final speed = d['speed'];
        manager.player.setSpeed(speed is num ? speed.toDouble() : 1);
        _partnerPattern = p;
        _partnerPlayNo = d['n'] is int ? d['n'] as int : 0;
        manager.playPattern(p, position: pos is int ? pos : 0);
        if (d['paused'] == true) manager.pausePattern();
      case 'pctl':
        if (partnerPattern == null) return;
        final speed = d['speed'], loop = d['loop'], pos = d['pos'], pause = d['paused'];
        if (speed is num) manager.setPatternSpeed(speed.toDouble());
        if (loop is bool) manager.setPatternLoop(loop);
        if (pos is int) manager.seekPatternTo(pos);
        if (pause == true) manager.pausePattern();
        if (pause == false) manager.resumePattern();
      case 'pstop':
        _stopPartnerPattern();
    }
  }

  /// Stops the pattern the partner started here, if it's still playing.
  void _stopPartnerPattern() {
    if (partnerPattern != null) manager.stopPattern();
    _partnerPattern = null;
    _partnerPlayNo = null;
    _restoreOwnSettings();
  }

  void _restoreOwnSettings() {
    final own = _ownSettings;
    if (own == null) return;
    _ownSettings = null;
    manager.player.setSpeed(own.$1);
    manager.player.loop = own.$2;
  }

  void _checkSilence() {
    _silentTicks++;
    if ((_driven.isNotEmpty || partnerPattern != null) && _silentTicks > silenceLimit.inSeconds) _stopDriven();
  }

  /// Stops toys the partner was driving, and their pattern.
  void _stopDriven() {
    _stopPartnerPattern();
    if (_driven.isEmpty) return;
    for (final t in manager.toys) {
      if (_driven.contains(t.id) && t.status == ToyStatus.ready) t.stop();
    }
    _driven.clear();
  }

  /// Stops the partner's control for now (toys stop, commands are ignored).
  void setPaused(bool value) {
    paused = value;
    if (value) _stopDriven();
    _lastToysJson = null;
    _sendToys();
    _notify();
  }

  void _onManagerChanged() {
    if (role != PartnerRole.host || !partnerOnline) return;
    _toysTimer ??= Timer(const Duration(milliseconds: 500), () {
      _toysTimer = null;
      _sendToys();
    });
  }

  void _sendToys() {
    if (role != PartnerRole.host || _socket == null) return;
    // Their pattern ended here on its own (looping off): back to our settings.
    if (_partnerPattern != null && partnerPattern == null) {
      _partnerPattern = null;
      _partnerPlayNo = null;
      _restoreOwnSettings();
    }
    final payload = {
      'k': 'toys',
      'paused': paused,
      'caps': const ['pattern'],
      'pat': partnerPattern == null ? null : _partnerPlayNo,
      'toys': [
        for (final t in manager.readyToys)
          {
            'id': _shortId(t),
            'name': t.displayName,
            'type': t.info?.catalogKey,
            'labels': [for (var i = 0; i < t.model.outputs.length; i++) t.motorLabel(i)],
            'battery': t.battery,
            'pct': t.percents,
          },
      ],
    };
    final json = jsonEncode(payload);
    if (json == _lastToysJson) return;
    _lastToysJson = json;
    _sendData(payload);
  }

  // ------------------------------------------------------------- controller

  void _controllerReceive(Map<String, dynamic> d) {
    if (d['k'] != 'toys') return;
    partnerPaused = d['paused'] == true;
    partnerPlaysPatterns = d['caps'] is List && (d['caps'] as List).contains('pattern');
    // Their phone says what it's playing; notice if they stopped ours there.
    if (_sentNo != null) {
      if (d['pat'] == _sentNo) {
        _hostConfirmed = true;
      } else if (_hostConfirmed) {
        _forgetSent();
      }
    }
    final list = d['toys'];
    if (list is! List) return;
    final next = <PartnerToy>[];
    for (final raw in list.whereType<Map<String, dynamic>>()) {
      final id = '${raw['id']}';
      final model = toyCatalog['${raw['type']}'] ?? ToyModel.generic;
      final old = toys.where((t) => t.id == id).firstOrNull;
      final toy =
          old ??
          PartnerToy(
            id: id,
            name: '${raw['name'] ?? 'Toy'}',
            model: model,
            labels: [for (final l in (raw['labels'] as List? ?? const [])) '$l'],
          );
      toy.battery = (raw['battery'] as num?)?.toInt();
      // Take their levels unless we have a change of our own on the way.
      final pct = raw['pct'];
      if (pct is List && !_dirty.contains(id) && _flushTimer == null) {
        toy.percents = [for (var i = 0; i < model.outputs.length; i++) i < pct.length ? (pct[i] as num).toInt() : 0];
      }
      next.add(toy);
    }
    toys
      ..clear()
      ..addAll(next);
  }

  PartnerToy? _partnerToy(String id) => toys.where((t) => t.id == id).firstOrNull;

  /// Whether patterns can be sent to the partner right now.
  bool get canSendPatterns => canControl && partnerPlaysPatterns;

  /// The pattern playing on the partner's toys, started from here.
  Pattern? get sentPattern => switch (_sentBy) {
    _SentBy.picker => partnerPlayer.pattern,
    _SentBy.manager => _managerPattern,
    _SentBy.none => null,
  };

  /// Frame the partner's phone is on.
  int get sentPosition => _sentBy == _SentBy.manager ? manager.player.position : partnerPlayer.position;

  /// Plays [p] on the partner's toys only (not on this phone's).
  /// Returns false if their app can't take patterns or isn't ready.
  bool playOnPartner(Pattern p, {int position = 0}) => partnerPlayer.play(p, position: position);

  /// Jumps the partner's pattern to frame [position].
  void seekOnPartner(int position) =>
      _sentBy == _SentBy.manager ? manager.seekPatternTo(position) : partnerPlayer.seekTo(position);

  /// Stops the pattern playing on the partner's toys. If it came from the
  /// Patterns tab, that stops here too.
  void stopOnPartner() => _sentBy == _SentBy.manager ? manager.stopPattern() : partnerPlayer.stop();

  bool _sendPattern(Pattern p, int position, {double speed = 1, bool loop = true, bool paused = false}) {
    if (role != PartnerRole.controller || !canSendPatterns || p.frames.isEmpty) return false;
    final packed = PatternTransfer.encode(p);
    if (packed.chunks.length > PatternTransfer.maxChunks) return false;
    if (!_partnerHas.contains(packed.id)) {
      for (var i = 0; i < packed.chunks.length; i++) {
        _sendData({'k': 'pat', 'id': packed.id, 'i': i, 'n': packed.chunks.length, 'z': packed.chunks[i]});
      }
      _partnerHas.add(packed.id);
    }
    final no = ++_playCounter;
    _sendData({
      'k': 'play',
      'id': packed.id,
      'pos': position.clamp(0, p.frames.length - 1),
      'n': no,
      'speed': speed,
      'loop': loop,
      'paused': paused,
    });
    // Their levels now come from the pattern, not our sliders.
    _dirty.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
    _sentNo = no;
    _hostConfirmed = false;
    return true;
  }

  void _sendControl({int? position, bool? paused, double? speed, bool? loop}) =>
      _sendData({'k': 'pctl', 'pos': ?position, 'paused': ?paused, 'speed': ?speed, 'loop': ?loop});

  /// Their phone stops our pattern when the link drops; start it again
  /// where it is now.
  void _resumeSent() {
    switch (_sentBy) {
      case _SentBy.none:
        return;
      case _SentBy.picker:
        final pl = partnerPlayer.player;
        final p = pl.current;
        if (p == null || !_sendPattern(p, pl.position, speed: pl.speed, loop: pl.loop, paused: pl.isPaused)) {
          _forgetSent();
        }
      case _SentBy.manager:
        final pl = manager.player;
        final p = _managerPattern;
        if (p == null ||
            !identical(pl.current, p) ||
            !_sendPattern(p, pl.position, speed: pl.speed, loop: pl.loop, paused: pl.isPaused)) {
          _forgetSent();
        }
    }
  }

  /// Their phone stopped it (or a slider took over): stop showing it here.
  void _forgetSent() {
    if (_sentBy == _SentBy.picker) partnerPlayer.halt();
    _clearSent();
    _notify();
  }

  void _clearSent() {
    _sentBy = _SentBy.none;
    _managerPattern = null;
    _sentNo = null;
    _hostConfirmed = false;
  }

  /// Sets motor [index] of the partner's toy [toyId] to [percent].
  void setPercent(String toyId, int index, int percent) {
    final t = _partnerToy(toyId);
    if (t == null || index >= t.percents.length) return;
    // Their phone stops the pattern when a slider moves.
    if (sentPattern != null) _forgetSent();
    _setPercents(t, List.of(t.percents)..[index] = percent.clamp(0, 100));
  }

  void _setPercents(PartnerToy t, List<int> next) {
    if (listEquals(next, t.percents)) return;
    t.percents = next;
    _dirty.add(t.id);
    _notify();
    _flushTimer ??= Timer(sendGap, _flush);
  }

  void _flush() {
    _flushTimer = null;
    for (final id in _dirty) {
      final t = _partnerToy(id);
      if (t != null) _sendData({'k': 'set', 'toy': id, 'pct': t.percents});
    }
    _dirty.clear();
  }

  void _zeroControllerToys() {
    for (final t in toys) {
      t.percents = List.filled(t.percents.length, 0);
    }
    _dirty.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  // ------------------------------------------------------------ RemoteTarget

  @override
  bool get canControl =>
      role == PartnerRole.controller && state == PartnerState.connected && toys.isNotEmpty && !partnerPaused;

  @override
  bool startPattern(Pattern pattern, int position, {double speed = 1, bool loop = true}) {
    if (!followControls) return false;
    // The Patterns tab takes over from the Partner screen's player.
    if (_sentBy == _SentBy.picker) partnerPlayer.halt();
    if (!_sendPattern(pattern, position, speed: speed, loop: loop)) {
      _clearSent();
      return false;
    }
    _sentBy = _SentBy.manager;
    _managerPattern = pattern;
    _notify();
    return true;
  }

  @override
  void controlPattern({int? position, bool? paused, double? speed, bool? loop}) {
    if (_sentBy == _SentBy.manager) _sendControl(position: position, paused: paused, speed: speed, loop: loop);
  }

  @override
  void endPattern() {
    if (_sentBy != _SentBy.manager) return;
    _sendData({'k': 'pstop'});
    _clearSent();
    _notify();
  }

  @override
  void drive(double fraction) {
    if (role != PartnerRole.controller || !followControls) return;
    if (sentPattern != null) _forgetSent();
    final pct = (fraction.clamp(0.0, 1.0) * 100).round();
    for (final t in toys) {
      _setPercents(t, List.filled(t.percents.length, pct));
    }
  }

  @override
  void applyFrame(Map<String, int> frame) {
    if (role != PartnerRole.controller || !followControls) return;
    for (final t in toys) {
      final levels = frame.isEmpty ? List.filled(t.percents.length, 0) : mapPatternFrame(t.model, frame);
      _setPercents(t, [for (var i = 0; i < levels.length; i++) (levels[i] * 100 / t.model.outputs[i].max).round()]);
    }
  }

  @override
  void stopAll() {
    if (role == PartnerRole.controller) {
      if (sentPattern != null) _forgetSent();
      _zeroControllerToys();
      _sendData({'k': 'stop'});
      _notify();
    } else if (role == PartnerRole.host) {
      _driven.clear();
    }
  }

  @override
  bool get usesNetwork => true;

  @override
  String? get backgroundStatus => switch ((role, state)) {
    (PartnerRole.none, _) || (_, PartnerState.idle) || (_, PartnerState.error) => null,
    (_, PartnerState.connecting) => 'partner link reconnecting',
    (PartnerRole.host, PartnerState.connected) => paused ? 'sharing paused' : 'partner in control',
    (PartnerRole.host, _) => 'sharing, waiting for partner',
    (PartnerRole.controller, PartnerState.connected) => 'controlling partner',
    (PartnerRole.controller, _) => 'waiting for partner',
  };

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    partnerPlayer.dispose();
    manager.removeListener(_onManagerChanged);
    _stopDriven();
    _resetSession();
    super.dispose();
  }
}

enum _SentBy { none, picker, manager }

/// The Partner screen's player: plays on the partner's toys only. It runs a
/// silent copy here for the position and graph; the partner's phone plays
/// the real thing.
class PartnerPatternTransport extends OwnPatternTransport {
  PartnerPatternTransport._(this._link) : super(label: 'Your partner\'s toys');
  final PartnerLink _link;

  @override
  bool get canPlay => _link.canSendPatterns;

  @override
  bool onStarted(Pattern p, int position) {
    final link = _link;
    if (link._sentBy == _SentBy.manager) link._clearSent(); // the new one replaces it there
    if (!link._sendPattern(p, position, speed: player.speed, loop: player.loop)) return false;
    link._sentBy = _SentBy.picker;
    link._notify();
    return true;
  }

  @override
  void onControl({int? position, bool? paused, double? speed, bool? loop}) {
    if (_link._sentBy == _SentBy.picker) {
      _link._sendControl(position: position, paused: paused, speed: speed, loop: loop);
    }
  }

  @override
  void onStopped() {
    if (_link._sentBy != _SentBy.picker) return;
    _link._sendData({'k': 'pstop'});
    _link._clearSent();
    _link._notify();
  }
}
