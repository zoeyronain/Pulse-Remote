import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

import '../patterns/pattern.dart';
import '../patterns/playback_history.dart';
import '../protocol/lovense_protocol.dart';
import '../remote/remote_session.dart';
import '../remote/remote_target.dart';
import 'toy_connection.dart';

/// App-wide state: scanning, connected toys, and which toys are being driven.
class ToyManager extends ChangeNotifier {
  ToyManager({FlutterReactiveBle? ble}) : ble = ble ?? FlutterReactiveBle() {
    _statusSub = this.ble.statusStream.listen((s) {
      bleStatus = s;
      notifyListeners();
    });
    player = PatternPlayer(_playFrame);
  }

  final FlutterReactiveBle ble;
  BleStatus bleStatus = BleStatus.unknown;
  bool scanning = false;
  String? lastError;

  /// Toys seen while scanning, keyed by device id.
  final Map<String, DiscoveredDevice> found = {};
  final List<ToyConnection> toys = [];

  /// Ids of toys that patterns and the touch pad drive. Empty = all ready toys.
  final Set<String> targets = {};

  late final PatternPlayer player;

  /// Recent frames of the playing pattern, for the live graph.
  final PlaybackHistory history = PlaybackHistory();

  StreamSubscription<BleStatus>? _statusSub;
  StreamSubscription<DiscoveredDevice>? _scanSub;
  Timer? _scanTimeout;

  List<ToyConnection> get readyToys => toys.where((t) => t.status == ToyStatus.ready).toList();

  /// Remote play session; when set, the touch pad, patterns and Stop all
  /// also drive the partner's toys (if its "follow controls" is on).
  RemoteSession? get remote => _remotes.whereType<RemoteSession>().firstOrNull;

  /// Remote toys (Lovense remote play, a partner's Pulse Remote).
  List<RemoteTarget> get remotes => List.unmodifiable(_remotes);
  final List<RemoteTarget> _remotes = [];

  /// Adds a remote target; its changes refresh anything watching this manager.
  void attachRemote(RemoteTarget target) {
    if (_remotes.contains(target)) return;
    _remotes.add(target..addListener(notifyListeners));
  }

  /// True when something can be played: a Bluetooth toy, or linked remote toys.
  bool get canPlay => readyToys.isNotEmpty || _remotes.any((r) => r.canControl && r.followControls);

  List<ToyConnection> get targetToys {
    final ready = readyToys;
    if (targets.isEmpty) return ready;
    return ready.where((t) => targets.contains(t.id)).toList();
  }

  bool _looksLikeToy(DiscoveredDevice d) {
    final m = d.manufacturerData;
    // The first two bytes are the little-endian Bluetooth company id.
    final company = m.length >= 2 ? m[0] | (m[1] << 8) : -1;
    return LovenseGatt.isLovenseName(d.name) ||
        company == LovenseGatt.companyId ||
        d.serviceUuids.any((u) => LovenseGatt.isLovenseService(uuidString(u)));
  }

  Future<bool> ensurePermissions() async {
    if (!Platform.isAndroid) return true;
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse, // only needed on Android 11 and older
    ].request();
    final ok =
        (statuses[Permission.bluetoothScan]!.isGranted && statuses[Permission.bluetoothConnect]!.isGranted) ||
        statuses[Permission.locationWhenInUse]!.isGranted;
    if (!ok) lastError = 'Bluetooth permission is needed to find toys.';
    return ok;
  }

  Future<void> startScan() async {
    lastError = null;
    if (!await ensurePermissions()) {
      notifyListeners();
      return;
    }
    if (bleStatus == BleStatus.poweredOff) {
      lastError = 'Turn on Bluetooth to find toys.';
      notifyListeners();
      return;
    }
    await stopScan();
    found.clear();
    scanning = true;
    notifyListeners();
    _scanSub = ble
        .scanForDevices(
          withServices: const [],
          scanMode: ScanMode.lowLatency,
          // Android 12+ scans without location (neverForLocation in the manifest).
          requireLocationServicesEnabled: false,
        )
        .listen(
          (d) {
            if (!_looksLikeToy(d)) return;
            found[d.id] = d;
            notifyListeners();
          },
          onError: (Object e) {
            lastError = 'Scan failed: $e';
            stopScan();
          },
        );
    _scanTimeout = Timer(const Duration(seconds: 20), stopScan);
  }

  Future<void> stopScan() async {
    _scanTimeout?.cancel();
    _scanTimeout = null;
    await _scanSub?.cancel();
    _scanSub = null;
    if (scanning) {
      scanning = false;
      notifyListeners();
    }
  }

  bool isConnected(String id) => toys.any((t) => t.id == id && t.status != ToyStatus.disconnected);

  Future<void> connect(DiscoveredDevice d) async {
    if (isConnected(d.id)) return;
    await stopScan();
    toys.removeWhere((t) => t.id == d.id);
    final toy = ToyConnection(ble, id: d.id, advertisedName: d.name)..addListener(notifyListeners);
    toys.add(toy);
    notifyListeners();
    await toy.connect();
  }

  Future<void> remove(ToyConnection toy) async {
    targets.remove(toy.id);
    await toy.disconnect();
    toys.remove(toy);
    toy.removeListener(notifyListeners);
    toy.dispose();
    notifyListeners();
  }

  void clearTargets() {
    targets.clear();
    notifyListeners();
  }

  void toggleTarget(String id) {
    targets.contains(id) ? targets.remove(id) : targets.add(id);
    notifyListeners();
  }

  /// Drives every target toy's outputs at [fraction] (0..1).
  void _driveTargets(double fraction) {
    for (final r in _remotes) {
      r.drive(fraction);
    }
    for (final t in targetToys) {
      t
        ..stopModulation()
        ..setAll(fraction);
    }
  }

  void _playFrame(Map<String, int> frame) {
    final playing = player.current;
    if (frame.isEmpty || playing == null) {
      history.clear();
    } else {
      history.record(playing, player.position);
    }
    for (final r in _remotes) {
      r.applyFrame(frame);
    }
    for (final t in targetToys) {
      t
        ..stopModulation()
        ..applyFrame(frame);
    }
  }

  void drive(double fraction) {
    if (player.isPlaying) stopPattern();
    _driveTargets(fraction);
  }

  void playPattern(Pattern p) {
    player.play(p);
    notifyListeners();
  }

  /// Jumps the playing pattern to [fraction] (0..1).
  void seekPattern(double fraction) => player.seek(fraction);

  void stopPattern() {
    player.stop();
    history.clear();
    notifyListeners();
  }

  /// Emergency stop: halts patterns and every toy.
  Future<void> stopAll() async {
    player.stop(silent: true);
    history.clear();
    for (final r in _remotes) {
      r.stopAll();
    }
    await Future.wait(readyToys.map((t) => t.stop()));
    notifyListeners();
  }

  @override
  void dispose() {
    for (final r in _remotes) {
      r.removeListener(notifyListeners);
    }
    player.stop(silent: true);
    _statusSub?.cancel();
    _scanTimeout?.cancel();
    _scanSub?.cancel();
    for (final t in toys) {
      t.disconnect();
      t.dispose();
    }
    super.dispose();
  }
}
