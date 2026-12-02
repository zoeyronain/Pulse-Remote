import 'package:material_ui/material_ui.dart';

import '../patterns/pattern.dart';

/// Default number of bars in a pattern preview.
const previewBucketCount = 36;

/// Downsamples [steps] (levels 0..20) into about [buckets] peak values, so
/// patterns of any length (a 24-minute one has ~14,000 steps) draw quickly.
List<int> peakBuckets(List<int> steps, {int buckets = previewBucketCount}) {
  if (steps.isEmpty) return const [];
  final size = (steps.length / buckets).ceil().clamp(1, steps.length);
  return [
    for (var i = 0; i < steps.length; i += size)
      steps.sublist(i, (i + size).clamp(0, steps.length)).fold(0, (a, b) => a > b ? a : b),
  ];
}

final _peakCache = Expando<List<int>>('pattern preview peaks');

/// [peakBuckets] for [pattern], computed once per pattern.
List<int> patternPeaks(Pattern pattern) => _peakCache[pattern] ??= peakBuckets(pattern.steps);

/// `23:49` for under an hour, `1:00:00` from an hour up.
String formatPatternDuration(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// Small rounded tag for pattern details (toy, length, step).
class MetaTag extends StatelessWidget {
  const MetaTag(this.text, {super.key, this.highlight});

  final String text;

  /// Optional fill colour, e.g. to mark a connected toy.
  final Color? highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight ?? scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          color: highlight != null ? Colors.black : scheme.onSurface.withValues(alpha: 0.7),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Peak bars for a whole pattern. With [progress] set, bars already played
/// are solid and the rest are faded.
class PatternPreviewBars extends StatelessWidget {
  const PatternPreviewBars({super.key, required this.peaks, required this.color, this.progress});

  /// Bucket peaks, levels 0..20 (see [peakBuckets]).
  final List<int> peaks;
  final Color color;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    if (peaks.isEmpty) return const SizedBox(height: 24);
    final silent = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.12);

    return SizedBox(
      height: 24,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: List.generate(peaks.length, (idx) {
          final level = peaks[idx];
          final normalized = (level / Pattern.maxLevel).clamp(0.08, 1.0);
          final isPlayed = progress != null && idx / peaks.length <= progress!;
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: FractionallySizedBox(
                heightFactor: level == 0 ? 0.08 : normalized,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: level == 0
                        ? silent
                        : (progress == null || isPlayed)
                        ? color
                        : color.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}
