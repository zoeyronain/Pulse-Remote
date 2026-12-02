import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../main.dart' show isDevBuild;
import '../ble/toy_connection.dart';
import '../ble/toy_manager.dart';
import 'motor_control_theme.dart';
import 'ble_log_sheet.dart';
import 'motor_dashboard_screen.dart';
import 'partner_page.dart';
import 'remote_page.dart';
import 'theme_controller.dart';

class ToysPage extends StatelessWidget {
  const ToysPage({super.key});

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ToyManager>();
    final theme = Theme.of(context);
    return CustomScrollView(
      slivers: [
        SliverAppBar.large(
          title: const Text('My toys'),
          actions: [
            PopupMenuButton<AppTheme>(
              tooltip: 'Theme',
              icon: const Icon(Icons.palette_outlined),
              onSelected: context.read<ThemeController>().select,
              itemBuilder: (context) {
                final current = context.read<ThemeController>().theme;
                return [
                  for (final t in AppTheme.values)
                    CheckedPopupMenuItem(value: t, checked: t == current, child: Text(t.label)),
                ];
              },
            ),
            IconButton(
              tooltip: 'About',
              icon: const Icon(Icons.info_outline),
              onPressed: () => showAboutDialog(
                context: context,
                applicationName: isDevBuild ? 'Pulse Remote Dev' : 'Pulse Remote',
                applicationLegalese:
                    'An independent app. Not made by, affiliated with, or endorsed by Lovense. '
                    'Protocol details come from the open-source Buttplug project.',
              ),
            ),
          ],
        ),
        const SliverToBoxAdapter(child: PartnerPlayTile()),
        const SliverToBoxAdapter(child: RemotePlayTile()),
        if (manager.bleStatus == BleStatus.poweredOff)
          SliverToBoxAdapter(
            child: _Banner(
              icon: Icons.bluetooth_disabled,
              text: 'Bluetooth is off.',
              color: theme.colorScheme.errorContainer,
            ),
          ),
        if (manager.toys.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.bluetooth_searching, size: 72, color: theme.colorScheme.primary),
                  const SizedBox(height: 16),
                  Text('No toys connected', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  const Text('Switch your toy on, then tap Add toy.'),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: () => showScanSheet(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Add toy'),
                  ),
                ],
              ),
            ),
          )
        else ...[
          SliverList.list(children: [for (final t in manager.toys) _ToyCard(toy: t)]),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              child: OutlinedButton.icon(
                onPressed: () => showScanSheet(context),
                icon: const Icon(Icons.add),
                label: const Text('Add another toy'),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
    color: color,
    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: ListTile(leading: Icon(icon), title: Text(text)),
  );
}

class _ToyCard extends StatelessWidget {
  const _ToyCard({required this.toy});
  final ToyConnection toy;

  @override
  Widget build(BuildContext context) {
    final manager = context.read<ToyManager>();
    final theme = Theme.of(context);
    final status = HardwareStatusTheme.of(context);
    final (statusText, statusColor) = switch (toy.status) {
      _ when toy.reconnecting => ('Connection lost, reconnecting…', status.scanning),
      ToyStatus.connecting => ('Connecting…', status.scanning),
      ToyStatus.ready => ('Connected', status.connected),
      ToyStatus.disconnected => ('Disconnected', status.disconnected),
      ToyStatus.failed => ('Failed: ${toy.error ?? 'unknown error'}', theme.colorScheme.error),
    };
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // Tap a connected toy to open its full-screen controls.
        onTap: toy.status == ToyStatus.ready ? () => openMotorDashboard(context, toy) : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    child: Icon(Icons.favorite, color: theme.colorScheme.onPrimaryContainer),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(toy.displayName, style: theme.textTheme.titleLarge),
                        Text(
                          statusText,
                          style: TextStyle(color: statusColor),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (toy.status == ToyStatus.connecting)
                    SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 3, color: HardwareStatusTheme.of(context).scanning),
                    ),
                  if (toy.battery != null) _Battery(level: toy.battery!),
                ],
              ),
              if (toy.info != null) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Chip(label: Text('Type ${toy.info!.identifier}')),
                    Chip(label: Text('Firmware ${toy.info!.firmware}')),
                    for (final o in toy.model.outputs) Chip(label: Text(o.displayLabel)),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (toy.status == ToyStatus.ready)
                    TextButton.icon(
                      onPressed: toy.powerOff,
                      icon: const Icon(Icons.power_settings_new),
                      label: const Text('Power off'),
                    ),
                  if (toy.status == ToyStatus.disconnected || toy.status == ToyStatus.failed)
                    TextButton.icon(
                      onPressed: toy.connect,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Reconnect'),
                    ),
                  IconButton(
                    tooltip: 'Bluetooth log',
                    icon: const Icon(Icons.receipt_long_outlined),
                    onPressed: () => showBleLog(context, toy),
                  ),
                  TextButton.icon(
                    onPressed: () => manager.remove(toy),
                    icon: const Icon(Icons.link_off),
                    label: const Text('Remove'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Battery extends StatelessWidget {
  const _Battery({required this.level});
  final int level;

  @override
  Widget build(BuildContext context) {
    final icon = switch (level) {
      >= 90 => Icons.battery_full,
      >= 60 => Icons.battery_5_bar,
      >= 40 => Icons.battery_4_bar,
      >= 20 => Icons.battery_2_bar,
      _ => Icons.battery_alert,
    };
    return Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon), Text('$level%')]);
  }
}

Future<void> showScanSheet(BuildContext context) {
  context.read<ToyManager>().startScan();
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _ScanSheet(),
  ).whenComplete(() {
    if (context.mounted) context.read<ToyManager>().stopScan();
  });
}

class _ScanSheet extends StatelessWidget {
  const _ScanSheet();

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ToyManager>();
    final results = manager.found.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      builder: (context, controller) => Column(
        children: [
          ListTile(
            title: Text('Find toys', style: Theme.of(context).textTheme.titleLarge),
            subtitle: Text(manager.scanning ? 'Searching… keep the toy switched on and close by.' : 'Search stopped.'),
            trailing: manager.scanning
                ? SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 3, color: HardwareStatusTheme.of(context).scanning),
                  )
                : IconButton(icon: const Icon(Icons.refresh), tooltip: 'Search again', onPressed: manager.startScan),
          ),
          if (manager.lastError != null)
            _Banner(
              icon: Icons.error_outline,
              text: manager.lastError!,
              color: Theme.of(context).colorScheme.errorContainer,
            ),
          Expanded(
            child: ListView(
              controller: controller,
              children: [
                for (final r in results)
                  ListTile(
                    leading: const Icon(Icons.favorite_border),
                    title: Text(r.name.isEmpty ? r.id : r.name),
                    subtitle: Text('Signal ${r.rssi} dBm'),
                    trailing: manager.isConnected(r.id)
                        ? const Icon(Icons.check_circle)
                        : FilledButton.tonal(
                            onPressed: () {
                              manager.connect(r);
                              Navigator.of(context).pop();
                            },
                            child: const Text('Connect'),
                          ),
                  ),
                if (results.isEmpty && manager.scanning)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: Text('No toys found yet.')),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
