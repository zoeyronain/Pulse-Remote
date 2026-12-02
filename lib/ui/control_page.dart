import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ble/motor_modulation.dart';
import '../ble/toy_connection.dart';
import '../ble/toy_manager.dart';
import '../protocol/lovense_protocol.dart';
import 'motor_actions.dart';
import 'motor_channel_card.dart';
import 'motor_dashboard_screen.dart';
import 'touch_pad.dart';

/// Live control: a touch pad that drives every target toy, plus per-motor
/// sliders for each connected toy.
class ControlPage extends StatelessWidget {
  const ControlPage({super.key});

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ToyManager>();
    final ready = manager.readyToys;
    if (ready.isEmpty) {
      return const Center(child: Text('Connect a toy on the Toys tab to control it.'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Text('Control', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        if (ready.length > 1) const TargetChips(),
        const SizedBox(height: 8),
        SizedBox(
          height: 260,
          child: TouchPad(
            hint: 'Slide up for more, lift to stop',
            onChanged: manager.drive,
            onReleased: () => manager.drive(0),
          ),
        ),
        const SizedBox(height: 16),
        for (final toy in ready) _ToySliders(toy: toy),
      ],
    );
  }
}

/// Chips that choose which toys the pad and patterns drive.
class TargetChips extends StatelessWidget {
  const TargetChips({super.key});

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ToyManager>();
    return Wrap(
      spacing: 8,
      children: [
        FilterChip(
          label: const Text('All toys'),
          selected: manager.targets.isEmpty,
          onSelected: (_) => manager.clearTargets(),
        ),
        for (final t in manager.readyToys)
          FilterChip(
            label: Text(t.displayName),
            selected: manager.targets.contains(t.id),
            onSelected: (_) => manager.toggleTarget(t.id),
          ),
      ],
    );
  }
}

/// One toy's motors: mode, link and master controls, then a
/// [MotorChannelCard] per motor.
class _ToySliders extends StatelessWidget {
  const _ToySliders({required this.toy});
  final ToyConnection toy;

  @override
  Widget build(BuildContext context) {
    final outputs = toy.model.outputs;
    final scheme = Theme.of(context).colorScheme;
    final ready = toy.status == ToyStatus.ready;
    final shown = toy.displayPercents;
    final modulating = toy.mode != MotorPatternMode.manual;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Row(
              children: [
                Expanded(child: Text(toy.displayName, style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                  tooltip: 'Open full-screen controls',
                  icon: const Icon(Icons.open_in_full),
                  onPressed: () => openMotorDashboard(context, toy),
                ),
                if (toy.battery != null) Text('${toy.battery}% battery', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          SegmentedButton<MotorPatternMode>(
            segments: [for (final m in MotorPatternMode.values) ButtonSegment(value: m, label: Text(m.label))],
            selected: {toy.mode},
            showSelectedIcon: false,
            onSelectionChanged: ready ? (s) => toy.setMode(s.first) : null,
          ),
          if (modulating)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                'Sliders set each motor\'s maximum. Set one to OFF to return to manual.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (toy.isMultiChannel) ...[
            MotorHint(toy: toy),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: const Text('Link motors'),
              subtitle: Text(modulating ? 'Move together, in step' : 'Every slider moves all motors'),
              value: toy.linked,
              onChanged: ready ? toy.setLinked : null,
            ),
            MotorChannelCard(
              label: modulating ? 'All motors (max)' : 'All motors',
              value: (shown.reduce((a, b) => a > b ? a : b)).toDouble(),
              onWriteBle: toy.setMasterPercent,
              accentColor: scheme.tertiary,
              enabled: ready,
            ),
          ],
          for (var i = 0; i < outputs.length; i++)
            MotorChannelCard(
              label: modulating ? '${toy.motorLabel(i)} (max)' : toy.motorLabel(i),
              // Cards work in 0..100%; the toy maps that to its own steps (0..20, or 0..3 for the pump).
              value: shown[i].toDouble(),
              onWriteBle: (percent) => toy.setChannelPercent(i, percent),
              // Vibration uses the theme accent; other motors get the secondary colour.
              accentColor: outputs[i].kind == OutputKind.vibrate ? null : scheme.secondary,
              enabled: ready,
              trailing: MotorActions(toy: toy, index: i),
            ),
        ],
      ),
    );
  }
}
