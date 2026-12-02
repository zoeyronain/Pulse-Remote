import 'package:flutter/foundation.dart';

import 'pattern.dart';

/// Something that plays a pattern and can be controlled from the pattern
/// player screen: this phone's toys, a partner's phone, or remote play.
/// Notifies on every frame and every change.
abstract class PatternTransport implements Listenable {
  /// Where it plays, e.g. "Your partner's toys".
  String get label;

  Pattern? get pattern;

  /// Frame playing now.
  int get position;
  bool get paused;
  bool get loop;
  double get speed;

  /// Whether a pattern can be started now.
  bool get canPlay;

  /// Starts [p] from the beginning. Returns false if it couldn't.
  bool play(Pattern p);
  void pause();
  void resume();
  void seekTo(int frame);
  void setLoop(bool value);
  void setSpeed(double value);
  void stop();
}

/// A transport with its own [PatternPlayer]. Subclasses send the frames
/// somewhere ([output]) or play the pattern elsewhere (the hooks).
class OwnPatternTransport extends ChangeNotifier implements PatternTransport {
  OwnPatternTransport({required this.label, this.output}) {
    player = PatternPlayer(_frame, onEnd: _ended);
  }

  @override
  final String label;

  /// Where frames go, if they're played here (e.g. remote play's toys).
  final void Function(Map<String, int> frame)? output;
  late final PatternPlayer player;
  bool _disposed = false;

  void _frame(Map<String, int> frame) {
    output?.call(frame);
    _notify();
  }

  void _ended() {
    onStopped();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// A pattern is starting at [position]. Return false to refuse it.
  @protected
  bool onStarted(Pattern p, int position) => true;

  /// Pause, speed, loop or position changed.
  @protected
  void onControl({int? position, bool? paused, double? speed, bool? loop}) {}

  /// Playback stopped (by [stop] or by reaching the end).
  @protected
  void onStopped() {}

  @override
  Pattern? get pattern => player.current;
  @override
  int get position => player.position;
  @override
  bool get paused => player.isPaused;
  @override
  bool get loop => player.loop;
  @override
  double get speed => player.speed;
  @override
  bool get canPlay => true;

  @override
  bool play(Pattern p, {int position = 0}) {
    if (!canPlay || p.frames.isEmpty || !onStarted(p, position)) return false;
    player.play(p, start: position);
    _notify();
    return true;
  }

  @override
  void pause() {
    if (pattern == null || paused) return;
    player.pause();
    onControl(paused: true, position: player.position);
    _notify();
  }

  @override
  void resume() {
    if (!paused) return;
    onControl(paused: false, position: player.position);
    player.resume();
    _notify();
  }

  @override
  void seekTo(int frame) {
    if (pattern == null) return;
    player.seekTo(frame);
    onControl(position: player.position);
    _notify();
  }

  @override
  void setLoop(bool value) {
    player.loop = value;
    if (pattern != null) onControl(loop: value);
    _notify();
  }

  @override
  void setSpeed(double value) {
    player.setSpeed(value);
    if (pattern != null) onControl(speed: player.speed);
    _notify();
  }

  @override
  void stop() {
    if (pattern == null) return;
    player.stop();
    onStopped();
    _notify();
  }

  /// Stops here without telling the other end (it already stopped).
  void halt() {
    if (pattern == null) return;
    player.stop(silent: true);
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    player.stop(silent: true);
    super.dispose();
  }
}
