import 'dart:math' as math;

/// How a toy's motors move: held at their slider values, or modulated with
/// each slider acting as that motor's ceiling.
enum MotorPatternMode {
  manual('Manual'),
  pulse('Pulse'),
  wave('Wave'),
  ramp('Ramp');

  const MotorPatternMode(this.label);
  final String label;
}

/// Modulation tick and phase step: about 16 updates a second.
const modulationTick = Duration(milliseconds: 60);
const modulationPhaseStep = 0.18;

/// Per-motor phase offset (radians) on multi-motor toys, unless linked.
const modulationChannelOffset = 1.2;

/// Percent (0..100) for each motor at [phase], with [ceilings] as the
/// maximum for each motor.
List<int> modulatedPercents(MotorPatternMode mode, List<int> ceilings, double phase, {required bool linked}) {
  final multi = ceilings.length > 1;
  return List<int>.generate(ceilings.length, (i) {
    final cap = ceilings[i].clamp(0, 100);
    if (cap == 0) return 0;
    final t = phase + ((!linked && multi) ? i * modulationChannelOffset : 0.0);
    return switch (mode) {
      MotorPatternMode.manual => cap,
      MotorPatternMode.pulse => math.sin(t) > 0 ? cap : 0,
      MotorPatternMode.wave => (cap * (math.sin(t) + 1) / 2).round(),
      MotorPatternMode.ramp => (cap * ((t % (2 * math.pi)) / (2 * math.pi))).round(),
    };
  });
}
