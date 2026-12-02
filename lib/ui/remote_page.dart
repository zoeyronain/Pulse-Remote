import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../remote/remote_session.dart';
import 'motor_channel_card.dart';
import 'motor_control_theme.dart';
import 'pattern_player_screen.dart';

Future<void> openRemotePage(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RemotePage()));

/// Short status line for the remote play entry on the Toys tab.
String remoteStatusText(RemoteSession s) => switch (s.state) {
  RemoteState.notSetUp => 'Control a partner\'s toys over the internet',
  RemoteState.idle => 'Not connected',
  RemoteState.connecting => s.reconnecting ? 'Connection lost, reconnecting…' : 'Connecting…',
  RemoteState.waitingForScan => 'Waiting for your partner to scan the QR code',
  RemoteState.linked =>
    s.toys.isEmpty
        ? 'Linked, no toys connected on their side'
        : 'Linked: ${s.toys.map((t) => t.displayName).join(', ')}',
  RemoteState.error => 'Error: ${s.error}',
};

/// Entry card on the Toys tab.
class RemotePlayTile extends StatelessWidget {
  const RemotePlayTile({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<RemoteSession>();
    final status = HardwareStatusTheme.of(context);
    final color = switch (s.state) {
      RemoteState.linked => status.connected,
      RemoteState.connecting || RemoteState.waitingForScan => status.scanning,
      RemoteState.error => status.disconnected,
      _ => null,
    };
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        leading: Icon(Icons.public, color: color),
        title: const Text('Remote play'),
        subtitle: Text(remoteStatusText(s), maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openRemotePage(context),
      ),
    );
  }
}

class RemotePage extends StatelessWidget {
  const RemotePage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<RemoteSession>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Remote play'),
        actions: [
          if (s.isSetUp)
            IconButton(
              tooltip: 'Lovense developer settings',
              icon: const Icon(Icons.key_outlined),
              onPressed: () => _showSettings(context, s),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (!s.isSetUp) _SetupCard(session: s) else _ConnectionCard(session: s),
          if (s.state == RemoteState.waitingForScan || (s.state == RemoteState.linked && s.toys.isEmpty))
            _QrCard(session: s),
          if (s.state == RemoteState.linked || s.toys.isNotEmpty) ...[
            SwitchListTile(
              title: const Text('Follow touch pad and patterns'),
              subtitle: const Text('Remote toys also play what the Control and Patterns tabs send.'),
              value: s.followControls,
              onChanged: s.setFollowControls,
            ),
            if (s.toys.isNotEmpty)
              PatternPlayerCard(
                transport: s.patternPlayer,
                description:
                    'Plays on the remote toys only, through Lovense\'s servers (step by step, so a slow connection '
                    'can make it uneven).',
              ),
            for (final t in s.toys) _RemoteToyCard(session: s, toy: t),
          ],
        ],
      ),
      bottomNavigationBar: s.toys.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: () {
                    HapticFeedback.heavyImpact();
                    s.stopAll();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: HardwareStatusTheme.of(context).emergencyStop,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(54),
                  ),
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('STOP REMOTE TOYS'),
                ),
              ),
            ),
    );
  }
}

Future<void> _showSettings(BuildContext context, RemoteSession s) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (c) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: _SettingsForm(session: s, onDone: () => Navigator.pop(c)),
    ),
  ),
);

class _SetupCard extends StatelessWidget {
  const _SetupCard({required this.session});
  final RemoteSession session;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: _SettingsForm(session: session),
    ),
  );
}

/// Developer token and Website Name. The token is kept in the phone's
/// secure storage and only ever sent to Lovense.
class _SettingsForm extends StatefulWidget {
  const _SettingsForm({required this.session, this.onDone});
  final RemoteSession session;
  final VoidCallback? onDone;

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  late final _token = TextEditingController();
  late final _site = TextEditingController(text: widget.session.platform ?? '');
  bool _hide = true;
  bool _saving = false;

