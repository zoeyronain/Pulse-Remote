import 'package:material_ui/material_ui.dart';

import '../patterns/pattern.dart';

/// Colours for pattern channels in the graph, in channel order.
const graphChannelColors = [
  Color(0xFF38BDF8), // cyan-blue
  Color(0xFFA78BFA), // violet
  Color(0xFF34D399), // emerald
  Color(0xFFFB923C), // amber-orange
];

Color graphChannelColor(int channel) => graphChannelColors[channel % graphChannelColors.length];

/// Level of [value] on pattern channel [function] as 0..1.
double channelFraction(String function, int value) => value / Pattern.maxFor(function);

/// Scrolling step chart of recent pattern frames: one line per channel,
/// 0-100% vertically, newest frame at the right edge.
class LivePatternGraph extends StatelessWidget {
  const LivePatternGraph({super.key, required this.functions, required this.frames, required this.capacity});

  /// Channel codes, e.g. `['v1', 'v2']`.
  final List<String> functions;

  /// Recent frames, oldest first.
  final List<List<int>> frames;

  /// How many frames fill the width.
  final int capacity;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Live pattern levels',
      child: CustomPaint(
        painter: _LiveGraphPainter(
          functions: functions,
          frames: frames,
          capacity: capacity,
          gridColor: scheme.outlineVariant.withValues(alpha: 0.5),
          labelColor: scheme.onSurfaceVariant,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _LiveGraphPainter extends CustomPainter {
  _LiveGraphPainter({
    required this.functions,
    required this.frames,
    required this.capacity,
    required this.gridColor,
    required this.labelColor,
  });

  final List<String> functions;
  final List<List<int>> frames;
  final int capacity;
  final Color gridColor;
  final Color labelColor;

  static const _labelWidth = 34.0;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTRB(_labelWidth, 4, size.width, size.height - 4);

    // Grid at 0, 25, 50, 75 and 100%, with labels on the left.
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final pct in const [0, 25, 50, 75, 100]) {
      final y = plot.bottom - plot.height * pct / 100;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      final label = TextPainter(
        text: TextSpan(
          text: '$pct%',
          style: TextStyle(color: labelColor, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(0, y - label.height / 2));
    }

    if (frames.isEmpty || capacity < 2) return;
    final step = plot.width / (capacity - 1);
    // Newest frame sits at the right edge; older frames scroll left.
    double xFor(int i) => plot.right - (frames.length - 1 - i) * step;
    double yFor(int c, List<int> f) => plot.bottom - plot.height * channelFraction(functions[c], f[c]).clamp(0.0, 1.0);

    for (var c = 0; c < functions.length; c++) {
      final color = graphChannelColor(c);
      final line = Path()..moveTo(xFor(0), yFor(c, frames[0]));
      for (var i = 1; i < frames.length; i++) {
        // Levels are held for a whole step, so draw a step, not a slope.
        line
          ..lineTo(xFor(i), yFor(c, frames[i - 1]))
          ..lineTo(xFor(i), yFor(c, frames[i]));
      }

      // Soft fill under the first channel only, so overlapping lines stay readable.
      if (c == 0) {
        final fill = Path.from(line)
          ..lineTo(xFor(frames.length - 1), plot.bottom)
          ..lineTo(xFor(0), plot.bottom)
          ..close();
        canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.15));
      }
      canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round,
      );
      // Dot on the newest value.
      canvas.drawCircle(Offset(xFor(frames.length - 1), yFor(c, frames.last)), 4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_LiveGraphPainter old) =>
      old.frames != frames ||
      old.capacity != capacity ||
      old.gridColor != gridColor ||
      old.functions.length != functions.length;
}
