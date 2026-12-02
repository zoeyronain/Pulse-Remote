import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/patterns/pattern_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundled library holds only Lovense\'s default patterns', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    expect(store.library, hasLength(17));
    // No shared patterns from other people: every one is by Lovense ("system").
    expect(store.library.every((p) => p.author == 'system'), isTrue);
    expect(store.library.where((p) => p.name == 'Edge my prostate'), isEmpty);
    expect(store.library.where((p) => p.name == 'Rough hush training'), isEmpty);
    expect(store.library.firstWhere((p) => p.name == 'Activity pattern 1').toy, 'Max');
    // Pulse comes in Ambi (from its header), Spinel (from its export label) and generic versions.
    expect(store.library.where((p) => p.name == 'Pulse').map((p) => p.toy).toSet(), {'Ambi', 'Spinel', null});
    expect(store.library.map((p) => p.toy).whereType<String>().every((d) => d[0] == d[0].toUpperCase()), isTrue);
    expect(store.library.every((p) => p.source == PatternSource.library && p.builtIn), isTrue);
    expect(store.custom, isEmpty);
  });

  test('the library has no exact repeats, but keeps different patterns that share a name', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    final keys = store.library.map((p) => '${p.name}|${p.frames}|${p.stepMs}').toList();
    expect(keys.toSet().length, keys.length);
    expect(store.library.where((p) => p.name.toLowerCase() == 'pulse').length, greaterThan(1));
  });

  test('repeats are dropped from saved patterns and imports', () async {
    final a = Pattern(name: 'A', steps: [1, 2, 3]);
    final aAgain = Pattern(name: 'A', steps: [1, 2, 3]);
    final aOther = Pattern(name: 'A', steps: [3, 2, 1]);
    expect(PatternStore.withoutDuplicates([a, aAgain, aOther]), [a, aOther]);

    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    // Something already in the library isn't imported again.
    expect(await store.importPatterns([store.library.first]), 0);
    expect(await store.importPatterns([a, aAgain]), 1);
    expect(await store.importPatterns([aAgain]), 0);
  });

  test('My toys shows only the picked toys (plus any-toy patterns if wanted), and is remembered', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    expect(store.visibleLibrary, hasLength(store.library.length));

    await store.setMyToys({'Ambi', 'Edge'});
    expect(store.visibleLibrary.map((p) => p.toy).toSet(), {'Ambi', 'Edge', null});
    await store.setMyToys({'Ambi', 'Edge'}, includeAny: false);
    expect(store.visibleLibrary.map((p) => p.toy).toSet(), {'Ambi', 'Edge'});

    final again = PatternStore();
    await again.load();
    expect(again.myToys, {'ambi', 'edge'});
    expect(again.includeAnyToy, isFalse);
    expect(again.visibleLibrary.length, store.visibleLibrary.length);

    await again.setMyToys({});
    expect(again.visibleLibrary, hasLength(again.library.length));
  });

  test('My toys lists toys from imported patterns and filters them too', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    Pattern imp(String name, String? toy) {
      return Pattern.channels(
        name: name,
        functions: const ['v'],
        frames: const [
          [1],
          [2],
        ],
        source: PatternSource.imported,
        toy: toy,
      );
    }

    await store.importPatterns([
      imp('h1', 'Hush'),
      imp('h2', 'hush'),
      imp('d', 'Domi'),
      imp('e', 'Edge'),
      imp('any', null),
    ]);
    expect(store.toys, containsAll(['Hush', 'Domi', 'Edge', 'Ambi']));
    expect(store.toys.where((t) => t.toLowerCase() == 'hush'), hasLength(1));
    expect(store.toyCounts['Hush'], 2);
    expect(store.toyCounts['Edge'], greaterThanOrEqualTo(2), reason: 'library Edge + imported Edge');

    await store.setMyToys({'Hush', 'Domi'}, includeAny: false);
    expect(store.visibleImported.map((p) => p.name).toSet(), {'h1', 'h2', 'd'});
    expect(store.visibleLibrary, isEmpty);
    await store.setMyToys({'Hush'}, includeAny: true);
    expect(store.visibleImported.map((p) => p.name).toSet(), {'h1', 'h2', 'any'});
    await store.setMyToys({});
    expect(store.visibleImported, hasLength(5));
  });

  test('My toys offers every Lovense toy, the ones with patterns first', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    expect(store.toys, containsAll(['Lush', 'Hush', 'Domi', 'Gush', 'Solace', 'Mission 2', 'Edge', 'Ambi']));
    expect(store.toys.first, 'Ambi', reason: 'most library patterns');
    expect(store.toys.map((t) => t.toLowerCase()).toSet(), hasLength(store.toys.length), reason: 'no repeats');
    expect(store.toys.where((t) => t.contains('(')), isEmpty);
    await store.setMyToys({'Lush'}, includeAny: false);
    expect(store.visibleLibrary, isEmpty, reason: 'no Lush patterns in the default library');
  });
}
