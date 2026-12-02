import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/patterns/pattern.dart';

void main() {
  test('steps are clamped and survive a JSON round trip', () {
    final p = Pattern(name: 'x', steps: [-3, 5, 40]);
    expect(p.steps, [0, 5, 20]);
    final back = Pattern.decodeList(Pattern.encodeList([p])).single;
    expect(back.name, 'x');
    expect(back.steps, [0, 5, 20]);
    expect(back.builtIn, isFalse);
  });

  test('built-in patterns are non-empty and in range', () {
    for (final p in builtInPatterns()) {
      expect(p.steps, isNotEmpty, reason: p.name);
      expect(p.steps.every((s) => s >= 0 && s <= 20), isTrue, reason: p.name);
    }
  });

  test('player loops through frames and sends an empty frame on stop', () {
    fakeAsync((async) {
      final frames = <Map<String, int>>[];
      final player = PatternPlayer(frames.add)..play(Pattern(name: 'p', steps: [20, 10]));
      async.elapse(const Duration(milliseconds: 350));
      expect(frames, [
        {'v': 20},
        {'v': 10},
        {'v': 20},
        {'v': 10},
      ]);
      player.stop();
      expect(frames.last, isEmpty);
      expect(player.isPlaying, isFalse);
    });
  });

  test('recorder samples the live level and stops at the limit', () {
    fakeAsync((async) {
      final rec = PatternRecorder(maxDuration: const Duration(milliseconds: 500))..start();
      rec.level = 0.5;
      async.elapse(const Duration(milliseconds: 200));
      rec.level = 1;
      async.elapse(const Duration(seconds: 2));
      expect(rec.steps, [10, 10, 20, 20, 20]);
      expect(rec.isRecording, isFalse);
    });
  });
}
