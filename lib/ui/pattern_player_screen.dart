import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../patterns/pattern.dart';
import '../patterns/pattern_transport.dart';
import 'live_pattern_graph.dart';
import 'pattern_picker.dart';
import 'pattern_preview.dart' show formatPatternDuration;

/// Opens the full-screen player for [transport] (this phone, a partner, or
/// remote play). With [start], plays that pattern first.
Future<void> openPatternPlayer(BuildContext context, PatternTransport transport, {Pattern? start}) {
  if (start != null) transport.play(start);
  return Navigator.of(context).push(MaterialPageRoute(builder: (_) => PatternPlayerScreen(transport: transport)));
}

/// Name for a playback speed: "Normal", "0.5×", "1.25×"…
String speedLabel(double speed) => speed == 1 ? 'Normal' : '${_trim(speed)}×';

String _trim(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

/// Pattern play: a live graph, title, speed, seek bar, and loop, skip,
/// play/pause and pattern list buttons.
class PatternPlayerScreen extends StatefulWidget {
  const PatternPlayerScreen({super.key, required this.transport});
  final PatternTransport transport;

  /// How far the skip buttons jump.
  static const skip = Duration(seconds: 15);

  /// How much of the pattern the graph shows.
  static const graphWindow = Duration(seconds: 10);

  @override
  State<PatternPlayerScreen> createState() => _PatternPlayerScreenState();
}

class _PatternPlayerScreenState extends State<PatternPlayerScreen> {
  /// Slider position while dragging; seeking happens when it's let go.
  double? _drag;

  PatternTransport get _t => widget.transport;

  Future<void> _choose() async {
    final p = await showPatternPicker(context);
    if (p == null || !mounted) return;
    if (!_t.play(p)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Can\'t play right now. Check the toys are connected.')));
    }
  }

  void _skip(int direction) {
    final p = _t.pattern;
    if (p == null) return;
    final frames = PatternPlayerScreen.skip.inMilliseconds ~/ p.stepMs;
    _t.seekTo((_t.position + direction * frames).clamp(0, p.frames.length - 1));
  }

  void _playPause() {
    HapticFeedback.selectionClick();
    if (_t.pattern == null) {
      _choose();
    } else if (_t.paused) {
      _t.resume();
    } else {
      _t.pause();
    }
  }

  Future<void> _pickSpeed() async {
    final chosen = await showModalBottomSheet<double>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Speed', style: Theme.of(c).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final s in PatternPlayer.speeds)
              ListTile(
                title: Text(speedLabel(s)),
                trailing: s == _t.speed ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, s),
              ),
          ],
        ),
      ),
    );
    if (chosen != null) _t.setSpeed(chosen);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _t,
      builder: (context, _) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final p = _t.pattern;
        final last = p == null ? 0 : p.frames.length - 1;
        final pos = p == null ? 0 : _t.position.clamp(0, last);
        final shownPos = _drag != null && p != null ? (_drag! * last).round() : pos;
        final elapsed = p == null ? Duration.zero : Duration(milliseconds: shownPos * p.stepMs);
        final remaining = p == null ? Duration.zero : p.duration - elapsed;

        // The graph: the last few seconds up to the playhead.
        final capacity = p == null
            ? 2
            : (PatternPlayerScreen.graphWindow.inMilliseconds / p.stepMs).ceil().clamp(2, 600);
        final window = p == null ? const <List<int>>[] : p.frames.sublist(max(0, pos - capacity + 1), pos + 1);
        final playing = p != null && !_t.paused;

        return Scaffold(
          appBar: AppBar(
            centerTitle: true,
            title: Column(
              children: [
                const Text('Pattern play'),
                Text(_t.label, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
            actions: [
              if (p != null)
                IconButton(tooltip: 'Stop pattern', icon: const Icon(Icons.stop_circle_outlined), onPressed: _t.stop),
            ],
          ),
          body: ListView(
            children: [
              Container(
                height: 240,
                color: scheme.surfaceContainerLowest,
                padding: const EdgeInsets.fromLTRB(8, 16, 16, 16),
                child: p == null
                    ? Center(
                        child: Text('Nothing playing', style: TextStyle(color: scheme.onSurfaceVariant)),
                      )
                    : LivePatternGraph(functions: p.functions, frames: window, capacity: capacity),
              ),
              if (p != null && p.functions.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                  child: Wrap(
                    spacing: 16,
                    children: [
                      for (var c = 0; c < p.functions.length; c++)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: graphChannelColor(c), shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 6),
                            Text(p.functions[c], style: theme.textTheme.labelMedium),
                          ],
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p?.name ?? 'Choose a pattern',
                      style: theme.textTheme.headlineSmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (p?.author != null || p?.toy != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          [if (p!.author != null) p.author!, if (p.toy != null) p.toy!].join(' · '),
                          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    const SizedBox(height: 16),
                    InkWell(
                      onTap: _pickSpeed,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Text('Speed', style: theme.textTheme.titleSmall),
                            Text(
                              ' · ${speedLabel(_t.speed)}',
                              style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                            const Spacer(),
                            const Icon(Icons.more_horiz),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Slider(
                  value: p == null || last == 0 ? 0 : (_drag ?? pos / last),
                  onChanged: p == null || last == 0 ? null : (v) => setState(() => _drag = v),
                  onChangeEnd: p == null || last == 0
                      ? null
                      : (v) {
                          _t.seekTo((v * last).round());
                          setState(() => _drag = null);
                        },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    Text(formatPatternDuration(elapsed), style: _tabular(theme)),
                    const Spacer(),
                    Text('-${formatPatternDuration(remaining)}', style: _tabular(theme)),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    _RoundButton(
                      tooltip: _t.loop ? 'Looping (tap for once)' : 'Play once (tap to loop)',
                      icon: _t.loop ? Icons.repeat_on : Icons.repeat,
                      selected: _t.loop,
                      onPressed: () => _t.setLoop(!_t.loop),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        height: 64,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(32),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              tooltip: 'Back 15 seconds',
                              iconSize: 32,
                              icon: const Icon(Icons.fast_rewind),
                              onPressed: p == null ? null : () => _skip(-1),
                            ),
                            IconButton(
                              tooltip: playing ? 'Pause' : 'Play',
                              iconSize: 40,
                              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                              onPressed: p == null && !_t.canPlay ? null : _playPause,
                            ),
                            IconButton(
                              tooltip: 'Forward 15 seconds',
                              iconSize: 32,
                              icon: const Icon(Icons.fast_forward),
                              onPressed: p == null ? null : () => _skip(1),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    _RoundButton(
                      tooltip: 'Choose a pattern',
                      icon: Icons.queue_music,
                      onPressed: _t.canPlay ? _choose : null,
                    ),
                  ],
                ),
              ),
              if (!_t.canPlay && p == null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'No toys are ready to play on yet.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }

  TextStyle? _tabular(ThemeData theme) => theme.textTheme.bodySmall?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.tooltip, required this.icon, required this.onPressed, this.selected = false});
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 64,
      height: 64,
      child: IconButton(
        tooltip: tooltip,
        iconSize: 28,
        style: IconButton.styleFrom(
          backgroundColor: selected ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          foregroundColor: selected ? scheme.onPrimaryContainer : scheme.onSurface,
        ),
        icon: Icon(icon),
        onPressed: onPressed,
      ),
    );
  }
}

/// A card for the Partner and Remote play screens: what's playing (with a
/// small live graph), play/pause, and buttons to choose a pattern or open
/// the full player.
class PatternPlayerCard extends StatelessWidget {
  const PatternPlayerCard({super.key, required this.transport, required this.description, this.note});
  final PatternTransport transport;
  final String description;

  /// Extra line under the description, e.g. why it can't play.
  final String? note;

  Future<void> _playNew(BuildContext context) async {
    final p = await showPatternPicker(context);
    if (p == null || !context.mounted) return;
    if (!transport.play(p)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Couldn\'t play that pattern.')));
      return;
    }
    await openPatternPlayer(context, transport);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: transport,
      builder: (context, _) {
        final p = transport.pattern;
        final pos = p == null ? 0 : transport.position.clamp(0, p.frames.length - 1);
        final capacity = p == null
            ? 2
            : (PatternPlayerScreen.graphWindow.inMilliseconds / p.stepMs).ceil().clamp(2, 600);
        return Card(
          margin: const EdgeInsets.symmetric(vertical: 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Patterns', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(description, style: theme.textTheme.bodySmall),
                if (note != null) ...[
                  const SizedBox(height: 4),
                  Text(note!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                ],
                if (p != null) ...[
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () => openPatternPlayer(context, transport),
                    borderRadius: BorderRadius.circular(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: 80,
                          child: LivePatternGraph(
                            functions: p.functions,
                            frames: p.frames.sublist(max(0, pos - capacity + 1), pos + 1),
                            capacity: capacity,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            IconButton.filledTonal(
                              tooltip: transport.paused ? 'Play' : 'Pause',
                              icon: Icon(transport.paused ? Icons.play_arrow : Icons.pause),
                              onPressed: transport.paused ? transport.resume : transport.pause,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    p.name,
                                    style: theme.textTheme.titleSmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    '${formatPatternDuration(Duration(milliseconds: pos * p.stepMs))} / '
                                    '${formatPatternDuration(p.duration)} · ${speedLabel(transport.speed)}'
                                    '${transport.loop ? ' · loops' : ''}',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: transport.canPlay ? () => _playNew(context) : null,
                      icon: const Icon(Icons.playlist_play),
                      label: Text(p == null ? 'Play a pattern' : 'Play another'),
                    ),
                    if (p != null) ...[
                      OutlinedButton.icon(
                        onPressed: () => openPatternPlayer(context, transport),
                        icon: const Icon(Icons.open_in_full),
                        label: const Text('Open player'),
                      ),
                      OutlinedButton.icon(
                        onPressed: transport.stop,
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop pattern'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
