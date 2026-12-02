import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/patterns/playback_history.dart';
import 'package:pulse_remote/ui/live_pattern_graph.dart';
import 'package:pulse_remote/ui/motor_control_theme.dart';
import 'package:pulse_remote/ui/patterns_page.dart';

Pattern _edge() => Pattern.channels(
  name: 'Edge test',
  functions: const ['v1', 'v2'],
  frames: [
    for (var i = 0; i < 50; i++) [i % 21, 20 - i % 21],
  ],
);

void main() {
  group('PlaybackHistory', () {
    test('keeps only the last window of frames', () {
      final h = PlaybackHistory(window: const Duration(seconds: 1)); // 10 frames at 100 ms
      final p = _edge();
      for (var i = 0; i < 25; i++) {
        h.record(p, i);
      }
      expect(h.capacity, 10);
      expect(h.frames, hasLength(10));
      expect(h.frames.last, p.frames[24]);
      expect(h.position, 24);
    });

    test('a different pattern starts fresh, and clear empties it', () {
      final h = PlaybackHistory();
      h
        ..record(_edge(), 0)
        ..record(_edge(), 1);
      expect(h.frames, hasLength(1));
      h.clear();
      expect(h.pattern, isNull);
      expect(h.frames, isEmpty);
    });
  });

  test('player reports the frame it just sent', () {
    fakeAsync((async) {
      final positions = <int>[];
      late final PatternPlayer player;
      player = PatternPlayer((_) => positions.add(player.position));
      player.play(Pattern(name: 'p', steps: [1, 2, 3]));
      async.elapse(const Duration(milliseconds: 450));
      player.stop(silent: true);
      expect(positions, [0, 1, 2, 0, 1]);
    });
  });

  testWidgets('now playing card is hidden when idle and shows the graph while playing', (tester) async {
    final history = PlaybackHistory();
    var stopped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: MotorControlTheme.dark(),
        home: Scaffold(
          body: ListView(
            children: [NowPlayingCard(history: history, onStop: () => stopped = true)],
          ),
        ),
      ),
    );
    expect(find.text('Now playing'), findsNothing);

    final p = _edge();
    for (var i = 0; i <= 5; i++) {
      history.record(p, i);
    }
    await tester.pump();
    expect(find.text('Now playing'), findsOneWidget);
    expect(find.text('Edge test'), findsOneWidget);
    expect(find.byType(LivePatternGraph), findsOneWidget);
    // Frame 5 is [5, 15]: 25% and 75%.
    expect(find.text('vibe 1 25%'), findsOneWidget);
    expect(find.text('vibe 2 75%'), findsOneWidget);
    expect(find.text('0:01 / 0:05 · loops'), findsOneWidget);

    await tester.tap(find.byTooltip('Stop pattern'));
    expect(stopped, isTrue);

    history.clear();
    await tester.pump();
    expect(find.text('Now playing'), findsNothing);
  });

  test('channel fractions treat the pump as 0..3', () {
    expect(channelFraction('v', 10), 0.5);
    expect(channelFraction('p', 3), 1.0);
  });
}
