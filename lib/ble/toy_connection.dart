import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/lovense_protocol.dart';
import 'motor_modulation.dart';

enum ToyStatus { connecting, ready, disconnected, failed }

/// One connected toy: owns the GATT link, request/reply matching, battery
/// polling and rate-limited motor writes.
class ToyConnection extends ChangeNotifier {
  ToyConnection(this.ble, {required this.id, required this.advertisedName});

  final FlutterReactiveBle ble;

  /// Platform device id (the MAC address on Android).
  final String id;
  final String advertisedName;

  ToyStatus status = ToyStatus.connecting;
  String? error;
  DeviceTypeInfo? info;
  int? battery;

  /// True while a battery check is waiting for the toy's answer.
  bool batteryChecking = false;

  /// Levels the user asked for, one per output.
  List<int> levels = const [];

  ToyModel get model => info?.model ?? ToyModel.generic;
  String get displayName => info == null ? advertisedName : model.name;

  Characteristic? _tx;
  bool _txNoResponse = false;
  StreamSubscription<List<int>>? _rxSub;
  StreamSubscription<ConnectionStateUpdate>? _linkSub;
  final _rxBuffer = StringBuffer();
  final _pending = Queue<_PendingRequest>();

  /// Recent commands sent and replies received, newest last.
  final List<BleLogEntry> log = [];
  static const _logLimit = 300;

  /// Bumped on every new log line, so a log view can refresh.
  final logVersion = ValueNotifier<int>(0);

  void _addLog(bool sent, String text) {
    log.add(BleLogEntry(DateTime.now(), sent, text));
    if (log.length > _logLimit) log.removeRange(0, log.length - _logLimit);
    if (!_disposed) logVersion.value++;
  }

  Future<void> _writeChain = Future.value();
  Timer? _batteryTimer;
  Timer? _flushTimer;

  /// Manual control or a modulation mode (pulse, wave, ramp).
  MotorPatternMode mode = MotorPatternMode.manual;

  /// When true, every motor moves together.
  bool linked = false;

  /// Per-motor ceilings (0..100%) while a modulation mode runs.
  List<int> ceilings = const [];
  Timer? _modTimer;
  double _phase = 0;
  List<int>? _sentLevels;
  bool _disposed = false;

  static const _minWriteGap = Duration(milliseconds: 60);

  /// After an unexpected drop, retry every [reconnectInterval] for up to
  /// [reconnectWindow]. Motors restart at 0 after a reconnect.
  static const reconnectInterval = Duration(seconds: 3);
  static const reconnectWindow = Duration(minutes: 2);
  Timer? _reconnectTimer;
  int? _reconnectAttemptsLeft;
  bool _userClosed = false;

  /// True while the app is trying to get a dropped toy back.
  bool get reconnecting => _reconnectAttemptsLeft != null;

  /// Connects (or reconnects) to the toy. Called by the user, this also
  /// cancels any automatic retries in progress.
  Future<void> connect() {
    _userClosed = false;
    _endReconnect();
    return _connectOnce();
  }

  Future<void> _connectOnce() async {
    _reconnectTimer = null;
    status = ToyStatus.connecting;
    error = null;
    _notify();
    try {
      await _openLink();
      await _setupGatt();
      info = await _identify();
      levels = List.filled(model.outputs.length, 0);
      ceilings = List.filled(model.outputs.length, 0);
      _sentLevels = List.of(levels);
      status = ToyStatus.ready;
      _notify();
      unawaited(_loadMotorNames());
      unawaited(refreshBattery(attempts: 3));
      _batteryTimer?.cancel();
      _batteryTimer = Timer.periodic(const Duration(seconds: 60), (_) => refreshBattery());
      _endReconnect();
    } catch (e) {
      status = ToyStatus.failed;
      error = e.toString();
      await _closeLink();
      if (reconnecting) _scheduleReconnect();
      _notify();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _userClosed) return _endReconnect();
    if (_reconnectAttemptsLeft! <= 0) {
      _endReconnect();
      status = ToyStatus.disconnected;
      error = null;
      return;
    }
    _reconnectAttemptsLeft = _reconnectAttemptsLeft! - 1;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(reconnectInterval, _connectOnce);
  }

