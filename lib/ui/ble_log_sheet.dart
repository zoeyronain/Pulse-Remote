import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ble/toy_connection.dart';

/// Shows [toy]'s recent Bluetooth traffic: commands sent (→) and replies (←).
Future<void> showBleLog(BuildContext context, ToyConnection toy) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _BleLogSheet(toy: toy),
);

class _BleLogSheet extends StatelessWidget {
  const _BleLogSheet({required this.toy});
  final ToyConnection toy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (context, controller) => ValueListenableBuilder<int>(
        valueListenable: toy.logVersion,
        builder: (context, _, _) {
          final lines = toy.log.reversed.toList(); // newest first
          return Column(
            children: [
              ListTile(
                title: Text('${toy.displayName} · Bluetooth log', style: theme.textTheme.titleLarge),
                subtitle: Text(
                  '→ sent to the toy   ← reply from the toy · battery shown: '
                  '${toy.battery == null ? 'none' : '${toy.battery}%'}',
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: toy.status == ToyStatus.ready ? toy.refreshBattery : null,
                      icon: const Icon(Icons.battery_unknown_outlined),
                      label: const Text('Check battery'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: toy.log.isEmpty
                          ? null
                          : () {
                              Clipboard.setData(ClipboardData(text: toy.log.join('\n')));
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Log copied')));
                            },
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy'),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: lines.isEmpty
                    ? const Center(child: Text('Nothing sent or received yet.'))
                    : ListView.builder(
                        controller: controller,
                        itemCount: lines.length,
                        itemBuilder: (context, i) {
                          final e = lines[i];
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                            child: Text(
                              e.toString(),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 13,
                                color: e.sent ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.primary,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
