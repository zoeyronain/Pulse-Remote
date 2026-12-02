import 'package:fake_async/fake_async.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:pulse_remote/ble/toy_connection.dart';
import 'package:pulse_remote/ble/toy_manager.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/patterns/pattern_store.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/pattern_preview.dart';
import 'package:pulse_remote/ui/patterns_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bluetooth stand-in: reports "ready" and never connects anything.
class _FakeBle implements FlutterReactiveBle {
  @override
  Stream<BleStatus> get statusStream => Stream.value(BleStatus.ready);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('no Bluetooth in tests');
}

void main() {
  group('peakBuckets', () {
    test('a 23m 49s recording at 100 ms becomes about 36 bars', () {
      final steps = List.generate(14290, (i) => i % 21);
      final peaks = peakBuckets(steps);
      expect(peaks.length, inInclusiveRange(35, 36));
      expect(peaks.every((p) => p == 20), isTrue);
    });

    test('keeps the loudest step in each bucket', () {
      expect(peakBuckets([1, 9, 2, 0, 0, 5], buckets: 3), [9, 2, 5]);
      expect(peakBuckets([]), isEmpty);
      expect(peakBuckets([4], buckets: 36), [4]);
    });

    test('peaks are computed once per pattern', () {
      final p = Pattern(name: 'x', steps: [1, 2, 3]);
      expect(identical(patternPeaks(p), patternPeaks(p)), isTrue);
    });
  });

  test('durations read like a clock', () {
    expect(formatPatternDuration(const Duration(seconds: 1429)), '23:49');
    expect(formatPatternDuration(const Duration(milliseconds: 3599900)), '59:59');
    expect(formatPatternDuration(const Duration(hours: 1)), '1:00:00');
    expect(formatPatternDuration(const Duration(milliseconds: 500)), '0:00');
  });

  test('seek jumps to a fraction and progress follows', () {
    fakeAsync((async) {
      final sent = <Map<String, int>>[];
      final player = PatternPlayer(sent.add)..play(Pattern(name: 'p', steps: List.generate(11, (i) => i)));
      player.seek(0.5);
      expect(player.position, 5);
      expect(player.progress, 0.5);
      expect(sent.last, {'v': 5});
      async.elapse(const Duration(milliseconds: 100));
      expect(player.position, 6);
      player.stop(silent: true);
    });
  });

  testWidgets('tapping a card plays it, shows the scrub bar, and scrubbing seeks', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final manager = ToyManager(ble: _FakeBle());
    manager.toys.add(
      ToyConnection(_FakeBle(), id: 'x', advertisedName: 'LVS-Z1')..debugMarkReady(const DeviceTypeInfo('L', 1, null)),
    );
    final store = PatternStore();
    await tester.runAsync(store.load);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: manager),
          ChangeNotifierProvider.value(value: store),
        ],
        child: MaterialApp(
          theme: MotorControlTheme.dark(),
          home: const Scaffold(body: PatternsPage()),
        ),
      ),
    );
    await tester.pump();

    // Filter the library to Ambi (the connected toy), then check the card tags.
    await tester.tap(find.textContaining('Ambi ('));
    await tester.pump();
    expect(find.text('AMBI'), findsWidgets);
    final tag = tester.widget<MetaTag>(find.widgetWithText(MetaTag, 'AMBI').first);
    expect(tag.highlight, isNotNull, reason: 'a connected Ambi is highlighted');
    expect(find.text('100ms'), findsWidgets);
    expect(find.byType(PatternPreviewBars), findsWidgets);
    expect(find.byType(Slider), findsNothing);

    // Play a built-in pattern whose name the Lovense defaults don't share.
    final pulse = store.builtIn.firstWhere((p) => p.name == 'Staircase');
    // The page has two scrollables (cards and filter chips); scroll the cards.
    await tester.scrollUntilVisible(find.text(pulse.name), 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text(pulse.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text(pulse.name));
    await tester.pump();
    expect(manager.player.current, same(pulse));
    expect(find.byType(Slider), findsOneWidget);

    await tester.drag(find.byType(Slider), const Offset(400, 0));
    await tester.pump();
    expect(manager.player.progress, greaterThan(0.5));

    manager.stopPattern();
    await tester.pump();
    expect(find.byType(Slider), findsNothing);
    manager.player.stop(silent: true);
    // Let the toy's final "all motors 0" write go out before the test ends.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('My toys offers toys from imported patterns (Hush, Domi)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final manager = ToyManager(ble: _FakeBle());
    final store = PatternStore();
    await tester.runAsync(store.load);
    Pattern imp(String name, String toy) => Pattern.channels(
      name: name,
      functions: const ['v'],
      frames: const [
        [3],
        [9],
      ],
      source: PatternSource.imported,
      toy: toy,
    );
    await tester.runAsync(
      () => store.importPatterns([imp('Rough hush training', 'Hush'), imp('Come alive', 'Hush'), imp('Clit', 'Domi')]),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: manager),
          ChangeNotifierProvider.value(value: store),
        ],
        child: MaterialApp(
          theme: MotorControlTheme.dark(),
          home: const Scaffold(body: PatternsPage()),
        ),
      ),
    );
    await tester.pump();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pump();
    await tester.ensureVisible(find.text('My toys'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My toys'));
    await tester.pumpAndSettle();
    expect(find.text('Hush (2)'), findsOneWidget);
    expect(find.text('Domi (1)'), findsOneWidget);
    expect(find.text('Lush'), findsOneWidget, reason: 'every Lovense toy, even without patterns');

    await tester.tap(find.text('Domi (1)'));
    await tester.pumpAndSettle();
    expect(store.myToys, {'domi'});
    expect(store.visibleImported.map((p) => p.name), ['Clit']);
  });
}