  void _endReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttemptsLeft = null;
  }

  /// Connects and completes once the link is up. The link stays open for as
  /// long as [_linkSub] is listened to.
  Future<void> _openLink() {
    final up = Completer<void>();
    _linkSub = ble
        .connectToDevice(id: id, connectionTimeout: const Duration(seconds: 15))
        .listen(
          (u) {
            switch (u.connectionState) {
              case DeviceConnectionState.connected:
                if (!up.isCompleted) up.complete();
              case DeviceConnectionState.disconnected:
                if (!up.isCompleted) {
                  up.completeError(u.failure?.message ?? 'Could not connect');
                } else {
                  _markDisconnected();
                }
              default:
                break;
            }
          },
          onError: (Object e) {
            if (!up.isCompleted) {
              up.completeError(e);
            } else {
              _markDisconnected();
            }
          },
        );
    return up.future.timeout(const Duration(seconds: 20));
  }

  Future<void> _closeLink() async {
    await _rxSub?.cancel();
    _rxSub = null;
    await _linkSub?.cancel(); // cancelling the connection stream disconnects
    _linkSub = null;
  }

  Future<void> _setupGatt() async {
    await ble.discoverAllServices(id);
    final services = await ble.getDiscoveredServices(id);
    final service = services.firstWhere(
      (s) => LovenseGatt.isLovenseService(uuidString(s.id)),
      orElse: () => throw StateError('No Lovense service on this device'),
    );
    final expected = LovenseGatt.endpointsFor(uuidString(service.id));
    Characteristic? byUuid(String? uuid) => service.characteristics.where((c) => uuidString(c.id) == uuid).firstOrNull;

    final tx =
        byUuid(expected?.$1) ??
        service.characteristics.firstWhere((c) => c.isWritableWithResponse || c.isWritableWithoutResponse);
    final rx = byUuid(expected?.$2) ?? service.characteristics.firstWhere((c) => c.isNotifiable);

    _tx = tx;
    _txNoResponse = tx.isWritableWithoutResponse;
    _rxSub = rx.subscribe().listen(_onRx, onError: (Object e) => debugPrint('rx error: $e'));
    // Give the CCCD write a moment before the first request.
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }

  void _onRx(List<int> data) {
    _rxBuffer.write(utf8.decode(data, allowMalformed: true));
    var text = _rxBuffer.toString();
    _rxBuffer.clear();
    int end;
    while ((end = text.indexOf(';')) >= 0) {
      final reply = text.substring(0, end + 1);
      text = text.substring(end + 1);
      _handleReply(reply);
    }
    _rxBuffer.write(text);
  }

  void _handleReply(String reply) {
    _addLog(false, reply);
    // Give the reply to the oldest request that expects this kind of reply.
    // Others (e.g. "OK;" after a motor command) are only logged, so they
    // can't be mistaken for a battery level or a device type.
    final match = _pending.where((p) => p.accepts(reply)).firstOrNull;
    if (match != null) {
      _pending.remove(match);
      match.completer.complete(reply);
    }
  }

  Future<void> _write(String command) {
    final tx = _tx;
    if (tx == null) return Future.value();
    _addLog(true, command);
    return _writeChain = _writeChain
        .then((_) => tx.write(ascii.encode(command), withResponse: !_txNoResponse))
        .catchError((Object e) => debugPrint('write $command failed: $e'));
  }

  /// Sends [command] and waits for the next reply.
  /// Sends [command] and waits for the first reply that [accepts] approves.
  Future<String?> _request(
    String command, {
    required bool Function(String reply) accepts,
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    final p = _PendingRequest(accepts);
    _pending.add(p);
    await _write(command);
    try {
      return await p.completer.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(p);
      return null;
    }
  }

  Future<DeviceTypeInfo> _identify() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final reply = await _request(CommandEncoder.deviceType, accepts: (r) => DeviceTypeInfo.parse(r) != null);
      final parsed = reply == null ? null : DeviceTypeInfo.parse(reply);
      if (parsed != null) return parsed;
    }
    return DeviceTypeInfo.fromAdvertisedName(advertisedName) ?? const DeviceTypeInfo('?', 0, null);
  }

  /// Asks the toy for its battery level, up to [attempts] times.
  Future<void> refreshBattery({int attempts = 1}) async {
    if (status != ToyStatus.ready || batteryChecking) return;
    batteryChecking = true;
    _notify();
    try {
      for (var i = 0; i < attempts && status == ToyStatus.ready; i++) {
        final reply = await _request(CommandEncoder.battery, accepts: (r) => parseBattery(r) != null);
        final level = reply == null ? null : parseBattery(reply);
        if (level != null) {
          battery = level;
          return;
        }
      }
    } finally {
      batteryChecking = false;
      _notify();
    }
  }

  /// Puts the toy in the ready state for [type] without Bluetooth, for tests.
  /// Writes are skipped because there is no TX characteristic.
  @visibleForTesting
  void debugMarkReady(DeviceTypeInfo type) {
    info = type;
    levels = List.filled(model.outputs.length, 0);
    ceilings = List.filled(model.outputs.length, 0);
    _sentLevels = List.of(levels);
    status = ToyStatus.ready;
  }

  /// Feeds raw text to the reply handler as if the toy sent it, for tests.
  @visibleForTesting
  void debugReceive(String text) => _onRx(utf8.encode(text));

  /// Simulates the link dropping on its own, for tests.
  @visibleForTesting
  void debugSimulateDrop() => _markDisconnected();

  /// Current level of each motor as 0..100%.
  List<int> get percents => [for (var i = 0; i < levels.length; i++) (levels[i] * 100 / model.outputs[i].max).round()];

  /// What the controls show: live levels in manual, ceilings while modulating.
  List<int> get displayPercents => mode == MotorPatternMode.manual ? percents : ceilings;

  bool get isMultiChannel => model.outputs.length > 1;

  /// Names you gave this toy's motors, by motor index.
  Map<int, String> motorNames = {};

  /// Motor being buzzed by [findMotor], if any.
  int? findingMotor;
  Timer? _findTimer;

  String get _namesKey => 'motor_names_$id';

  /// Your name for motor [index], or the catalog label.
  String motorLabel(int index) => motorNames[index] ?? model.motorLabel(index);

  Future<void> _loadMotorNames() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_namesKey);
      if (raw == null) return;
      motorNames = {
        for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries) int.parse(e.key): e.value as String,
      };
      _notify();
    } catch (e) {
      debugPrint('motor names not loaded: $e');
    }
  }

  /// Names motor [index]; an empty or null [name] restores the default label.
  Future<void> renameMotor(int index, String? name) async {
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) {
      motorNames.remove(index);
    } else {
      motorNames[index] = trimmed;
    }
    _notify();
    final prefs = await SharedPreferences.getInstance();
    if (motorNames.isEmpty) {
      await prefs.remove(_namesKey);
    } else {
      await prefs.setString(_namesKey, jsonEncode({for (final e in motorNames.entries) '${e.key}': e.value}));
    }
  }

  /// Runs only motor [index] at about 60% for [duration] so you can feel
  /// which one it is, then puts every motor back where it was.
  void findMotor(int index, {Duration duration = const Duration(milliseconds: 800)}) {
    if (status != ToyStatus.ready || index >= levels.length) return;
    stopModulation();
    _findTimer?.cancel();
    final restore = findingMotor == null ? List.of(levels) : _findRestore;
    _findRestore = restore;
    final buzz = List.filled(levels.length, 0)..[index] = (model.outputs[index].max * 0.6).ceil();
    findingMotor = index;
    _setLevels(buzz);
    _notify();
    _findTimer = Timer(duration, () {
      findingMotor = null;
      if (_disposed) return;
      // Only restore if nothing else took over during the buzz.
      if (listEquals(levels, buzz)) _setLevels(restore);
      _notify();
    });
  }

  List<int> _findRestore = const [];

  List<int> _levelsFor(List<int> pcts) => [
    for (var i = 0; i < pcts.length; i++) (pcts[i].clamp(0, 100) * model.outputs[i].max / 100).round(),
  ];

  /// Sets one motor to [percent] (all motors when linked). In a modulation
  /// mode this sets the ceiling; setting 0 there returns to manual.
  void setChannelPercent(int index, int percent) {
    if (index >= levels.length) return;
    final pct = percent.clamp(0, 100);
    if (mode != MotorPatternMode.manual && pct == 0) setMode(MotorPatternMode.manual);

    List<int> apply(List<int> current) => linked ? List.filled(current.length, pct) : (List.of(current)..[index] = pct);

    if (mode == MotorPatternMode.manual) {
      _setLevels(_levelsFor(apply(percents)));
    } else {
      ceilings = apply(ceilings);
      _notify();
    }
  }

  /// Sets every motor to [percent] (the ceiling while modulating).
  void setMasterPercent(int percent) {
    final pct = percent.clamp(0, 100);
    if (mode == MotorPatternMode.manual) {
      _setLevels(_levelsFor(List.filled(levels.length, pct)));
    } else {
      ceilings = List.filled(levels.length, pct);
      _notify();
    }
  }

  /// Links or unlinks the motors. Linking copies the first motor's value to all.
  void setLinked(bool value) {
    linked = value;
    if (value && levels.isNotEmpty) {
      final first = displayPercents.first;
      if (mode == MotorPatternMode.manual) {
        _setLevels(_levelsFor(List.filled(levels.length, first)));
      } else {
        ceilings = List.filled(levels.length, first);
      }
    }
    _notify();
  }

  /// Switches mode. Entering a modulation mode turns the current levels into
  /// ceilings; returning to manual holds each motor at its ceiling.
  void setMode(MotorPatternMode next) {
    if (next == mode) return;
    _modTimer?.cancel();
    _modTimer = null;
    _phase = 0;
    final previous = mode;
    mode = next;
    if (next == MotorPatternMode.manual) {
      if (previous != MotorPatternMode.manual) _setLevels(_levelsFor(ceilings));
      _notify();
      return;
    }
    if (previous == MotorPatternMode.manual) ceilings = percents;
    _modTimer = Timer.periodic(modulationTick, (_) {
      _phase += modulationPhaseStep;
      _setLevels(_levelsFor(modulatedPercents(mode, ceilings, _phase, linked: linked)));
    });
    _notify();
  }

  /// Ends any modulation without changing levels; patterns and the touch pad
  /// call this before taking over.
  void stopModulation() {
    if (mode == MotorPatternMode.manual) return;
    _modTimer?.cancel();
    _modTimer = null;
    mode = MotorPatternMode.manual;
    _notify();
  }

  /// Sets one output (0..1 of its range). Writes are coalesced.
  void setOutput(int index, double fraction) {
    if (index >= levels.length) return;
    final next = List.of(levels);
    next[index] = (fraction.clamp(0.0, 1.0) * model.outputs[index].max).round();
    _setLevels(next);
  }

  /// Sets every output to the same fraction (used by patterns and the pad).
  void setAll(double fraction) {
    _setLevels([for (final o in model.outputs) (fraction.clamp(0.0, 1.0) * o.max).round()]);
  }

  /// Applies one pattern frame (function code → level) to this toy's motors.
  void applyFrame(Map<String, int> frame) => _setLevels(mapPatternFrame(model, frame));

  void _setLevels(List<int> next) {
    if (listEquals(next, levels)) return;
    levels = next;
    _notify();
    _flushTimer ??= Timer(_minWriteGap, _flush);
  }

  void _flush() {
    _flushTimer = null;
    if (status != ToyStatus.ready) return;
    final encoder = CommandEncoder(model);
    for (final cmd in encoder.encode(levels, previous: _sentLevels)) {
      _write(cmd);
    }
    _sentLevels = List.of(levels);
  }

  Future<void> reverseRotation() => _write(CommandEncoder.rotateChange);

  Future<void> stop() async {
    _modTimer?.cancel();
    _modTimer = null;
    mode = MotorPatternMode.manual;
    ceilings = List.filled(model.outputs.length, 0);
    _flushTimer?.cancel();
    _flushTimer = null;
    levels = List.filled(model.outputs.length, 0);
    _notify();
    for (final cmd in CommandEncoder(model).stopAll()) {
      await _write(cmd);
    }
    _sentLevels = List.of(levels);
  }

  Future<void> powerOff() async {
    await stop();
    await _write(CommandEncoder.powerOff);
  }

  Future<void> disconnect() async {
    _userClosed = true;
    _endReconnect();
    if (status == ToyStatus.ready) await stop();
    await _writeChain;
    await _closeLink();
    _markDisconnected();
  }

  void _markDisconnected() {
    if (status == ToyStatus.disconnected) return;
    final dropped = status == ToyStatus.ready && !_userClosed && !_disposed;
    _tx = null;
    _rxSub?.cancel();
    _rxSub = null;
    status = ToyStatus.disconnected;
    _batteryTimer?.cancel();
    _flushTimer?.cancel();
    _modTimer?.cancel();
    _modTimer = null;
    mode = MotorPatternMode.manual;
    while (_pending.isNotEmpty) {
      _pending.removeFirst().completer.completeError(TimeoutException('disconnected'));
    }
    if (dropped) {
      // The link went down on its own (out of range, toy switched off): retry.
      unawaited(_closeLink());
      _reconnectAttemptsLeft = reconnectWindow.inMilliseconds ~/ reconnectInterval.inMilliseconds;
      _scheduleReconnect();
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _endReconnect();
    _batteryTimer?.cancel();
    _flushTimer?.cancel();
    _modTimer?.cancel();
    _findTimer?.cancel();
    _closeLink();
    super.dispose();
  }
}

/// Lower-case 128-bit form of a UUID, matching [LovenseGatt]'s constants.
String uuidString(Uuid u) => u.expanded.toString().toLowerCase();

class _PendingRequest {
  _PendingRequest(this.accepts);
  final bool Function(String reply) accepts;
  final completer = Completer<String>();
}

/// One line of a toy's Bluetooth log.
class BleLogEntry {
  const BleLogEntry(this.time, this.sent, this.text);
  final DateTime time;

  /// True for a command the app sent, false for a reply from the toy.
  final bool sent;
  final String text;

  @override
  String toString() {
    String two(int n) => n.toString().padLeft(2, '0');
    final t =
        '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.${time.millisecond.toString().padLeft(3, '0')}';
    return '$t ${sent ? '→' : '←'} $text';
  }
}
