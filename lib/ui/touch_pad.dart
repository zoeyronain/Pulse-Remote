import 'package:material_ui/material_ui.dart';

/// A pad where finger height sets intensity (bottom = 0, top = 1).
class TouchPad extends StatefulWidget {
  const TouchPad({super.key, required this.onChanged, this.onReleased, this.hint});

  final ValueChanged<double> onChanged;
  final VoidCallback? onReleased;
  final String? hint;

  @override
  State<TouchPad> createState() => _TouchPadState();
}

class _TouchPadState extends State<TouchPad> {
  double? _level;
  Offset? _touch;

  void _update(Offset local, Size size) {
    final level = (1 - local.dy / size.height).clamp(0.0, 1.0);
    setState(() {
      _level = level;
      _touch = Offset(local.dx.clamp(0, size.width), local.dy.clamp(0, size.height));
    });
    widget.onChanged(level);
  }

  void _release() {
    setState(() {
      _level = null;
      _touch = null;
    });
    widget.onReleased?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final level = _level ?? 0;
        return GestureDetector(
          onPanDown: (d) => _update(d.localPosition, size),
          onPanUpdate: (d) => _update(d.localPosition, size),
          onPanEnd: (_) => _release(),
          onPanCancel: _release,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Stack(
              children: [
                Container(color: scheme.surfaceContainerHighest),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 80),
                    height: size.height * level,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [scheme.primary.withValues(alpha: 0.35), scheme.primary.withValues(alpha: 0.9)],
                      ),
                    ),
                  ),
                ),
                if (_touch != null)
                  Positioned(
                    left: _touch!.dx - 28,
                    top: _touch!.dy - 28,
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.onPrimary.withValues(alpha: 0.25),
                        border: Border.all(color: scheme.onPrimary, width: 2),
                      ),
                    ),
                  ),
                Positioned(
                  left: 16,
                  top: 12,
                  child: Text('${(level * 100).round()}%', style: Theme.of(context).textTheme.headlineSmall),
                ),
                if (_level == null && widget.hint != null)
                  Center(
                    child: Text(widget.hint!, style: TextStyle(color: scheme.onSurfaceVariant)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
