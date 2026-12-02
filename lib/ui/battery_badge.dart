import 'package:material_ui/material_ui.dart';

import '../ble/toy_connection.dart';
import 'motor_control_theme.dart';

/// A toy's battery level as a coloured pill: green, amber below 40%, red at
/// 20% and below. Shows "Checking…" while asking and "?" when the toy hasn't
/// answered. Tap to check again.
class BatteryBadge extends StatelessWidget {
  const BatteryBadge({super.key, required this.toy});
  final ToyConnection toy;

  @override
  Widget build(BuildContext context) {
    final colors = HardwareStatusTheme.of(context);
    final ready = toy.status == ToyStatus.ready;
    final level = toy.battery;
    final (Color color, IconData icon, String text) = switch (level) {
      _ when !ready => (colors.disconnected, Icons.battery_unknown, level == null ? 'Battery ?' : '$level%'),
      null when toy.batteryChecking => (colors.scanning, Icons.battery_unknown, 'Checking…'),
      null => (colors.disconnected, Icons.battery_unknown, 'Battery ?'),
      <= 20 => (colors.emergencyStop, Icons.battery_alert, '$level%'),
      < 40 => (colors.scanning, Icons.battery_2_bar, '$level%'),
      < 60 => (colors.connected, Icons.battery_4_bar, '$level%'),
      < 90 => (colors.connected, Icons.battery_5_bar, '$level%'),
      _ => (colors.connected, Icons.battery_full, '$level%'),
    };
    return Semantics(
      button: ready,
      label: level == null ? 'Battery level unknown' : 'Battery $level percent',
      child: Tooltip(
        message: ready ? 'Check battery' : 'Battery (last known)',
        child: InkWell(
          onTap: ready && !toy.batteryChecking ? toy.refreshBattery : null,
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
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 4),
                Text(
                  text,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
