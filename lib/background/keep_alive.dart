import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/toy_connection.dart';
import '../ble/toy_manager.dart';

/// What the background service should show, or null when it should be off.
@immutable
class KeepAliveStatus {
  const KeepAliveStatus({required this.text, required this.bluetooth, required this.remote});

  final String text;

  /// Bluetooth toys are connected or reconnecting.
  final bool bluetooth;

  /// Remote play is connecting or linked.
  final bool remote;

  @override
  bool operator ==(Object other) =>
      other is KeepAliveStatus && other.text == text && other.bluetooth == bluetooth && other.remote == remote;

  @override
  int get hashCode => Object.hash(text, bluetooth, remote);
}

/// The status for [manager], or null when nothing needs to keep running.
KeepAliveStatus? keepAliveStatusFor(ToyManager manager) {
  final ready = manager.readyToys;
  final pending = manager.toys.where((t) => t.status == ToyStatus.connecting || t.reconnecting).length;
  final remoteTexts = [for (final r in manager.remotes) ?r.backgroundStatus];
  final remoteActive = remoteTexts.isNotEmpty;
  if (ready.isEmpty && pending == 0 && !remoteActive) return null;

  final parts = <String>[
    if (ready.isNotEmpty)
      ready.length == 1 ? '${ready.single.displayName} connected' : '${ready.length} toys connected',
    if (pending > 0) pending == 1 ? '1 toy reconnecting' : '$pending toys reconnecting',
    ...remoteTexts,
  ];
  final playing = manager.player.current;
  final text = [?(playing == null ? null : 'Playing ${playing.name}'), parts.join(', ')].join(' · ');
  return KeepAliveStatus(text: text, bluetooth: ready.isNotEmpty || pending > 0, remote: remoteActive);
}

/// Starts, updates and stops the background service; swappable in tests.
abstract class KeepAliveBackend {
  Future<void> start(KeepAliveStatus status);
  Future<void> update(KeepAliveStatus status);
  Future<void> stop();
}

/// Keeps the app running while toys are in use, even when you switch apps or
/// the screen turns off, by holding an Android foreground service (with its
/// notification) plus CPU and Wi-Fi wake locks. Off whenever nothing is
/// connected, so it costs no battery when idle.
class BackgroundKeeper {
  BackgroundKeeper(this.manager, {KeepAliveBackend? backend}) : _backend = backend ?? ForegroundTaskBackend() {
    manager.addListener(_sync);
    _sync();
  }

  final ToyManager manager;
  final KeepAliveBackend _backend;
  KeepAliveStatus? _shown;
  Future<void> _queue = Future.value();

  /// Whether the service is (being) started.
  bool get running => _shown != null;

  void _sync() {
    final next = keepAliveStatusFor(manager);
    if (next == _shown) return;
    final prev = _shown;
    _shown = next;
    // Serialise platform calls so start/stop never overlap.
    _queue = _queue.then((_) async {
      try {
        if (next == null) {
          await _backend.stop();
        } else if (prev == null || prev.bluetooth != next.bluetooth || prev.remote != next.remote) {
          // Service types depend on what's active, so restart when that changes.
          if (prev != null) await _backend.stop();
          await _backend.start(next);
        } else {
          await _backend.update(next);
        }
      } catch (e) {
        debugPrint('keep-alive: $e');
      }
    });
  }

  void dispose() {
    manager.removeListener(_sync);
    if (_shown != null) unawaited(_backend.stop());
  }
}

/// Notification button id for stopping everything.
const keepAliveStopButton = 'stop_all';

/// Message the service sends the app when Stop all is tapped.
const keepAliveStopMessage = 'stop_all';

/// Call once before runApp.
void initKeepAlive() {
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'pulse_remote_active',
      channelName: 'Toys in use',
      channelDescription: 'Shown while toys are connected so the app keeps running in the background.',
      onlyAlertOnce: true,
    ),
    iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      allowWakeLock: true,
      allowWifiLock: true,
      // Swiping the app away from Recents ends the session.
      stopWithTask: true,
    ),
  );
}

class ForegroundTaskBackend implements KeepAliveBackend {
  static const _askedBatteryKey = 'asked_battery_optimization';

  Future<void> _askPermissionsOnce() async {
    if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    // Some phones still pause apps on battery saving; ask once to be exempt.
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(_askedBatteryKey) ?? false) && !await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await prefs.setBool(_askedBatteryKey, true);
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
  }

  @override
  Future<void> start(KeepAliveStatus status) async {
    await _askPermissionsOnce();
    final types = [
      if (status.bluetooth) ForegroundServiceTypes.connectedDevice,
      if (status.remote) ForegroundServiceTypes.dataSync,
    ];
    final result = await FlutterForegroundTask.startService(
      serviceId: 4711,
      serviceTypes: types,
      notificationTitle: 'Pulse Remote is running',
      notificationText: status.text,
      notificationButtons: const [NotificationButton(id: keepAliveStopButton, text: 'Stop all')],
      callback: keepAliveTaskCallback,
    );
    if (result is ServiceRequestFailure) debugPrint('keep-alive start failed: ${result.error}');
  }

  @override
  Future<void> update(KeepAliveStatus status) async {
    await FlutterForegroundTask.updateService(
      notificationTitle: 'Pulse Remote is running',
      notificationText: status.text,
    );
  }

  @override
  Future<void> stop() async {
    await FlutterForegroundTask.stopService();
  }
}

/// Runs in the service's own isolate; it only relays notification taps.
@pragma('vm:entry-point')
void keepAliveTaskCallback() => FlutterForegroundTask.setTaskHandler(_KeepAliveTaskHandler());

class _KeepAliveTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) {
    if (id == keepAliveStopButton) FlutterForegroundTask.sendDataToMain(keepAliveStopMessage);
  }

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
}