  @override
  void dispose() {
    _token.dispose();
    _site.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.session.saveSettings(developerToken: _token.text, websiteName: _site.text);
    if (!mounted) return;
    setState(() => _saving = false);
    widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.session;
    final hasToken = s.hasToken;
    final canSave = _site.text.trim().isNotEmpty && (hasToken || _token.text.trim().isNotEmpty) && !_saving;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Lovense developer settings', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          s.hasBuiltInSettings
              ? 'This app has a developer token and Website Name built in, so you can leave these as they are. '
                    'To use your own (Lovense developer dashboard, Standard Socket API), enter them here; yours '
                    'are kept in this phone\'s secure storage and only sent to Lovense.'
              : 'From your Lovense developer dashboard (Standard Socket API). The token stays in this phone\'s '
                    'secure storage and is only sent to Lovense.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _token,
          obscureText: _hide,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Developer token',
            hintText: s.usingBuiltInToken
                ? 'Built in. Leave empty to use it'
                : hasToken
                ? 'Saved. Leave empty to keep it'
                : null,
            suffixIcon: IconButton(
              tooltip: _hide ? 'Show token' : 'Hide token',
              icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              onPressed: () => setState(() => _hide = !_hide),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _site,
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Website Name',
            helperText: 'Exactly as shown in the dashboard. Your partner sees it in Lovense Remote.',
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            if (s.hasSavedToken || s.hasSavedWebsiteName)
              TextButton(
                onPressed: () async {
                  await s.forgetSettings();
                  widget.onDone?.call();
                },
                child: Text(s.hasBuiltInSettings ? 'Use built-in' : 'Forget'),
              ),
            const Spacer(),
            FilledButton(onPressed: canSave ? _save : null, child: const Text('Save')),
          ],
        ),
      ],
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.session});
  final RemoteSession session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final busy = s.state == RemoteState.connecting;
    final connected = s.state == RemoteState.waitingForScan || s.state == RemoteState.linked;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (busy)
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Icon(connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined),
                const SizedBox(width: 12),
                Expanded(child: Text(remoteStatusText(s))),
              ],
            ),
            if (s.partnerOnline == false) ...[
              const SizedBox(height: 8),
              Text(
                'Your partner\'s Lovense app is offline.',
                style: TextStyle(color: HardwareStatusTheme.of(context).scanning),
              ),
            ],
            if (s.error != null && s.state != RemoteState.error) ...[
              const SizedBox(height: 8),
              Text(s.error!, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: connected || busy
                  ? OutlinedButton.icon(
                      onPressed: s.disconnect,
                      icon: const Icon(Icons.link_off),
                      label: Text(busy ? 'Cancel' : 'Disconnect'),
                    )
                  : FilledButton.icon(
                      onPressed: s.connect,
                      icon: const Icon(Icons.public),
                      label: const Text('Connect'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QrCard extends StatelessWidget {
  const _QrCard({required this.session});
  final RemoteSession session;

  @override
  Widget build(BuildContext context) {
    final url = session.qrUrl;
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Link your partner', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Your partner opens Lovense Remote with their toys connected and scans this code with its QR '
              'scanner. Not together? Copy the link and send it to them to open on another screen and scan. '
              'Codes expire after a few hours.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (url == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              Center(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: Image.network(
                    url,
                    width: 220,
                    height: 220,
                    semanticLabel: 'QR code for Lovense Remote',
                    errorBuilder: (_, _, _) => const SizedBox(
                      width: 220,
                      height: 220,
                      child: Center(
                        child: Text('QR image didn\'t load. Copy the link instead.', textAlign: TextAlign.center),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: session.requestQrCode,
                  icon: const Icon(Icons.refresh),
                  label: const Text('New code'),
                ),
                FilledButton.tonalIcon(
                  onPressed: url == null
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: url));
                          ScaffoldMessenger.of(context)
                              .showSnackBar(const SnackBar(content: Text('QR code link copied')));
                        },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy link'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RemoteToyCard extends StatelessWidget {
  const _RemoteToyCard({required this.session, required this.toy});
  final RemoteSession session;
  final RemoteToy toy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = HardwareStatusTheme.of(context);
    final pct = toy.percents;
    final enabled = toy.connected && session.state == RemoteState.linked;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.public, color: toy.connected ? status.connected : status.disconnected),
                const SizedBox(width: 8),
                Expanded(child: Text(toy.displayName, style: theme.textTheme.titleMedium)),
                if (toy.battery != null) Text('${toy.battery}%', style: theme.textTheme.bodySmall),
              ],
            ),
            if (!toy.connected)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Not connected to their phone right now.', style: theme.textTheme.bodySmall),
              ),
            for (var i = 0; i < toy.model.outputs.length; i++)
              MotorChannelCard(
                label: toy.model.motorLabel(i),
                value: pct[i].toDouble(),
                enabled: enabled,
                // Over the internet, send less often than over Bluetooth.
                throttleDuration: RemoteSession.sendGap,
                onWriteBle: (v) => session.setPercent(toy.id, i, v),
              ),
          ],
        ),
      ),
    );
  }
}
