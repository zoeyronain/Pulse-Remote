import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ble/toy_manager.dart';
import '../patterns/lovense_pattern_format.dart';
import '../patterns/pattern.dart';
import '../patterns/playback_history.dart';
import '../patterns/pattern_store.dart';
import 'control_page.dart';
import 'live_pattern_graph.dart';
import 'lovense_app_import_page.dart';
import 'motor_control_theme.dart';
import 'pattern_player_screen.dart';
import 'pattern_preview.dart';
import 'touch_pad.dart';

class PatternsPage extends StatefulWidget {
  const PatternsPage({super.key});

  @override
  State<PatternsPage> createState() => _PatternsPageState();
}

class _PatternsPageState extends State<PatternsPage> {
  /// Library filter: null shows every device, '' shows "any toy" patterns.
  String? _toyFilter;

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ToyManager>();
    final store = context.watch<PatternStore>();
    final playing = manager.player.current;
    final connected = {for (final t in manager.readyToys) t.model.name.toLowerCase()};

    // Library devices with counts, connected toys first, then most patterns.
    final shown = store.visibleLibrary;
    final counts = <String, int>{};
    for (final p in shown) {
      counts.update(p.toy ?? '', (n) => n + 1, ifAbsent: () => 1);
    }
    final devices = counts.keys.toList()
      ..sort((a, b) {
        final ca = connected.contains(a.toLowerCase()) ? 0 : 1;
        final cb = connected.contains(b.toLowerCase()) ? 0 : 1;
        if (ca != cb) return ca - cb;
        if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
        return counts[b]!.compareTo(counts[a]!);
      });
    // A chip for a toy that's no longer shown falls back to all.
    final filter = counts.containsKey(_toyFilter) ? _toyFilter : null;
    final library = filter == null ? shown : shown.where((p) => (p.toy ?? '') == filter).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Row(
          children: [
            Expanded(child: Text('Patterns', style: Theme.of(context).textTheme.headlineMedium)),
            PopupMenuButton<void Function(BuildContext)>(
              tooltip: 'Import patterns',
              icon: const Icon(Icons.file_download_outlined),
              onSelected: (action) => action(context),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: openLovenseAppImport,
                  child: ListTile(
                    leading: Icon(Icons.phone_android),
                    title: Text('From Lovense app'),
                    subtitle: Text('Saved patterns, with names'),
                  ),
                ),
                PopupMenuItem(
                  value: importPatterns,
                  child: ListTile(
                    leading: Icon(Icons.description_outlined),
                    title: Text('From files'),
                    subtitle: Text('Pattern files or a JSON export'),
                  ),
                ),
              ],
            ),
            FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RecordPatternPage())),
              icon: const Icon(Icons.fiber_manual_record),
              label: const Text('Create'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _MyToysBar(store: store),
        const SizedBox(height: 8),
        if (!manager.canPlay)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Connect a toy to play patterns. You can still create them now.'),
          )
        else if (manager.readyToys.length > 1)
          const TargetChips(),
        NowPlayingCard(history: manager.history, onStop: manager.stopPattern),
        if (store.recorded.isNotEmpty) ...[
          const _Header('My patterns'),
          for (final p in store.recorded) _PatternTile(pattern: p, playing: identical(p, playing)),
        ],
        if (store.imported.isNotEmpty) ...[
          _Header(
            'Imported (${store.visibleImported.length})',
            action: TextButton(onPressed: () => _confirmRemoveImported(context), child: const Text('Remove all')),
          ),
          for (final p in store.visibleImported) _PatternTile(pattern: p, playing: identical(p, playing)),
        ],
        if (store.library.isNotEmpty) ...[
          _Header('Lovense library (${library.length})'),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final d in <String?>[null, ...devices])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      avatar: d != null && connected.contains(d.toLowerCase())
                          ? Icon(Icons.bluetooth_connected, size: 18, color: HardwareStatusTheme.of(context).connected)
                          : null,
                      label: Text(d == null ? 'All' : '${d.isEmpty ? 'Any toy' : d} (${counts[d]})'),
                      selected: filter == d,
                      onSelected: (_) => setState(() => _toyFilter = d),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          for (final p in library) _PatternTile(pattern: p, playing: identical(p, playing)),
        ],
        const _Header('Built-in'),
        for (final p in store.builtIn) _PatternTile(pattern: p, playing: identical(p, playing)),
      ],
    );
  }
}

