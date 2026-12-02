import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'theme_controller.dart';

Future<void> openAppearance(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AppearancePage()));

/// Pick the app's colours: style, accent (preset or custom), light/dark, pure black.
class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.watch<ThemeController>();
    final theme = Theme.of(context);
    final accentStyle = t.theme == AppTheme.accent;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Appearance'),
        actions: [TextButton(onPressed: t.reset, child: const Text('Reset'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text('Style', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<AppTheme>(
            showSelectedIcon: false,
            segments: [for (final s in AppTheme.values) ButtonSegment(value: s, label: Text(s.label))],
            selected: {t.theme},
            onSelectionChanged: (s) => t.select(s.first),
          ),
          if (!accentStyle)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Motor control is a fixed dark look with cyan accents. Pick an accent below to switch back.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 24),
          Text('Accent colour', style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final e in accentPresets.entries)
                _Swatch(
                  color: presetSwatch(e.value),
                  label: e.key,
                  selected: accentStyle && t.preset == e.key,
                  onTap: () => t.selectPreset(e.key),
                ),
              _Swatch(
                color: t.customColor,
                label: 'Custom',
                selected: accentStyle && t.customColor != null,
                onTap: () async {
                  final picked = await pickColor(context, t.accentColor);
                  if (picked != null) await t.selectCustom(picked);
                },
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Brightness', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
              ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
              ButtonSegment(value: ThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
            ],
            selected: {t.themeMode},
            onSelectionChanged: accentStyle ? (s) => t.setMode(s.first) : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Pure black background'),
            subtitle: const Text('In dark mode. Saves battery on OLED screens.'),
            value: t.trueBlack,
            onChanged: accentStyle && t.mode != ThemeMode.light ? t.setTrueBlack : null,
          ),
          const SizedBox(height: 16),
          const _Preview(),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.label, required this.selected, required this.onTap});

  /// Null shows a rainbow "pick your own" swatch.
  final Color? color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color;
    final onC = c == null || ThemeData.estimateBrightnessForColor(c) == Brightness.dark ? Colors.white : Colors.black;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label accent',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: SizedBox(
          width: 64,
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c,
                  gradient: c == null
                      ? const SweepGradient(
                          colors: [
                            Colors.red,
                            Colors.yellow,
                            Colors.green,
                            Colors.cyan,
                            Colors.blue,
                            Colors.purple,
                            Colors.red,
                          ],
                        )
                      : null,
                  border: Border.all(
                    color: selected ? scheme.onSurface : scheme.outlineVariant,
                    width: selected ? 3 : 1,
                  ),
                ),
                child: selected
                    ? Icon(Icons.check, color: onC)
                    : (c == null ? const Icon(Icons.colorize, color: Colors.white) : null),
              ),
              const SizedBox(height: 4),
              Text(label, style: Theme.of(context).textTheme.labelSmall, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small sample so you can see the colours before leaving.
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Preview', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Slider(value: 0.6, onChanged: (_) {}),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(onPressed: () {}, child: const Text('Play')),
                FilledButton.tonal(onPressed: () {}, child: const Text('Tonal')),
                OutlinedButton(onPressed: () {}, child: const Text('Outline')),
                const Chip(label: Text('HUSH')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Simple colour picker: hue, saturation and brightness sliders plus a hex
/// code. Returns null when cancelled.
Future<Color?> pickColor(BuildContext context, Color initial) => showDialog<Color>(
  context: context,
  builder: (_) => _ColorPickerDialog(initial: initial),
);

class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({required this.initial});
  final Color initial;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final _hex = TextEditingController(text: hexOf(widget.initial));

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _set(HSVColor v) => setState(() {
    _hsv = v;
    _hex.text = hexOf(v.toColor());
  });

  @override
  Widget build(BuildContext context) {
    final color = _hsv.toColor();
    return AlertDialog(
      title: const Text('Custom colour'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 56,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
            ),
            const SizedBox(height: 12),
            _GradientSlider(
              label: 'Hue',
              value: _hsv.hue / 360,
              colors: [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor()],
              onChanged: (v) => _set(_hsv.withHue(v * 360)),
            ),
            _GradientSlider(
              label: 'Saturation',
              value: _hsv.saturation,
              colors: [_hsv.withSaturation(0).toColor(), _hsv.withSaturation(1).toColor()],
              onChanged: (v) => _set(_hsv.withSaturation(v)),
            ),
            _GradientSlider(
              label: 'Brightness',
              value: _hsv.value,
              colors: [Colors.black, _hsv.withValue(1).toColor()],
              onChanged: (v) => _set(_hsv.withValue(v)),
            ),
            TextField(
              controller: _hex,
              decoration: const InputDecoration(labelText: 'Hex code', prefixText: '#'),
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: (v) {
                final c = colorFromHex(v);
                if (c != null) setState(() => _hsv = HSVColor.fromColor(c));
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, color), child: const Text('Use colour')),
      ],
    );
  }
}

class _GradientSlider extends StatelessWidget {
  const _GradientSlider({required this.label, required this.value, required this.colors, required this.onChanged});
  final String label;
  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 12,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                gradient: LinearGradient(colors: colors),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 0,
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: Colors.white,
                overlayColor: Colors.white24,
                showValueIndicator: ShowValueIndicator.never,
              ),
              child: Slider(
                value: value.clamp(0.0, 1.0),
                onChanged: onChanged,
                semanticFormatterCallback: (v) => '$label ${(v * 100).round()}%',
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

/// `RRGGBB` for [c].
String hexOf(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

/// Parses `RRGGBB` (with or without `#`); null if it isn't six hex digits.
Color? colorFromHex(String text) {
  final t = text.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(t)) return null;
  return Color(0xFF000000 | int.parse(t, radix: 16));
}
