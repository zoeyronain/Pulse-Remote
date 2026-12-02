import 'dart:async';
import 'dart:convert';
import 'dart:math';

/// Where a pattern came from.
enum PatternSource { builtIn, library, recorded, imported }

/// A looping set of motor curves. [functions] names each channel using
/// Lovense's pattern codes (`v`, `v1`, `v2`, `v3`, `r`, `p`, `t`, `pos`, …);
/// each frame holds one level per channel, held for [stepMs] milliseconds.
class Pattern {
  Pattern.channels({
    required this.name,
    required List<String> functions,
    required List<List<int>> frames,
    this.stepMs = 100,
    this.source = PatternSource.recorded,
    this.author,
    this.toy,
  }) : functions = List.unmodifiable(functions),
       frames = List.unmodifiable([
         for (final f in frames)
           List<int>.unmodifiable([
             for (var c = 0; c < functions.length; c++) (c < f.length ? f[c] : 0).clamp(0, maxFor(functions[c])),
           ]),
       ]);

  /// A single-channel vibration pattern.
  factory Pattern({required String name, required List<int> steps, int stepMs = 100, bool builtIn = false}) =>
      Pattern.channels(
        name: name,
        functions: const ['v'],
        frames: [
          for (final s in steps) [s],
        ],
        stepMs: stepMs,
        source: builtIn ? PatternSource.builtIn : PatternSource.recorded,
      );

  static const maxLevel = 20;

  /// Highest level for a pattern function: the air pump (`p`) goes to 3.
  static int maxFor(String function) => function == 'p' ? 3 : maxLevel;

  final String name;
  final List<String> functions;
  final List<List<int>> frames;
  final int stepMs;
  final PatternSource source;
  final String? author;

  /// The device the pattern was made for (e.g. `Edge`), or null for any toy.
  final String? toy;

  /// Shipped with the app (generated or from the bundled library): read-only.
  bool get builtIn => source == PatternSource.builtIn || source == PatternSource.library;

  /// Overall intensity per frame (0..20), for drawing and single-motor toys.
  List<int> get steps => [
    for (final f in frames)
      [for (var c = 0; c < f.length; c++) (f[c] * maxLevel / maxFor(functions[c])).round()].fold(0, max),
  ];

  Duration get duration => Duration(milliseconds: frames.length * stepMs);

  /// A copy made for [device].
  Pattern withToy(String device) => Pattern.channels(
    name: name,
    functions: functions,
    frames: frames,
    stepMs: stepMs,
    source: source,
    author: author,
    toy: device,
  );

  /// The frame at [index] as function → level.
  Map<String, int> frameAt(int index) => {for (var c = 0; c < functions.length; c++) functions[c]: frames[index][c]};

  Map<String, Object?> toJson() => {
    'name': name,
    'functions': functions,
    'frames': frames,
    'stepMs': stepMs,
    'source': source.name,
    if (author != null) 'author': author,
    if (toy != null) 'toy': toy,
  };

  factory Pattern.fromJson(Map<String, dynamic> json) {
    final stepMs = json['stepMs'] as int? ?? 100;
    // Version 1 stored a single `steps` list.
    if (json['steps'] case final List steps) {
      return Pattern(name: json['name'] as String, steps: steps.cast<int>(), stepMs: stepMs);
    }
    return Pattern.channels(
      name: json['name'] as String,
      functions: (json['functions'] as List).cast<String>(),
      frames: [for (final f in json['frames'] as List) (f as List).cast<int>()],
      stepMs: stepMs,
      source: PatternSource.values.asNameMap()[json['source']] ?? PatternSource.recorded,
      author: json['author'] as String?,
      toy: json['toy'] as String?,
    );
  }

  static String encodeList(List<Pattern> patterns) => jsonEncode([for (final p in patterns) p.toJson()]);

  static List<Pattern> decodeList(String source) => [
    for (final j in jsonDecode(source) as List) Pattern.fromJson(j as Map<String, dynamic>),
  ];
}

/// Patterns that ship with the app.
List<Pattern> builtInPatterns() {
  List<int> gen(int n, double Function(int i) f) =>
      List.generate(n, (i) => (f(i).clamp(0.0, 1.0) * Pattern.maxLevel).round());
  final rnd = Random(7);
  return [
    Pattern(name: 'Pulse', builtIn: true, steps: gen(20, (i) => i < 10 ? 1.0 : 0.0)),
    Pattern(name: 'Wave', builtIn: true, steps: gen(40, (i) => 0.5 - 0.5 * cos(2 * pi * i / 40))),
    Pattern(name: 'Staircase', builtIn: true, steps: gen(50, (i) => ((i ~/ 10) + 1) / 5)),
    Pattern(name: 'Heartbeat', builtIn: true, steps: gen(16, (i) => const {0: 1.0, 1: 0.6, 3: 0.8}[i] ?? 0.1)),
    Pattern(name: 'Tremor', builtIn: true, steps: gen(30, (i) => i.isEven ? 0.9 : 0.4)),
    Pattern(name: 'Surge', builtIn: true, steps: gen(60, (i) => i < 50 ? i / 50 : 1.0)),
    Pattern(name: 'Random', builtIn: true, steps: gen(40, (_) => 0.2 + rnd.nextDouble() * 0.8)),
  ];
}