/// Lets the user pick Lovense pattern files (a JSON export or `.pat` files)
/// and saves the patterns on the device.
Future<void> importPatterns(BuildContext context) async {
  final store = context.read<PatternStore>();
  final messenger = ScaffoldMessenger.of(context);
  final List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(dialogTitle: 'Import Lovense patterns');
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Could not open the file picker: $e')));
    return;
  }
  if (files.isEmpty) return;

  final found = <Pattern>[];
  var skipped = 0;
  final failed = <String>[];
  for (final f in files) {
    try {
      final text = await f.xFile.readAsString();
      final base = f.name.contains('.') ? f.name.substring(0, f.name.lastIndexOf('.')) : f.name;
      final r = LovensePatternFormat.importText(text, fallbackName: LovensePatternFormat.prettyName(base));
      found.addAll(r.patterns);
      skipped += r.skipped;
    } catch (_) {
      failed.add(f.name);
    }
  }
  final added = await store.importPatterns(found);
  final dupes = found.length - added;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        [
          'Imported $added pattern${added == 1 ? '' : 's'}',
          if (dupes > 0) '$dupes already saved',
          if (skipped > 0) '$skipped empty or unreadable',
          if (failed.isNotEmpty) 'could not read ${failed.join(', ')}',
        ].join(' · '),
      ),
    ),
  );
}

Future<void> _confirmRemoveImported(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Remove all imported patterns?'),
      content: const Text('Your recorded patterns are kept. You can import the file again later.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
      ],
    ),
  );
  if (ok == true && context.mounted) {
    final manager = context.read<ToyManager>();
    if (manager.player.current?.source == PatternSource.imported) manager.stopPattern();
    await context.read<PatternStore>().deleteImported();
  }
}

/// Readable name for a Lovense pattern channel code.
String patternFunctionLabel(String f) => switch (f) {
  'v' => 'vibe',
  'v1' || 'v2' || 'v3' => 'vibe ${f.substring(1)}',
  'r' => 'rotate',
  'p' => 'pump',
  't' || 'pos' => 'thrust',
  'o' => 'oscillate',
  's' => 'suction',
  'f' => 'finger',
  _ => f,
};

/// Live view of the playing pattern: a scrolling graph of recent levels, the
/// whole pattern with a playhead, and current levels. Hidden when idle.
class NowPlayingCard extends StatelessWidget {
  const NowPlayingCard({super.key, required this.history, required this.onStop});

