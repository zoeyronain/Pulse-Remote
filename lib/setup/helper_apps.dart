import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// An app the Lovense pattern import needs, published as GitHub releases.
class HelperApp {
  const HelperApp({
    required this.name,
    required this.packageName,
    required this.repo,
    required this.assetPattern,
    required this.about,
  });

  final String name;
  final String packageName;

  /// `owner/name` on GitHub.
  final String repo;

  /// Which release file is the app.
  final RegExp assetPattern;
  final String about;

  Uri get releasesPage => Uri.parse('https://github.com/$repo/releases');

  static final lspatch = HelperApp(
    name: 'LSPatch',
    packageName: 'org.lsposed.lspatch',
    repo: 'JingMatrix/LSPatch',
    assetPattern: RegExp(r'^manager.*-release\.apk$'),
    about: 'by JingMatrix. Patches Lovense Remote so its private data can be opened, without root.',
  );

  /// Shizuku-Next keeps Shizuku's package name and API, so Pulse Remote talks
  /// to it (or the official Shizuku) the same way.
  static final shizukuNext = HelperApp(
    name: 'Shizuku-Next',
    packageName: 'moe.shizuku.privileged.api',
    repo: 'rushiranpise/Shizuku-Next',
    assetPattern: RegExp(r'^shizuku-v[0-9.]+-next(-debug)?\.apk$'),
    about:
        'by rushiranpise. An improved fork of Shizuku that starts with Wireless debugging, without a computer. '
        'If the official Shizuku is installed, use that instead (they can\'t be installed together).',
  );

  static const lovensePackage = 'com.lovense.wear';
}

/// A downloadable release of a [HelperApp].
class HelperRelease {
  const HelperRelease({
    required this.version,
    required this.fileName,
    required this.url,
    required this.size,
    this.sha256,
    this.published,
  });

  final String version;
  final String fileName;
  final Uri url;
  final int size;

  /// Hex SHA-256 GitHub publishes for the file, if any.
  final String? sha256;
  final DateTime? published;

  /// The release in GitHub's `releases/latest` JSON, or null if it has no
  /// matching APK. A `-release` build is preferred over `-debug`.
  static HelperRelease? fromGithub(HelperApp app, Map<String, dynamic> json) {
    final assets = [
      for (final a in (json['assets'] as List? ?? const []).cast<Map<String, dynamic>>())
        if (app.assetPattern.hasMatch(a['name'] as String? ?? '')) a,
    ];
    if (assets.isEmpty) return null;
    final a = assets.firstWhere((a) => !(a['name'] as String).contains('debug'), orElse: () => assets.first);
    final digest = a['digest'] as String?;
    return HelperRelease(
      version: json['tag_name'] as String? ?? '?',
      fileName: a['name'] as String,
      url: Uri.parse(a['browser_download_url'] as String),
      size: (a['size'] as num?)?.toInt() ?? 0,
      sha256: digest != null && digest.startsWith('sha256:') ? digest.substring(7).toLowerCase() : null,
      published: DateTime.tryParse(json['published_at'] as String? ?? ''),
    );
  }
}

class HelperInstallException implements Exception {
  HelperInstallException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Finds, downloads, checks and installs the helper apps.
class HelperApps {
  HelperApps({HttpClient Function()? client, MethodChannel? channel})
    : _client = client ?? HttpClient.new,
      _channel = channel ?? const MethodChannel('pulse_remote/apps');

  final HttpClient Function() _client;
  final MethodChannel _channel;

  /// Installed version name ('' if it has none), or null if not installed.
  Future<String?> installedVersion(String packageName) async {
    try {
      return await _channel.invokeMethod<String>('installedVersion', {'package': packageName});
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> launch(String packageName) async =>
      await _channel.invokeMethod<bool>('launch', {'package': packageName}) ?? false;

  /// Whether Android lets Pulse Remote install apps ("Install unknown apps").
  Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;

  Future<void> openInstallSettings() => _channel.invokeMethod('openInstallSettings');

  Future<HelperRelease> latest(HelperApp app) async {
    final client = _client();
    try {
      final req = await client.getUrl(Uri.parse('https://api.github.com/repos/${app.repo}/releases/latest'));
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'PulseRemote');
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw HelperInstallException('GitHub answered ${res.statusCode} for ${app.name}. Try again later.');
      }
      final r = HelperRelease.fromGithub(app, jsonDecode(body) as Map<String, dynamic>);
      if (r == null) throw HelperInstallException('The latest ${app.name} release has no app file.');
      return r;
    } finally {
      client.close();
    }
  }

  /// Downloads [release] into [dir] and checks its SHA-256. Returns the file.
  Future<File> download(HelperRelease release, Directory dir, {void Function(double)? onProgress}) async {
    final client = _client();
    final file = File('${dir.path}/${release.fileName}');
    try {
      final req = await client.getUrl(release.url);
      req.headers.set(HttpHeaders.userAgentHeader, 'PulseRemote');
      final res = await req.close();
      if (res.statusCode != 200) throw HelperInstallException('Download failed (HTTP ${res.statusCode}).');
      final total = res.contentLength > 0 ? res.contentLength : release.size;
      final sink = file.openWrite();
      final hashOut = AccumulatorSink<Digest>();
      final hasher = sha256.startChunkedConversion(hashOut);
      var got = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        hasher.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call(got / total);
      }
      await sink.close();
      hasher.close();
      final hex = hashOut.events.single.toString();
      if (release.sha256 != null && hex != release.sha256) {
        await file.delete();
        throw HelperInstallException('The download doesn\'t match GitHub\'s checksum, so it was deleted. Try again.');
      }
      return file;
    } catch (_) {
      if (file.existsSync()) await file.delete();
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Checks [apk] really is [app], then asks Android to install it.
  /// Returns 'installed' or 'cancelled'.
  Future<String> install(HelperApp app, File apk) async {
    final pkg = await _channel.invokeMethod<String>('apkPackage', {'path': apk.path});
    if (pkg != app.packageName) {
      throw HelperInstallException('That file is not ${app.name} (it is "${pkg ?? 'unreadable'}"). Not installed.');
    }
    try {
      return await _channel.invokeMethod<String>('install', {'path': apk.path}) ?? 'cancelled';
    } on PlatformException catch (e) {
      throw HelperInstallException('Android could not install ${app.name}: ${e.message}');
    }
  }
}

/// Collects the single digest from a chunked hash.
class AccumulatorSink<T> implements Sink<T> {
  final events = <T>[];
  @override
  void add(T event) => events.add(event);
  @override
  void close() {}
}
