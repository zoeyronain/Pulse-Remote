import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ble/motor_modulation.dart';
import '../ble/toy_connection.dart';
import 'motor_actions.dart';
import 'motor_channel_card.dart';
import 'motor_control_theme.dart';

/// Opens [MotorDashboardScreen] for [toy].
Future<void> openMotorDashboard(BuildContext context, ToyConnection toy) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => MotorDashboardScreen(toy: toy)));

/// Full-screen controls for one toy: drive mode, linked/master control,
/// one card per motor, and a stop button.
class MotorDashboardScreen extends StatelessWidget {
  const MotorDashboardScreen({super.key, required this.toy});

  final ToyConnection toy;

  static const _channelAccents = [
    Color(0xFF38BDF8), // Cyan-Blue (Motor 1)
    Color(0xFFA78BFA), // Violet (Motor 2)
    Color(0xFF34D399), // Emerald (Motor 3)
    Color(0xFFFB923C), // Amber-Orange (Motor 4)
  ];

  @override
  Widget build(BuildContext context) {
    final statusColors = HardwareStatusTheme.of(context);

    return ListenableBuilder(
      listenable: toy,
      builder: (context, _) {
        final isConnected = toy.status == ToyStatus.ready;
        final motors = toy.model.outputs;
        final speeds = toy.displayPercents;
        final modulating = toy.mode != MotorPatternMode.manual;

        return Scaffold(
          appBar: AppBar(
            title: Text(toy.displayName),
            actions: [
              // 1. Live battery status badge
              if (toy.battery != null)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _BatteryStatusBadge(
                    percent: toy.battery!,
                    isConnected: isConnected,
                    onTap: isConnected ? toy.refreshBattery : null,
                  ),
                ),

              // 2. Live connection status badge
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: _ConnectionStatusBadge(
                  isConnected: isConnected,
                  reconnecting: toy.reconnecting,
                  statusColors: statusColors,
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              // Auto-reconnect banner while the toy is out of reach
              if (!isConnected && toy.reconnecting)
                _Banner(
                  color: statusColors.scanning,
                  leading: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: statusColors.scanning),
                  ),
                  text: 'Connection lost — waiting to auto-reconnect...',
                )
              else if (!isConnected && toy.status != ToyStatus.connecting)
                _Banner(
                  color: statusColors.disconnected,
                  leading: Icon(Icons.link_off, size: 18, color: statusColors.disconnected),
                  text: 'Disconnected.',
                  action: TextButton(onPressed: toy.connect, child: const Text('Reconnect')),
                ),

              // Pattern mode selector (Manual, Pulse, Wave, Ramp)
              _PatternSelectorCard(
                selectedMode: toy.mode,
                enabled: isConnected,
                onModeChanged: (mode) {
                  HapticFeedback.selectionClick();
                  toy.setMode(mode);
                },
              ),

              // Multi-channel link / master card, only on toys with 2+ motors
              if (toy.isMultiChannel) MotorHint(toy: toy),
              if (toy.isMultiChannel)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Link motors'),
                          subtitle: Text(
                            toy.linked ? 'All ${motors.length} motors move in sync' : 'Independent motor control',
                          ),
                          value: toy.linked,
                          onChanged: isConnected ? toy.setLinked : null,
                        ),
                        if (toy.linked) ...[
                          const Divider(height: 24),
                          MotorChannelCard(
                            label: modulating ? 'All motors (Max)' : 'All motors',
                            value: speeds.first.toDouble(),
                            enabled: isConnected,
                            accentColor: const Color(0xFFF472B6),
                            onWriteBle: toy.setMasterPercent,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

              // Individual motor cards, sized from the toy's motor list
              if (!toy.linked || !toy.isMultiChannel)
                ...List.generate(motors.length, (index) {
                  final labelSuffix = modulating ? ' (Max)' : '';
                  return MotorChannelCard(
                    label: '${toy.motorLabel(index)}$labelSuffix',
                    value: speeds[index].toDouble(),
                    enabled: isConnected,
                    accentColor: _channelAccents[index % _channelAccents.length],
                    onWriteBle: (val) => toy.setChannelPercent(index, val),
                    trailing: MotorActions(toy: toy, index: index),
                  );
                }),
            ],
          ),

          // Persistent stop button
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton.icon(
                onPressed: isConnected
                    ? () {
                        HapticFeedback.heavyImpact();
                        toy.stop();
                      }
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: statusColors.emergencyStop,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(54),
                ),
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(toy.isMultiChannel ? 'STOP ALL MOTORS' : 'STOP MOTOR'),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.color, required this.leading, required this.text, this.action});

  final Color color;
  final Widget leading;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(color: color)),
          ),
          ?action,
        ],
      ),
    );
  }
}

class _ConnectionStatusBadge extends StatelessWidget {
  const _ConnectionStatusBadge({required this.isConnected, required this.reconnecting, required this.statusColors});

  final bool isConnected;
  final bool reconnecting;
  final HardwareStatusTheme statusColors;

  @override
  Widget build(BuildContext context) {
    final (badgeColor, text) = isConnected
        ? (statusColors.connected, 'Connected')
        : reconnecting
        ? (statusColors.scanning, 'Reconnecting')
        : (statusColors.disconnected, 'Disconnected');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(color: badgeColor, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _BatteryStatusBadge extends StatelessWidget {
  const _BatteryStatusBadge({required this.percent, required this.isConnected, this.onTap});

  final int percent;
  final bool isConnected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final statusColors = HardwareStatusTheme.of(context);
    final Color color;
    final IconData icon;

    if (!isConnected) {
      color = statusColors.disconnected;
      icon = Icons.battery_unknown;
    } else if (percent <= 20) {
      color = statusColors.emergencyStop;
      icon = Icons.battery_alert;
    } else if (percent <= 50) {
      color = statusColors.scanning;
      icon = Icons.battery_3_bar;
    } else {
      color = statusColors.connected;
      icon = Icons.battery_full;
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 4),
            Text(
              '$percent%',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PatternSelectorCard extends StatelessWidget {
  const _PatternSelectorCard({required this.selectedMode, required this.enabled, required this.onModeChanged});

  final MotorPatternMode selectedMode;
  final bool enabled;
  final ValueChanged<MotorPatternMode> onModeChanged;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Drive Mode', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            SegmentedButton<MotorPatternMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: MotorPatternMode.manual, label: Text('Manual'), icon: Icon(Icons.tune, size: 18)),
                ButtonSegment(
                  value: MotorPatternMode.pulse,
                  label: Text('Pulse'),
                  icon: Icon(Icons.graphic_eq, size: 18),
                ),
                ButtonSegment(value: MotorPatternMode.wave, label: Text('Wave'), icon: Icon(Icons.waves, size: 18)),
                ButtonSegment(
                  value: MotorPatternMode.ramp,
                  label: Text('Ramp'),
                  icon: Icon(Icons.trending_up, size: 18),
                ),
              ],
              selected: {selectedMode},
              onSelectionChanged: enabled ? (selection) => onModeChanged(selection.first) : null,
            ),
          ],
        ),
      ),
    );
  }
}