  final PlaybackHistory history;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: history,
      builder: (context, _) {
        final pattern = history.pattern;
        final frames = history.frames;
        if (pattern == null || frames.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final current = frames.last;
        final elapsed = (history.position + 1) * pattern.stepMs / 1000;
        final total = pattern.duration.inMilliseconds / 1000;

        return Card(
          margin: const EdgeInsets.only(top: 12, bottom: 4),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.graphic_eq, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Now playing', style: theme.textTheme.labelMedium),
                          Text(
                            pattern.name,
                            style: theme.textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Open player',
                      icon: const Icon(Icons.open_in_full),
                      onPressed: () => openPatternPlayer(context, ManagerPatternTransport(context.read<ToyManager>())),
                    ),
                    IconButton.filledTonal(tooltip: 'Stop pattern', icon: const Icon(Icons.stop), onPressed: onStop),
                  ],
                ),
                const SizedBox(height: 12),
                // Current level per channel, coloured like its line.
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    for (var c = 0; c < pattern.functions.length; c++)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(color: graphChannelColor(c), shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${patternFunctionLabel(pattern.functions[c])} '
                            '${(channelFraction(pattern.functions[c], current[c]) * 100).round()}%',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 150,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: LivePatternGraph(functions: pattern.functions, frames: frames, capacity: history.capacity),
                  ),
                ),
                const SizedBox(height: 12),
                // Whole pattern with a playhead.
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: SizedBox(
                    height: 28,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final x = box.maxWidth * (history.position + 0.5) / pattern.frames.length;
                        return Stack(
                          children: [
                            Positioned.fill(
                              child: Waveform(
                                steps: pattern.steps,
                                color: theme.colorScheme.primary.withValues(alpha: 0.45),
                              ),
                            ),
                            Positioned(
                              left: x.clamp(0.0, box.maxWidth - 2),
                              top: 0,
                              bottom: 0,
                              child: Container(width: 2, color: theme.colorScheme.onSurface),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '${_time(elapsed)} / ${_time(total)} · loops',
                    style: theme.textTheme.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _time(double seconds) {
    final s = seconds.round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text, {this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Row(
      children: [
        Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
        ?action,
      ],
    ),
  );
}

class _PatternTile extends StatelessWidget {
  const _PatternTile({required this.pattern, required this.playing});
  final Pattern pattern;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final manager = context.read<ToyManager>();
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isConnected = manager.canPlay;
    final toy = pattern.toy;
    final fitsConnected = toy != null && manager.readyToys.any((t) => t.model.name.toLowerCase() == toy.toLowerCase());
    final showToy = toy != null || pattern.source == PatternSource.library || pattern.source == PatternSource.imported;
    final peaks = patternPeaks(pattern);

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: playing ? accent : theme.colorScheme.outlineVariant, width: playing ? 1.5 : 1.0),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: isConnected
            ? () {
                HapticFeedback.selectionClick();
                playing ? manager.stopPattern() : manager.playPattern(pattern);
              }
            : null,
        onLongPress: pattern.builtIn ? null : () => _confirmDelete(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: playing ? accent : theme.colorScheme.surfaceContainerHighest,
                    child: Icon(
                      playing ? Icons.stop : Icons.play_arrow,
                      color: playing ? theme.colorScheme.onPrimary : accent,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pattern.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (showToy)
                              Tooltip(
                                message: toy == null
                                    ? 'Not made for a specific toy, so it plays on any toy'
                                    : fitsConnected
                                    ? 'Made for $toy, which is connected'
                                    : 'Made for $toy',
                                child: MetaTag(
                                  (toy ?? 'Any toy').toUpperCase(),
                                  highlight: fitsConnected ? HardwareStatusTheme.of(context).connected : null,
                                ),
                              ),
                            MetaTag(formatPatternDuration(pattern.duration)),
                            MetaTag('${pattern.stepMs}ms'),
                            if (pattern.functions.length > 1 || pattern.functions.first != 'v')
                              MetaTag(pattern.functions.map(patternFunctionLabel).join(' + ')),
                            if (pattern.author case final a?) MetaTag('by $a'),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!playing)
                PatternPreviewBars(peaks: peaks, color: accent.withValues(alpha: 0.45))
              else
                // Only the playing card redraws on each step.
                ListenableBuilder(
                  listenable: manager.history,
                  builder: (context, _) {
                    final progress = manager.player.progress;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PatternPreviewBars(peaks: peaks, color: accent, progress: progress),
                        const SizedBox(height: 6),
                        // Live scrub bar while the pattern plays
                        SliderTheme(
                          data: theme.sliderTheme.copyWith(
                            trackHeight: 4,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                            showValueIndicator: ShowValueIndicator.never,
                          ),
                          child: Slider(
                            value: progress.clamp(0.0, 1.0),
                            semanticFormatterCallback: (v) =>
                                '${formatPatternDuration(pattern.duration * v)} of ${formatPatternDuration(pattern.duration)}',
                            onChanged: isConnected ? manager.seekPattern : null,
                          ),
                        ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "${pattern.name}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      final manager = context.read<ToyManager>();
      if (playing) manager.stopPattern();
      await context.read<PatternStore>().delete(pattern);
    }
  }
}

/// Bar chart of a pattern's steps.
class Waveform extends StatelessWidget {
  const Waveform({super.key, required this.steps, required this.color});
  final List<int> steps;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _WavePainter(steps, color));
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.steps, this.color);
  final List<int> steps;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (steps.isEmpty) return;
    final paint = Paint()..color = color;
    final w = size.width / steps.length;
    for (var i = 0; i < steps.length; i++) {
      final h = size.height * (steps[i] / Pattern.maxLevel).clamp(0.04, 1.0);
      canvas.drawRect(Rect.fromLTWH(i * w, size.height - h, (w - 1).clamp(0.5, w), h), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.steps != steps || old.color != color;
}

/// Records a custom pattern from the touch pad, live on connected toys.
class RecordPatternPage extends StatefulWidget {
  const RecordPatternPage({super.key});

  @override
  State<RecordPatternPage> createState() => _RecordPatternPageState();
}

class _RecordPatternPageState extends State<RecordPatternPage> {
  final _recorder = PatternRecorder();
  List<int> _steps = [];

  @override
  void dispose() {
    _recorder.stop();
    super.dispose();
  }

  void _toggle() {
    if (_recorder.isRecording) {
      _recorder.stop();
      setState(() => _steps = _recorder.steps);
    } else {
      context.read<ToyManager>().stopPattern();
      _recorder.start(
        onSample: () {
          if (!mounted) return;
          setState(() => _steps = _recorder.steps);
        },
      );
      setState(() {});
    }
  }

  Future<void> _save() async {
    final store = context.read<PatternStore>();
    final controller = TextEditingController(text: 'My pattern ${store.custom.length + 1}');
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Name your pattern'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    await store.add(Pattern(name: name, steps: _steps, stepMs: _recorder.stepMs));
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final manager = context.read<ToyManager>();
    final recording = _recorder.isRecording;
    final seconds = _steps.length * _recorder.stepMs / 1000;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Create pattern'),
        actions: [TextButton(onPressed: !recording && _steps.isNotEmpty ? _save : null, child: const Text('Save'))],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              recording
                  ? 'Recording ${seconds.toStringAsFixed(1)} s (max ${_recorder.maxDuration.inSeconds} s)'
                  : _steps.isEmpty
                  ? 'Tap record, then slide on the pad. Connected toys follow along.'
                  : 'Recorded ${seconds.toStringAsFixed(1)} s. Save it or record again.',
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 60,
              width: double.infinity,
              child: Waveform(steps: _steps, color: Theme.of(context).colorScheme.primary),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TouchPad(
                hint: recording ? 'Slide to draw' : null,
                onChanged: (v) {
                  _recorder.level = v;
                  manager.drive(v);
                },
                onReleased: () {
                  _recorder.level = 0;
                  manager.drive(0);
                },
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _toggle,
              icon: Icon(recording ? Icons.stop : Icons.fiber_manual_record),
              label: Text(recording ? 'Stop recording' : (_steps.isEmpty ? 'Record' : 'Record again')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lets you pick which toys' library patterns to show.
/// The My toys button and what it's filtering, at the top of the page.
class _MyToysBar extends StatelessWidget {
  const _MyToysBar({required this.store});
  final PatternStore store;

  @override
  Widget build(BuildContext context) {
    final picked = store.toys.where((t) => store.myToys.contains(t.toLowerCase())).toList();
    final hidden =
        store.library.length - store.visibleLibrary.length + store.imported.length - store.visibleImported.length;
    return Row(
      children: [
        OutlinedButton.icon(
          onPressed: () => showMyToysSheet(context),
          icon: const Icon(Icons.tune, size: 18),
          label: Text(picked.isEmpty ? 'My toys' : 'My toys (${picked.length})'),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            picked.isEmpty
                ? 'Showing patterns for every toy.'
                : 'Showing ${picked.join(', ')}${store.includeAnyToy ? ' and any-toy patterns' : ''}'
                      '${hidden > 0 ? ' · $hidden hidden' : ''}.',
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

Future<void> showMyToysSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => const _MyToysSheet(),
);

class _MyToysSheet extends StatefulWidget {
  const _MyToysSheet();

  @override
  State<_MyToysSheet> createState() => _MyToysSheetState();
}

class _MyToysSheetState extends State<_MyToysSheet> {
  late final PatternStore _store = context.read<PatternStore>();
  late final Set<String> _picked = {..._store.myToys};
  late bool _any = _store.includeAnyToy;

  void _save() => _store.setMyToys(_picked, includeAny: _any);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final counts = _store.toyCounts;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('My toys', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'The Lovense library and imported patterns only show the toys you pick. Your own recordings always '
              'show. Pick none to show every toy. The number is how many patterns each toy has.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final t in _store.toys)
                  FilterChip(
                    label: Text(counts[t] == null ? t : '$t (${counts[t]})'),
                    selected: _picked.contains(t.toLowerCase()),
                    onSelected: (on) {
                      setState(() => on ? _picked.add(t.toLowerCase()) : _picked.remove(t.toLowerCase()));
                      _save();
                    },
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Also show "Any toy" patterns'),
              subtitle: const Text('Patterns not made for a specific toy play on all of them.'),
              value: _any,
              onChanged: _picked.isEmpty
                  ? null
                  : (v) {
                      setState(() => _any = v);
                      _save();
                    },
            ),
            Row(
              children: [
                TextButton(
                  onPressed: _picked.isEmpty
                      ? null
                      : () {
                          setState(_picked.clear);
                          _save();
                        },
                  child: const Text('Show all toys'),
                ),
                const Spacer(),
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
