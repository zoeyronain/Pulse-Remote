import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/setup/helper_apps.dart';
import 'package:pulse_remote/ui/lovense_setup_page.dart';

Map<String, dynamic> _asset(String name, {String? digest}) => {
  'name': name,
  'size': 1234,
  'browser_download_url': 'https://github.com/x/y/releases/download/v1/$name',
  'digest': ?digest,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pulse_remote/apps');
  final calls = <MethodCall>[];
  var installed = <String, String>{};
  var apkPackage = 'org.lsposed.lspatch';

  setUp(() {
    calls.clear();
    installed = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final args = (call.arguments as Map?) ?? const {};
      return switch (call.method) {
        'installedVersion' => installed[args['package']],
        'apkPackage' => apkPackage,
        'install' => 'installed',
        'launch' => true,
        'canInstall' => true,
        _ => null,
      };
    });
  });

  group('picking the release file', () {
    test('LSPatch: the release manager APK, not the debug one or the jar', () {
      final r = HelperRelease.fromGithub(HelperApp.lspatch, {
        'tag_name': 'v1.2',
        'published_at': '2026-08-23T17:06:14Z',
        'assets': [
          _asset('lspatch-v1.2-487-release.jar'),
          _asset('manager-v1.2-487-debug.apk'),
          _asset('manager-v1.2-487-release.apk', digest: 'sha256:ABCDEF'),
        ],
      })!;
      expect(r.fileName, 'manager-v1.2-487-release.apk');
      expect(r.version, 'v1.2');
      expect(r.sha256, 'abcdef');
      expect(r.published, DateTime.utc(2026, 8, 23, 17, 6, 14));
    });

    test('LSPatch ignores a debug-only release', () {
      final r = HelperRelease.fromGithub(HelperApp.lspatch, {
        'tag_name': 'v9',
        'assets': [_asset('manager-v9-debug.apk')],
      });
      expect(r, isNull);
    });

    test('no matching file → null', () {
      expect(
        HelperRelease.fromGithub(HelperApp.lspatch, {
          'tag_name': 'v9',
          'assets': [_asset('notes.txt')],
        }),
        isNull,
      );
    });
  });

  group('download', () {
    late HttpServer server;
    final body = List<int>.generate(50000, (i) => i % 251);
    setUp(() async {
      // flutter_test blocks real HTTP; these talk only to a local test server.
      final saved = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = saved);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        req.response.contentLength = body.length;
        req.response.add(body);
        req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    HelperRelease release(String? hash) => HelperRelease(
      version: 'v1',
      fileName: 'app.apk',
      url: Uri.parse('http://127.0.0.1:${server.port}/app.apk'),
      size: body.length,
      sha256: hash,
    );

    test('a file matching the checksum is kept', () async {
      final dir = Directory.systemTemp.createTempSync('dl');
      addTearDown(() => dir.deleteSync(recursive: true));
      final progress = <double>[];
      final f = await HelperApps().download(release(sha256.convert(body).toString()), dir, onProgress: progress.add);
      expect(f.readAsBytesSync(), body);
      expect(progress.last, 1.0);
    });

    test('a file not matching the checksum is deleted and refused', () async {
      final dir = Directory.systemTemp.createTempSync('dl');
      addTearDown(() => dir.deleteSync(recursive: true));
      await expectLater(HelperApps().download(release('00' * 32), dir), throwsA(isA<HelperInstallException>()));
      expect(dir.listSync(), isEmpty);
    });
  });

  test('install refuses an APK that is a different app', () async {
    final f = File('${Directory.systemTemp.path}/fake.apk')..writeAsBytesSync([1]);
    addTearDown(f.deleteSync);
    apkPackage = 'com.evil.app';
    await expectLater(HelperApps().install(HelperApp.lspatch, f), throwsA(isA<HelperInstallException>()));
    expect(calls.map((c) => c.method), isNot(contains('install')));
    apkPackage = 'org.lsposed.lspatch';
    expect(await HelperApps().install(HelperApp.lspatch, f), 'installed');
  });

  testWidgets('the setup screen shows LSPatch, the patch steps and choosing Lovense Remote', (tester) async {
    installed = {'org.lsposed.lspatch': '1.2', 'com.lovense.wear': '7.0'};
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: LovenseSetupPage()));
    await tester.pumpAndSettle();

    expect(find.text('Installed (version 1.2)'), findsOneWidget);
    expect(find.text('Update from GitHub'), findsOneWidget);
    expect(find.textContaining('DataManager'), findsNothing);
    expect(find.textContaining('No modules are needed'), findsOneWidget);
    expect(find.textContaining('Lovense Remote isn\'t installed'), findsNothing);

    await tester.tap(find.text('Open LSPatch'));
    expect(calls.last.method, 'launch');

    await tester.scrollUntilVisible(find.textContaining('select "Lovense Remote"'), 300);
    expect(find.text('Import from Lovense app'), findsOneWidget);
  });
}
