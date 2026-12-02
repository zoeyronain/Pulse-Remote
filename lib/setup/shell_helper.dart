import 'dart:convert';

import 'package:flutter/services.dart';

import '../patterns/lovense_app_import.dart';

/// An app that can run Pulse Remote's read-only file service with ADB-shell
/// (or root) rights, so it can read /sdcard/Android/data/com.lovense.wear,
/// which apps otherwise can't on Android 11+.
enum ShellHelper {
  /// iAdb (com.iadb.helper, by File Container): uses the phone's own
  /// wireless debugging. Android 11+.
  iadb('iAdb', 'pulse_remote/iadb', 'iadb:'),

  /// Shizuku (moe.shizuku.privileged.api): Shizuku-Next, the official app, or
  /// another fork that keeps its API. Started over wireless debugging, ADB or root.
  shizuku('Shizuku', 'pulse_remote/shizuku', 'shizuku:');

  const ShellHelper(this.label, this.channelName, this.sourcePrefix);

  final String label;
  final String channelName;

  /// Saved import sources read through this helper start with this.
  final String sourcePrefix;

  /// The helper a saved source uses, if any.
  static ShellHelper? forSource(String? source) {
    if (source == null) return null;
    for (final h in values) {
      if (source.startsWith(h.sourcePrefix)) return h;
    }
    return null;
  }
}

/// What a [ShellHelper] can do right now.
class ShellStatus {
  const ShellStatus({
    this.supported = false,
    this.installed = false,
    this.running = false,
    this.permitted = false,
    this.connected = false,
    this.mode,
  });

  factory ShellStatus.fromMap(Map<Object?, Object?> m) => ShellStatus(
    supported: m['supported'] == true,
    installed: m['installed'] == true,
    running: m['running'] == true,
    permitted: m['permitted'] == true,
    connected: m['connected'] == true,
    mode: m['mode'] as String?,
  );

  /// The Android version is new enough (iAdb: 11+).
  final bool supported;
  final bool installed;

  /// The helper's server is started and has reached Pulse Remote.
  final bool running;
  final bool permitted;
  final bool connected;

  /// Shizuku only: 'adb' or 'root', when known.
  final String? mode;
}

typedef IadbStatus = ShellStatus;

/// Talks to a [ShellHelper], which runs a small read-only file service for
/// Pulse Remote. The service can only open files under Lovense Remote's
/// Android/data folder.
class ShellFileClient {
  ShellFileClient(this.helper, {MethodChannel? channel}) : _channel = channel ?? MethodChannel(helper.channelName);

  final ShellHelper helper;
  final MethodChannel _channel;

  static const lovenseRoot = '/storage/emulated/0/Android/data/com.lovense.wear';
  static const lovenseFiles = '$lovenseRoot/files';

  /// Lovense Remote's private databases (wear.db: names, authors, playlists).
  /// Only Shizuku running with root can open it.
  static const lovensePrivateDatabases = '/data/data/com.lovense.wear/databases';

  Future<ShellStatus> status() async {
    try {
      return ShellStatus.fromMap(await _channel.invokeMethod<Map<Object?, Object?>>('status') ?? const {});
    } on MissingPluginException {
      return const ShellStatus();
    }
  }

  /// Asks the helper for permission (it shows a prompt) and starts the file
  /// service. Returns one of: connected, unsupported, not_installed,
  /// not_running, denied, timeout.
  Future<String> connect() async => await _channel.invokeMethod<String>('connect') ?? 'timeout';

  /// Opens the helper (or where to get it, if it isn't installed).
  Future<void> openApp() => _channel.invokeMethod('openApp');

  Future<void> disconnect() => _channel.invokeMethod('disconnect');

  Future<List<DataEntry>> list(String path) async {
    final json = await _channel.invokeMethod<String>('list', {'path': path});
    if (json == null) throw StateError('Can\'t list $path');
    return [
      for (final e in (jsonDecode(json) as List).cast<Map<String, dynamic>>())
        DataEntry(
          id: '$path/${e['n']}',
          name: e['n'] as String,
          isDir: e['d'] == true,
          length: (e['l'] as num?)?.toInt() ?? 0,
          modified: (e['m'] as num?) != null && (e['m'] as num) > 0
              ? DateTime.fromMillisecondsSinceEpoch((e['m'] as num).toInt())
              : null,
        ),
    ];
  }

  Future<Uint8List> read(String path, {int? count}) async =>
      await _channel.invokeMethod<Uint8List>('read', {'path': path, 'count': ?count}) ?? Uint8List(0);
}

/// iAdb's client (kept for existing callers).
class IadbClient extends ShellFileClient {
  IadbClient({super.channel}) : super(ShellHelper.iadb);

  static const lovenseRoot = ShellFileClient.lovenseRoot;
  static const lovenseFiles = ShellFileClient.lovenseFiles;
}

/// Shizuku's client.
class ShizukuClient extends ShellFileClient {
  ShizukuClient({super.channel}) : super(ShellHelper.shizuku);
}

/// A folder read through a [ShellHelper], by absolute path.
class ShellDataFolder implements LovenseDataFolder {
  ShellDataFolder(this.client, {String path = ShellFileClient.lovenseFiles})
    : root = DataEntry(id: path, name: path.split('/').last, isDir: true);

  final ShellFileClient client;

  @override
  final DataEntry root;

  @override
  Future<List<DataEntry>> list(DataEntry dir) => client.list(dir.id);

  @override
  Future<Uint8List> read(DataEntry file, {int? count}) => client.read(file.id, count: count);
}

typedef IadbDataFolder = ShellDataFolder;
