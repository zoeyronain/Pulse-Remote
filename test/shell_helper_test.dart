import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:pulse_remote/patterns/lovense_app_import.dart';
import 'package:pulse_remote/patterns/pattern_store.dart';
import 'package:pulse_remote/setup/helper_apps.dart';
import 'package:pulse_remote/setup/shell_helper.dart';
import 'package:pulse_remote/ui/lovense_app_import_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pulse_remote/iadb');
  late Directory dir;

  /// Fake iAdb: maps the real Android/data path onto [dir]/android_data.
  var connectAnswer = 'connected';
  var connected = false;
  final calls = <String>[];
  String local(String path) => path
      .replaceFirst(IadbClient.lovenseRoot, '${dir.path}/android_data')
      .replaceFirst('/data/data/com.lovense.wear', '${dir.path}/private');

  const shizukuChannel = MethodChannel('pulse_remote/shizuku');
  String? mode;

  /// A helper (iAdb or Shizuku) that's running and allowed.
  Future<Object?> fakeHelper(MethodCall call) async {
    {
      calls.add(call.method);
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'status':
          return {
            'supported': true,
            'installed': true,
            'running': true,
            'permitted': true,
            'connected': connected,
            'mode': mode,
          };
        case 'connect':
          connected = connectAnswer == 'connected';
          return connectAnswer;
        case 'list':
          final d = Directory(local(args['path'] as String));
          if (!d.existsSync()) return null;
          return jsonEncode([
            for (final e in d.listSync())
              {
                'n': e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
                'd': e is Directory,
                'l': e is File ? e.lengthSync() : 0,
                'm': e.statSync().modified.millisecondsSinceEpoch,
              },
          ]);
        case 'read':
          final bytes = File(local(args['path'] as String)).readAsBytesSync();
          final count = args['count'] as int?;
          return Uint8List.fromList(count == null || count > bytes.length ? bytes : bytes.sublist(0, count));
      }
      return null;
    }
  }

  void mock(MethodChannel ch, Future<Object?> Function(MethodCall)? h) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, h);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('iadb');
    connectAnswer = 'connected';
    connected = false;
    mode = null;
    calls.clear();
    mock(channel, fakeHelper);
  });
  tearDown(() {
    mock(channel, null);
    mock(shizukuChannel, null);
    dir.deleteSync(recursive: true);
  });

  /// Pattern files in "Android/data", the database in Download/lovense_data.
  String makePhone() {
    final files = '${dir.path}/android_data/files/wear/pattern';
    Directory(files).createSync(recursive: true);
    File('$files/0123456789abcdef0123456789abcdef')
        .writeAsStringSync('V:1;T:Hush;F:v;S:100;M:0123456789abcdef0123456789abcdef#1;5;9;20;');
    final data = '${dir.path}/Download/lovense_data';
    Directory('$data/databases').createSync(recursive: true);
    final db = sqlite3.open('$data/databases/wear.db');
    db.execute(
      'CREATE TABLE tb_pattern (id TEXT, name TEXT, author TEXT, creator TEXT, toyName TEXT, path TEXT, text TEXT)',
    );
    db.execute(
      "INSERT INTO tb_pattern VALUES ('p1', 'Rough hush training', 'Tzimisce', '', 'Hush', "
      "'x/0123456789abcdef0123456789abcdef.ta', '')",
    );
    db.close();
    return data;
  }

  test('an iAdb folder lists and reads through the channel', () async {
    makePhone();
    final folder = IadbDataFolder(IadbClient());
    expect(folder.root.id, IadbClient.lovenseFiles);
    final top = await folder.list(folder.root);
    expect(top.single.name, 'wear');
    expect(top.single.isDir, isTrue);
    final r = await LovenseAppReader(folder).scan();
    expect(r.patterns.single.pattern.toy, 'Hush');
    expect(r.foundDatabase, isFalse);
  });

  Future<void> pumpPage(WidgetTester tester, String dataDir) async {
    SharedPreferences.setMockInitialValues({LovenseAppImportPage.folderKey: dataDir});
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = PatternStore();
    await tester.runAsync(store.load);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: const MaterialApp(home: LovenseAppImportPage()),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
  }

  testWidgets('Read with iAdb reads Android/data and merges names from the database', (tester) async {
    final data = makePhone();
    await pumpPage(tester, data);
    expect(find.text('Status: Ready'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Read with iAdb'));
      for (var i = 0; i < 60 && find.text('Rough hush training').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(calls, contains('connect'));
    expect(find.text('Rough hush training'), findsOneWidget);
    expect(find.textContaining('by Tzimisce'), findsOneWidget);
    expect(find.textContaining('(via iAdb)'), findsOneWidget);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString(LovenseAppImportPage.patternsKey), 'iadb:${IadbClient.lovenseRoot}');
  });

  testWidgets('when iAdb is not running, it says how to start it', (tester) async {
    final data = makePhone();
    connectAnswer = 'not_running';
    await pumpPage(tester, data);
    await tester.runAsync(() async {
      await tester.tap(find.text('Read with iAdb'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('hasn\'t heard from iAdb'), findsOneWidget);
    expect(find.text('Rough hush training'), findsNothing);
  });

  testWidgets('offers to install iAdb when it is missing, and explains the sources', (tester) async {
    final data = makePhone();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'status' ? {'supported': true, 'installed': false} : null;
    });
    await pumpPage(tester, data);
    expect(find.text('Status: iAdb is not installed'), findsOneWidget);
    expect(find.text('Read with iAdb'), findsNothing);
    expect(find.textContaining('only be read through ADB, Shizuku or iAdb'), findsOneWidget);
    expect(find.text('2. Lovense Remote data (optional, for names)'), findsOneWidget);
    expect(find.text('Set up LSPatch'), findsOneWidget);
    expect(find.textContaining('DataManager'), findsNothing);
    await tester.tap(find.text('Install iAdb'));
    await tester.pump();
    expect(calls.last, 'openApp');
  });

  testWidgets('Read with Shizuku reads Android/data; a saved Shizuku source reconnects by itself', (tester) async {
    final data = makePhone();
    mode = 'adb';
    mock(channel, (call) async => call.method == 'status' ? {'supported': true, 'installed': false} : null);
    mock(shizukuChannel, fakeHelper);
    await pumpPage(tester, data);

    // Shizuku is the one running, so its box comes first.
    expect(
      tester.getTopLeft(find.text('Use Shizuku or Shizuku-Next')).dy,
      lessThan(tester.getTopLeft(find.text('Use iAdb (recommended)')).dy),
    );

    await tester.runAsync(() async {
      await tester.tap(find.text('Read with Shizuku'));
      for (var i = 0; i < 60 && find.text('Rough hush training').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('Rough hush training'), findsOneWidget);
    expect(find.textContaining('(via Shizuku)'), findsOneWidget);
    expect(find.text('Status: Connected'), findsOneWidget);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final saved = prefs!.getString(LovenseAppImportPage.patternsKey)!;
    expect(saved, 'shizuku:${ShellFileClient.lovenseRoot}');

    // Next time: the remembered source connects to Shizuku again on its own.
    connected = false;
    calls.clear();
    await tester.pumpWidget(const SizedBox());
    SharedPreferences.setMockInitialValues({
      LovenseAppImportPage.folderKey: data,
      LovenseAppImportPage.patternsKey: saved,
    });
    final store = PatternStore();
    await tester.runAsync(store.load);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: const MaterialApp(home: LovenseAppImportPage()),
      ),
    );
    await tester.runAsync(() async {
      for (var i = 0; i < 60 && find.text('Rough hush training').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(calls, contains('connect'));
    expect(find.text('Rough hush training'), findsOneWidget);
  });

  testWidgets('Shizuku denied explains where to allow it', (tester) async {
    final data = makePhone();
    connectAnswer = 'denied';
    mock(channel, (call) async => call.method == 'status' ? {'supported': true, 'installed': false} : null);
    mock(shizukuChannel, fakeHelper);
    await pumpPage(tester, data);
    await tester.runAsync(() async {
      await tester.tap(find.text('Read with Shizuku'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Shizuku access was denied'), findsOneWidget);
    expect(find.textContaining('Authorized apps'), findsOneWidget);
  });

  testWidgets('offers to install Shizuku-Next from GitHub when no Shizuku is installed', (tester) async {
    final data = makePhone();
    mock(shizukuChannel, (call) async => call.method == 'status' ? {'supported': true, 'installed': false} : null);
    await pumpPage(tester, data);
    expect(find.text('Status: Shizuku is not installed'), findsOneWidget);
    expect(find.text('Read with Shizuku'), findsNothing);
    expect(find.textContaining('Shizuku-Next by rushiranpise'), findsOneWidget);
    expect(find.text('Download & install'), findsOneWidget);
    // iAdb is running here, so it stays first.
    expect(
      tester.getTopLeft(find.text('Use iAdb (recommended)')).dy,
      lessThan(tester.getTopLeft(find.text('Use Shizuku or Shizuku-Next')).dy),
    );
  });

  test('a Shizuku-Next release picks the versioned APK, not the debug one', () {
    final r = HelperRelease.fromGithub(HelperApp.shizukuNext, {
      'tag_name': 'v14.0.42-next',
      'assets': [
        {'name': 'shizuku-v14.0.42-next-debug.apk', 'browser_download_url': 'https://x/d', 'size': 1},
        {'name': 'shizuku-v14.0.42-next.apk', 'browser_download_url': 'https://x/r', 'size': 2, 'digest': 'sha256:AB'},
      ],
    })!;
    expect(r.fileName, 'shizuku-v14.0.42-next.apk');
    expect(r.sha256, 'ab');
    expect(ShellHelper.forSource('shizuku:/x'), ShellHelper.shizuku);
    expect(ShellHelper.forSource('iadb:/x'), ShellHelper.iadb);
    expect(ShellHelper.forSource('content://x'), isNull);
  });

  testWidgets('with both running, a choice picks iAdb or Shizuku, is remembered, and switches the source', (
    tester,
  ) async {
    final data = makePhone();
    final shizukuCalls = <String>[];
    mock(shizukuChannel, (call) async {
      shizukuCalls.add(call.method);
      return fakeHelper(call);
    });
    await pumpPage(tester, data);

    // One box with a choice instead of two boxes; iAdb by default.
    expect(find.textContaining('both running'), findsOneWidget);
    expect(find.byType(SegmentedButton<ShellHelper>), findsOneWidget);
    expect(find.text('Read with iAdb'), findsOneWidget);
    expect(find.text('Read with Shizuku'), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.text('Read with iAdb'));
      for (var i = 0; i < 60 && find.text('Rough hush training').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('(via iAdb)'), findsOneWidget);

    // Choosing Shizuku reads through it instead.
    await tester.runAsync(() async {
      await tester.tap(find.descendant(of: find.byType(SegmentedButton<ShellHelper>), matching: find.text('Shizuku')));
      for (var i = 0; i < 60 && find.textContaining('(via Shizuku)').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('(via Shizuku)'), findsOneWidget);
    expect(find.text('Read with Shizuku again'), findsOneWidget);
    expect(find.text('Read with iAdb'), findsNothing);
    expect(shizukuCalls, contains('list'));
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString(LovenseAppImportPage.helperKey), 'shizuku');
    expect(prefs.getString(LovenseAppImportPage.patternsKey), startsWith('shizuku:'));
  });

  testWidgets('with only one running, both boxes show and there is no choice', (tester) async {
    final data = makePhone();
    mock(shizukuChannel, (call) async => call.method == 'status' ? {'supported': true, 'installed': true} : null);
    await pumpPage(tester, data);
    expect(find.byType(SegmentedButton<ShellHelper>), findsNothing);
    expect(find.text('Use iAdb (recommended)'), findsOneWidget);
    expect(find.text('Use Shizuku or Shizuku-Next'), findsOneWidget);
  });

  const appsChannel = MethodChannel('pulse_remote/apps');

  /// Pattern files in Android/data; wear.db only in the private folder (root).
  String makeRootPhone() {
    final data = makePhone();
    Directory('${dir.path}/private').createSync(recursive: true);
    Directory('$data/databases').renameSync('${dir.path}/private/databases');
    return data; // now an LSPatch folder with no database
  }

  Future<void> waitFor(WidgetTester tester, Finder f) => tester.runAsync(() async {
    for (var i = 0; i < 80 && f.evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  });

  testWidgets('names from Shizuku with root; the LSPatch | Shizuku switch goes both ways', (tester) async {
    final lspatchDir = makeRootPhone();
    mode = 'root';
    mock(channel, (call) async => call.method == 'status' ? {'supported': true, 'installed': false} : null);
    mock(shizukuChannel, fakeHelper);
    mock(appsChannel, (call) async => call.method == 'installedVersion' ? '0.7.4' : null);
    addTearDown(() => mock(appsChannel, null));
    await pumpPage(tester, lspatchDir);

    // Pattern files through Shizuku; the LSPatch folder has no database, so no names yet.
    await tester.runAsync(() async => tester.tap(find.text('Read with Shizuku')));
    await waitFor(tester, find.textContaining('(via Shizuku)'));
    await tester.pumpAndSettle();
    expect(find.text('Rough hush training'), findsNothing);
    expect(find.textContaining('LSPatch and Shizuku are both installed'), findsOneWidget);

    // Switching names to Shizuku reads wear.db from the private folder.
    await tester.runAsync(() async => tester.tap(find.text('Shizuku (root)')));
    await waitFor(tester, find.text('Rough hush training'));
    await tester.pumpAndSettle();
    expect(find.text('Rough hush training'), findsOneWidget);
    expect(find.text('Read names with Shizuku again'), findsOneWidget);
    var prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
    expect(prefs.getString(LovenseAppImportPage.folderKey), 'shizuku:${ShellFileClient.lovensePrivateDatabases}');
    expect(prefs.getString(LovenseAppImportPage.namesKey), 'shizuku');

    // And back to LSPatch: its remembered folder is used again.
    await tester.runAsync(() async {
      await tester.tap(find.text('LSPatch'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
    expect(prefs.getString(LovenseAppImportPage.folderKey), lspatchDir);
    expect(prefs.getString(LovenseAppImportPage.namesKey), 'lspatch');
    await waitFor(tester, find.text('Set up LSPatch'));
    expect(find.text('Set up LSPatch'), findsOneWidget);
  });

  testWidgets('Shizuku without root can\'t read names, and says so', (tester) async {
    final data = makeRootPhone();
    mode = 'adb';
    mock(shizukuChannel, fakeHelper);
    await pumpPage(tester, data);
    // LSPatch isn't installed: LSPatch steps, then Shizuku as the alternative.
    expect(find.text('Or: names with Shizuku (root)'), findsOneWidget);
    expect(find.textContaining('running without root (ADB)'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Read names with Shizuku'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
  });
}
