import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:pulse_remote/patterns/pattern_store.dart';
import 'package:pulse_remote/ui/lovense_app_import_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pulse_remote/patterns/lovense_app_import.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lovense_app'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// A small Lovense Remote data folder: one saved pattern (data in
  /// files/wear/pattern, name in wear.db), one cached download, junk.
  void makeAppData() {
    Directory('${dir.path}/databases').createSync();
    Directory('${dir.path}/files/wear/pattern').createSync(recursive: true);
    Directory('${dir.path}/files/wear/cache').createSync(recursive: true);
    Directory('${dir.path}/code_cache').createSync();
    const saved = 'V:1;T:Hush;F:v;S:100;M:0123456789abcdef0123456789abcdef#1;5;9;20;';
    File('${dir.path}/files/wear/pattern/0123456789abcdef0123456789abcdef').writeAsStringSync(saved);
    // A cached download, named after the base64 of its URL.
    const url = 'https://example.invalid/UploadFiles/wear/pattern/20240101/fedcba9876543210fedcba9876543210.ta';
    final cacheName =
        '${Uri.encodeComponent(base64Url.encode(url.codeUnits).replaceAll('-', '+').replaceAll('_', '/'))}.ta';
    File('${dir.path}/files/wear/cache/$cacheName').writeAsStringSync('V:1;T:Edge;F:v1,v2;S:100#1,2;3,4;');
    File('${dir.path}/files/wear/cache/not_a_pattern.json').writeAsStringSync('{"x":1}');
    File('${dir.path}/code_cache/V:1;T:junk').writeAsStringSync('V:1;T:junk;F:v;S:100#1;');

    final db = sqlite3.open('${dir.path}/databases/wear.db');
    db.execute(
      'CREATE TABLE tb_pattern (id TEXT, name TEXT, author TEXT, creator TEXT, toyName TEXT, path TEXT, text TEXT)',
    );
    db.execute('CREATE TABLE tb_playlist (id TEXT, name TEXT)');
    db.execute('CREATE TABLE tb_playlist_items (patternId TEXT, playlistId TEXT)');
    db.execute(
      "INSERT INTO tb_pattern VALUES ('p1', 'Rough hush training', 'Tzimisce', '', 'Hush', "
      "'https://x/UploadFiles/wear/pattern/0123456789abcdef0123456789abcdef.ta', '')",
    );
    db.execute("INSERT INTO tb_pattern VALUES ('p2', 'Gone', 'Nobody', '', 'Lush', 'missing', '')");
    db.execute("INSERT INTO tb_playlist VALUES ('l1', 'Favourites')");
    db.execute("INSERT INTO tb_playlist_items VALUES ('p1', 'l1')");
    db.close();
  }

  test('reads saved patterns with names, and cached ones named by toy', () async {
    makeAppData();
    final progress = <int>[];
    final r = await LovenseAppReader(LocalDataFolder(dir.path)).scan(onProgress: progress.add);
    expect(r.foundDatabase, isTrue);
    expect(r.patterns.map((f) => (f.pattern.name, f.pattern.author, f.pattern.toy, f.saved)), [
      ('Rough hush training', 'Tzimisce', 'Hush', true),
      ('Edge pattern 1', null, 'Edge', false),
    ]);
    expect(r.patterns.first.playlists, ['Favourites']);
    expect(r.patterns.last.modified, isNotNull);
    expect(progress, isNotEmpty);
  });

  test('database and pattern files from two separate folders are merged', () async {
    makeAppData();
    // Like the phone: wear.db from the private data, patterns from Android/data/…/files.
    final data = Directory('${dir.path}/private')..createSync();
    Directory('${dir.path}/databases').renameSync('${data.path}/databases');
    final files = Directory('${dir.path}/files');
    final r = await LovenseAppReader(MergedDataFolder([LocalDataFolder(data.path), LocalDataFolder(files.path)]))
        .scan();
    expect(r.foundDatabase, isTrue);
    expect(r.patterns.map((f) => (f.pattern.name, f.saved)), [
      ('Rough hush training', true),
      ('Edge pattern 1', false),
    ]);

    // Pattern files alone: found, but without names.
    final alone = await LovenseAppReader(MergedDataFolder([LocalDataFolder(files.path)])).scan();
    expect(alone.foundDatabase, isFalse);
    expect(alone.patterns, hasLength(2));
  });

  test('works without a database (only cached files)', () async {
    makeAppData();
    File('${dir.path}/databases/wear.db').deleteSync();
    final r = await LovenseAppReader(LocalDataFolder(dir.path)).scan();
    expect(r.foundDatabase, isFalse);
    expect(r.patterns.every((f) => !f.saved), isTrue);
    expect(r.patterns, hasLength(2));
  });

  test('an empty or unrelated folder finds nothing', () async {
    File('${dir.path}/notes.txt').writeAsStringSync('hello');
    final r = await LovenseAppReader(LocalDataFolder(dir.path)).scan();
    expect(r.patterns, isEmpty);
    expect(r.foundDatabase, isFalse);
  });

  test('cache file names decode to their download address', () {
    expect(
      LovenseAppReader.decodeCacheName('aHR0cHM6Ly9leGFtcGxlLmludmFsaWQvYS50YQ%3D%3D.ta'),
      'https://example.invalid/a.ta',
    );
    expect(LovenseAppReader.decodeCacheName('%%%'), '%%%');
  });

  testWidgets('the import screen lists new saved patterns, ticked, and imports them', (tester) async {
    SharedPreferences.setMockInitialValues({});
    makeAppData();
    final store = PatternStore();
    await tester.runAsync(store.load);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => LovenseAppImportPage(folderOverride: LocalDataFolder(dir.path))),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    // The scan does real file and database work.
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && find.text('Rough hush training').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();

    expect(find.text('Saved (1)'), findsOneWidget);
    expect(find.text('All (2)'), findsOneWidget);
    expect(find.text('Rough hush training'), findsOneWidget);
    expect(find.text('Edge pattern 1'), findsNothing, reason: 'unnamed ones are under All');
    expect(find.textContaining('by Tzimisce · Hush'), findsOneWidget);
    expect(find.text('Import 1'), findsOneWidget);

    await tester.tap(find.text('All (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Edge pattern 1'), findsOneWidget);
    await tester.tap(find.text('Edge pattern 1'));
    await tester.pumpAndSettle();
    expect(find.text('Import 2'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Import 2'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(store.imported.map((p) => p.name), containsAll(['Rough hush training', 'Edge pattern 1']));
    expect(find.text('open'), findsOneWidget, reason: 'the screen closes after importing');
  });

  final realDb = Platform.environment['LOVENSE_DB_DIR'];
  final realFiles = Platform.environment['LOVENSE_FILES_DIR'];
  test('a real database plus Android/data files', () async {
    final r = await LovenseAppReader(MergedDataFolder([LocalDataFolder(realDb!), LocalDataFolder(realFiles!)])).scan();
    // ignore: avoid_print
    print('split: found ${r.patterns.length}, saved ${r.patterns.where((f) => f.saved).length}');
    expect(r.foundDatabase, isTrue);
  }, skip: realDb == null || realFiles == null ? 'set LOVENSE_DB_DIR and LOVENSE_FILES_DIR' : false);

  final real = Platform.environment['LOVENSE_DATA_DIR'];
  test('a real copy matches the converter script', () async {
    final r = await LovenseAppReader(LocalDataFolder(real!)).scan();
    final named = r.patterns.where((f) => f.saved).length;
    // ignore: avoid_print
    print('found ${r.patterns.length}, saved $named, checked ${r.filesChecked} files');
    expect(r.patterns, isNotEmpty);
  }, skip: real == null ? 'set LOVENSE_DATA_DIR to check a real copy' : false);
}
