import 'package:flutter/foundation.dart';

import 'pattern.dart';

/// The most recent frames of the playing pattern, for the live graph.
class PlaybackHistory extends ChangeNotifier {
  PlaybackHistory({this.window = const Duration(seconds: 10)});

  /// How much recent playback the graph shows.
  final Duration window;

  Pattern? _pattern;
  int _position = 0;
  final List<List<int>> _frames = [];

  /// The pattern being recorded, or null when nothing plays.
  Pattern? get pattern => _pattern;

  /// Index of the frame playing now.
  int get position => _position;

  /// Recent frames, oldest first; each holds one level per pattern channel.
  List<List<int>> get frames => List.unmodifiable(_frames);

  /// Frames that fit in [window] at the pattern's step length.
  int get capacity => _pattern == null ? 0 : (window.inMilliseconds / _pattern!.stepMs).ceil().clamp(2, 600);

  /// Records that frame [index] of [pattern] is playing. A different
  /// pattern starts a fresh history.
  void record(Pattern pattern, int index) {
    if (!identical(pattern, _pattern)) {
      _pattern = pattern;
      _frames.clear();
    }
    _position = index;
    _frames.add(pattern.frames[index]);
    final excess = _frames.length - capacity;
    if (excess > 0) _frames.removeRange(0, excess);
    notifyListeners();
  }

  void clear() {
    if (_pattern == null && _frames.isEmpty) return;
    _pattern = null;
    _position = 0;
    _frames.clear();
    notifyListeners();
  }
}