/// Plays a pattern on a loop, reporting each frame as function → level.
/// An empty frame means stop.
class PatternPlayer {
  PatternPlayer(this.onFrame, {this.onEnd});

  /// Gets each frame as it plays; `{}` means stopped, all-zero levels mean paused.
  final void Function(Map<String, int> frame) onFrame;

  /// Called when a pattern ends on its own (only when [loop] is off).
  void Function()? onEnd;

  /// Speeds offered in the player, slowest first.
  static const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  Timer? _timer;
  Pattern? _pattern;
  int _index = 0;
  bool _paused = false;
  double _speed = 1;

  /// Start again at the end. Off: stop after the last frame.
  bool loop = true;

  Pattern? get current => _pattern;

  /// True while frames are being sent (not when paused or stopped).
  bool get isPlaying => _timer != null;
  bool get isPaused => _pattern != null && _paused;

  /// Playback speed; 1 is the pattern's own pace.
  double get speed => _speed;

  /// Index of the frame most recently sent.
  int get position => _position;
  int _position = 0;

  /// How far through the pattern playback is, 0..1 (1 at the last frame).
  double get progress {
    final p = _pattern;
    if (p == null || p.frames.length < 2) return 0;
    return _position / (p.frames.length - 1);
  }

  Duration get _period => Duration(microseconds: (_pattern!.stepMs * 1000 / _speed).round());

  /// Plays [pattern] from frame [start].
  void play(Pattern pattern, {int start = 0}) {
    stop(silent: true);
    if (pattern.frames.isEmpty) return;
    _pattern = pattern;
    _index = start.clamp(0, pattern.frames.length - 1);
    _run();
  }

  void _run() {
    _tick();
    if (_pattern != null) _timer = Timer.periodic(_period, (_) => _tick());
  }

  /// Jumps to [fraction] (0..1) of the pattern and plays that frame now.
  /// The loop timing restarts from here.
  void seek(double fraction) {
    final p = _pattern;
    if (p == null) return;
    seekTo((fraction.clamp(0.0, 1.0) * (p.frames.length - 1)).round());
  }

  /// Jumps to frame [frame]. While paused it only moves the position.
  void seekTo(int frame) {
    final p = _pattern;
    if (p == null) return;
    _index = frame.clamp(0, p.frames.length - 1);
    _position = _index;
    if (_paused) return;
    _timer?.cancel();
    _timer = null;
    _run();
  }

  /// Holds the position and sets every channel to 0.
  void pause() {
    final p = _pattern;
    if (p == null || _paused) return;
    _paused = true;
    _timer?.cancel();
    _timer = null;
    _index = _position;
    onFrame({for (final f in p.functions) f: 0});
  }

  void resume() {
    if (_pattern == null || !_paused) return;
    _paused = false;
    _run();
  }

  void setSpeed(double value) {
    _speed = value.clamp(0.25, 4.0);
    if (_timer != null) {
      _timer!.cancel();
      _timer = Timer.periodic(_period, (_) => _tick());
    }
  }

  void _tick() {
    final p = _pattern;
    if (p == null) return;
    if (_index >= p.frames.length) {
      if (!loop) {
        stop();
        onEnd?.call();
        return;
      }
      _index = 0;
    }
    _position = _index;
    onFrame(p.frameAt(_index));
    _index++;
  }

  void stop({bool silent = false}) {
    _timer?.cancel();
    _timer = null;
    _pattern = null;
    _paused = false;
    if (!silent) onFrame(const {});
  }
}

/// Samples a live level every [stepMs] to build a custom pattern.
class PatternRecorder {
  PatternRecorder({this.stepMs = 100, this.maxDuration = const Duration(seconds: 60)});

  final int stepMs;
  final Duration maxDuration;
  final List<int> _steps = [];
  Timer? _timer;
  double level = 0;

  List<int> get steps => List.unmodifiable(_steps);
  bool get isRecording => _timer != null;

  void start({void Function()? onSample}) {
    _steps.clear();
    final maxSteps = maxDuration.inMilliseconds ~/ stepMs;
    _timer = Timer.periodic(Duration(milliseconds: stepMs), (_) {
      _steps.add((level.clamp(0.0, 1.0) * Pattern.maxLevel).round());
      onSample?.call();
      if (_steps.length >= maxSteps) stop();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
