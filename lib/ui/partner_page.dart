import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../partner/partner_link.dart';
import 'motor_channel_card.dart';
import 'motor_control_theme.dart';
import 'pattern_player_screen.dart';

Future<void> openPartnerPage(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PartnerPage()));

String partnerStatusText(PartnerLink p) => switch ((p.role, p.state)) {
  (_, PartnerState.error) => p.error ?? 'Something went wrong',
  (PartnerRole.none, _) => 'Share your toys with, or control, another Pulse Remote',
  (_, PartnerState.connecting) => p.reconnecting ? 'Connection lost, reconnecting…' : 'Connecting…',
  (PartnerRole.host, PartnerState.connected) =>
    p.paused ? 'Partner connected, control paused' : 'Partner is in control',
  (PartnerRole.host, _) => 'Sharing. Waiting for your partner to enter the code',
  (PartnerRole.controller, PartnerState.connected) =>
    p.partnerPaused ? 'Your partner paused control' : 'Controlling your partner\'s toys',
  (PartnerRole.controller, _) => 'Waiting for your partner\'s phone',
};

/// Entry card on the Toys tab.
class PartnerPlayTile extends StatelessWidget {
  const PartnerPlayTile({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<PartnerLink>();
    final status = HardwareStatusTheme.of(context);
    final color = switch (p.state) {
      PartnerState.connected => status.connected,
      PartnerState.connecting || PartnerState.waiting => status.scanning,
      PartnerState.error => status.disconnected,
      PartnerState.idle => null,
    };
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        leading: Icon(Icons.people_alt_outlined, color: color),
        title: const Text('Partner play'),
        subtitle: Text(partnerStatusText(p), maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openPartnerPage(context),
      ),
    );
  }
}

class PartnerPage extends StatelessWidget {
  const PartnerPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<PartnerLink>();
    final status = HardwareStatusTheme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Partner play'),
        actions: [
          if (p.hasRelay && !p.active)
            IconButton(
              tooltip: 'Relay server',
              icon: const Icon(Icons.dns_outlined),
              onPressed: () => _editRelay(context, p),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (!p.hasRelay)
            _RelayCard(link: p)
          else ...[
            Card(
              child: ListTile(
                leading: Icon(switch (p.state) {
                  PartnerState.connected => Icons.link,
                  PartnerState.error => Icons.error_outline,
                  _ => Icons.people_alt_outlined,
                }, color: p.state == PartnerState.connected ? status.connected : null),
                title: Text(partnerStatusText(p)),
                trailing: p.active ? TextButton(onPressed: p.stop, child: const Text('End')) : null,
              ),
            ),
            if (!p.active) ...[
              const SizedBox(height: 8),
              _ShareCard(link: p),
              const SizedBox(height: 8),
              _JoinCard(link: p),
            ],
            if (p.role == PartnerRole.host) _HostCard(link: p),
            if (p.role == PartnerRole.controller) ...[
              SwitchListTile(
                title: const Text('Follow touch pad and patterns'),
                subtitle: const Text('Their toys also play what the Control and Patterns tabs send.'),
                value: p.followControls,
                onChanged: p.setFollowControls,
              ),
              if (p.state == PartnerState.connected && p.toys.isNotEmpty) _PartnerPatternCard(link: p),
              if (p.state == PartnerState.connected && p.toys.isEmpty)
                const Padding(padding: EdgeInsets.all(16), child: Text('Your partner has no toys connected yet.')),
              for (final t in p.toys) _PartnerToyCard(link: p, toy: t),
            ],
          ],
        ],
      ),
      bottomNavigationBar: p.role == PartnerRole.none
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: () {
                    HapticFeedback.heavyImpact();
                    p.role == PartnerRole.host ? p.setPaused(true) : p.stopAll();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: status.emergencyStop,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(54),
                  ),
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(p.role == PartnerRole.host ? 'STOP AND PAUSE PARTNER' : 'STOP PARTNER\'S TOYS'),
                ),
              ),
            ),
    );
  }
}

Future<void> _editRelay(BuildContext context, PartnerLink p) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (c) => Padding(
    padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.of(c).viewInsets.bottom),
    child: _RelayForm(link: p, onDone: () => Navigator.pop(c)),
  ),
);

class _RelayCard extends StatelessWidget {
  const _RelayCard({required this.link});
  final PartnerLink link;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: _RelayForm(link: link),
    ),
  );
}

class _RelayForm extends StatefulWidget {
  const _RelayForm({required this.link, this.onDone});
  final PartnerLink link;
  final VoidCallback? onDone;

  @override
  State<_RelayForm> createState() => _RelayFormState();
}

