import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/patterns/pattern_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundled Lovense library loads as read-only patterns', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    expect(store.library.length, greaterThan(100));
    final devices = <String?, int>{};
    for (final p in store.library) {
      devices.update(p.toy, (n) => n + 1, ifAbsent: () => 1);
    }
    // ignore: avoid_print
    print(devices);
    expect(devices['Edge'], greaterThan(0));
    expect(store.library.firstWhere((p) => p.name == 'Activity pattern 1').toy, 'Max');
    expect(store.library.firstWhere((p) => p.name == 'Edge my prostate').toy, 'Edge');
    // Pulse comes in Ambi (from its header), Spinel (from its export label) and generic versions.
    expect(store.library.where((p) => p.name == 'Pulse').map((p) => p.toy).toSet(), {'Ambi', 'Spinel', null});
    // Max is not here: a device-less pattern with a pump channel is labelled Max.
    const removed = {
      'Diamo',
      'Dolce',
      'Lush',
      'Mini XMachine',
      'Mission',
      'Nora',
      'Nora 2',
      'Osci',
      'Tenera',
      'Valor',
      'XMachine',
      'Fizz',
      'Glint',
      'Gravity',
      'Solace Pro',
      'Flexer',
      'Ferri',
      'Gush',
    };
    expect(devices.keys.where(removed.contains), isEmpty);
    expect(devices.keys.whereType<String>().every((d) => d[0] == d[0].toUpperCase()), isTrue);
    expect(store.library.where((p) => p.name.contains('.ta')), isEmpty);
    final rough = store.library.firstWhere((p) => p.name == 'Rough hush training');
    expect(rough.author, 'Tzimisce');
    expect(rough.toy, 'Hush');
    final named = store.library.where((p) => !RegExp(r'^(.+ )?[Pp]attern \d+$').hasMatch(p.name)).length;
    // ignore: avoid_print
    print('named $named of ${store.library.length}');
    expect(store.library.every((p) => p.source == PatternSource.library && p.builtIn), isTrue);
    expect(store.custom, isEmpty);
  });

  test('the library has no exact repeats, but keeps different patterns that share a name', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PatternStore();
    await store.load();
    final keys = store.library.map((p) => '${p.name}|${p.frames}|${p.stepMs}').toList();
    expect(keys.toSet().length, keys.length);
    expect(store.library.where((p) => p.name.toLowerCase() == 'long anal game'), hasLength(1));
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
}