class _RelayFormState extends State<_RelayForm> {
  late final _url = TextEditingController(text: widget.link.relayUrl);
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final err = await widget.link.setRelayUrl(_url.text);
    if (!mounted) return;
    setState(() => _error = err);
    if (err == null) widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Relay server', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      Text(
        'Both phones use the same relay. It only passes messages between the two phones and keeps nothing.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _url,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: 'Relay address',
          hintText: 'wss://relay.example.com/ws',
          errorText: _error,
        ),
        onSubmitted: (_) => _save(),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          if (widget.link.hasSavedRelay && widget.link.hasDefaultRelay)
            TextButton(
              onPressed: () async {
                await widget.link.resetRelayUrl();
                if (!mounted) return;
                _url.text = widget.link.relayUrl;
                widget.onDone?.call();
              },
              child: const Text('Use default'),
            ),
          const Spacer(),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    ],
  );
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.link});
  final PartnerLink link;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      leading: const Icon(Icons.share_outlined),
      title: const Text('Share my toys'),
      subtitle: const Text('Get a code for your partner. You can pause or end it any time.'),
      trailing: FilledButton(onPressed: link.startSharing, child: const Text('Share')),
    ),
  );
}

class _JoinCard extends StatefulWidget {
  const _JoinCard({required this.link});
  final PartnerLink link;

  @override
  State<_JoinCard> createState() => _JoinCardState();
}

class _JoinCardState extends State<_JoinCard> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _join() {
    if (_code.text.trim().isNotEmpty) widget.link.joinPartner(_code.text);
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.gamepad_outlined),
              const SizedBox(width: 16),
              Text('Control my partner', style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Partner\'s code', hintText: 'ABCDE-FGHJK'),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _join(),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(onPressed: _code.text.trim().isEmpty ? null : _join, child: const Text('Connect')),
          ),
        ],
      ),
    ),
  );
}

class _HostCard extends StatelessWidget {
  const _HostCard({required this.link});
  final PartnerLink link;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = link.code;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Your code', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            if (code == null)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      code,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Copy code',
                    icon: const Icon(Icons.copy),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: code));
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied')));
                    },
                  ),
                ],
              ),
            const SizedBox(height: 4),
            Text(
              'Send this to your partner. They enter it under "Control my partner". It stops working when you end '
              'sharing. If the link goes quiet for 6 seconds, your toys stop.',
              style: theme.textTheme.bodySmall,
            ),
            if (link.partnerPattern case final pattern?) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.queue_music, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Your partner is playing "${pattern.name}"')),
                ],
              ),
            ],
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause partner control'),
              subtitle: const Text('Stops your toys and ignores their commands until you turn this off.'),
              value: link.paused,
              onChanged: link.setPaused,
            ),
          ],
        ),
      ),
    );
  }
}

class _PartnerToyCard extends StatelessWidget {
  const _PartnerToyCard({required this.link, required this.toy});
  final PartnerLink link;
  final PartnerToy toy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = link.canControl;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.people_alt_outlined),
                const SizedBox(width: 8),
                Expanded(child: Text(toy.name, style: theme.textTheme.titleMedium)),
                if (toy.battery != null) Text('${toy.battery}%', style: theme.textTheme.bodySmall),
              ],
            ),
            for (var i = 0; i < toy.percents.length; i++)
              MotorChannelCard(
                label: toy.label(i),
                value: toy.percents[i].toDouble(),
                enabled: enabled,
                throttleDuration: PartnerLink.sendGap,
                onWriteBle: (v) => link.setPercent(toy.id, i, v),
              ),
          ],
        ),
      ),
    );
  }
}

/// Controller: play one of your patterns on the partner's toys.
class _PartnerPatternCard extends StatelessWidget {
  const _PartnerPatternCard({required this.link});
  final PartnerLink link;

  @override
  Widget build(BuildContext context) {
    final following = link.sentPattern != null && link.partnerPlayer.pattern == null ? link.sentPattern : null;
    return PatternPlayerCard(
      transport: link.partnerPlayer,
      description: link.partnerPlaysPatterns
          ? 'Sent once and played on their phone, so it stays smooth on a slow connection. Plays on their toys only. '
                'Patterns from the Patterns tab also reach them while "Follow touch pad and patterns" is on.'
          : 'Patterns from the Patterns tab reach them step by step while "Follow touch pad and patterns" is on.',
      note: !link.partnerPlaysPatterns
          ? 'Your partner\'s Pulse Remote needs updating to play whole patterns.'
          : following != null
          ? 'Following the Patterns tab: "${following.name}".'
          : null,
    );
  }
}
