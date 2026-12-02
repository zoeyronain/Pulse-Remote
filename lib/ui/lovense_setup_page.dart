import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../setup/helper_apps.dart';
import 'lovense_app_import_page.dart';

Future<void> openLovenseSetup(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LovenseSetupPage()));

/// Optional setup for matching names: install LSPatch from GitHub, patch
/// Lovense Remote with "Expose Private Data", then pick "Lovense Remote" in
/// the files picker so Pulse Remote can read its database.
class LovenseSetupPage extends StatefulWidget {
  const LovenseSetupPage({super.key, this.apps});

  /// For tests.
  final HelperApps? apps;

  @override
  State<LovenseSetupPage> createState() => _LovenseSetupPageState();
}

class _LovenseSetupPageState extends State<LovenseSetupPage> {
  late final HelperApps _apps = widget.apps ?? HelperApps();
  late final AppLifecycleListener _lifecycle;
  final _installed = <String, String?>{};

  @override
  void initState() {
    super.initState();
    // Coming back from LSPatch, Settings or the installer: check again.
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    for (final pkg in [HelperApp.lspatch.packageName, HelperApp.lovensePackage]) {
      final v = await _apps.installedVersion(pkg);
      if (mounted) setState(() => _installed[pkg] = v);
    }
  }

  bool _has(String pkg) => _installed[pkg] != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lsp = _has(HelperApp.lspatch.packageName);
    final lovense = _has(HelperApp.lovensePackage);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Set up LSPatch'),
        actions: [IconButton(tooltip: 'Check again', icon: const Icon(Icons.refresh), onPressed: _refresh)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            'Optional. This only lets Pulse Remote read the Lovense app\'s database, so imported patterns get their '
            'real names, authors and playlists automatically. The pattern files themselves come from '
            'Android/data/com.lovense.wear/files through iAdb, Shizuku or ADB (see the import screen), not from here.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          _StepCard(
            number: 1,
            title: 'Install LSPatch',
            done: lsp,
            child: HelperAppSection(
              app: HelperApp.lspatch,
              version: _installed[HelperApp.lspatch.packageName],
              apps: _apps,
              onChanged: _refresh,
            ),
          ),
          _StepCard(
            number: 2,
            title: 'Patch Lovense Remote',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!lovense) const _Warning('Lovense Remote isn\'t installed. Install it from the Play Store first.'),
                const _Warning(
                  'Android makes you uninstall the Play Store version before installing the patched one. '
                  'That deletes patterns that exist only on this phone. Sign in to Lovense Remote first so '
                  'your patterns are synced to your account, and sign in again afterwards.',
                ),
                const SizedBox(height: 8),
                const _Steps([
                  'Open LSPatch → Manage → + and pick the installed Lovense Remote.',
                  'In the patch options, select "Expose Private Data". No modules are needed.',
                  'Patch and install. Uninstall the original when asked.',
                  'Open the patched Lovense Remote, sign in, and let your patterns download.',
                ]),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: lsp ? () => _apps.launch(HelperApp.lspatch.packageName) : null,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open LSPatch'),
                ),
              ],
            ),
          ),
          _StepCard(
            number: 3,
            title: 'Choose Lovense Remote in Pulse Remote',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Steps([
                  'In Import from Lovense app, under "Lovense Remote data", tap Choose.',
                  'In the files picker, open the side menu (☰) and select "Lovense Remote".',
                  'Tap "Use this folder" and allow access.',
                ]),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => openLovenseAppImport(context),
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('Import from Lovense app'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows whether [app] is installed, with a checked download & install from GitHub.
class HelperAppSection extends StatefulWidget {
  const HelperAppSection({
    super.key,
    required this.app,
    required this.version,
    required this.apps,
    required this.onChanged,
  });

  final HelperApp app;

  /// Installed version, or null when not installed.
  final String? version;
  final HelperApps apps;
  final VoidCallback onChanged;

  @override
  State<HelperAppSection> createState() => HelperAppSectionState();
}

class HelperAppSectionState extends State<HelperAppSection> {
  String? _status;
  double? _progress;
  bool _busy = false;

  Future<void> _install() async {
    final app = widget.app;
    setState(() {
      _busy = true;
      _status = 'Checking the latest release…';
      _progress = null;
    });
    try {
      final release = await widget.apps.latest(app);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('Install ${app.name} ${release.version}?'),
          content: Text(
            '${release.fileName} (${(release.size / 1048576).toStringAsFixed(1)} MB)\n'
            'from github.com/${app.repo}\n\n'
            '${release.sha256 != null ? 'The download is checked against GitHub\'s checksum. ' : ''}'
            'Android will ask you to confirm the install.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Download')),
          ],
        ),
      );
      if (ok != true) return;

      if (!await widget.apps.canInstall()) {
        if (!mounted) return;
        final go = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Allow installing apps'),
            content: const Text(
              'Android needs your permission for Pulse Remote to install apps. Turn on '
              '"Allow from this source", come back, and tap Download & install again.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open settings')),
            ],
          ),
        );
        if (go == true) await widget.apps.openInstallSettings();
        return;
      }

      setState(() => _status = 'Downloading ${release.fileName}…');
      final dir = await Directory.systemTemp.createTemp('helper_apk');
      try {
        final apk = await widget.apps.download(
          release,
          dir,
          onProgress: (p) => mounted ? setState(() => _progress = p) : null,
        );
        if (!mounted) return;
        setState(() {
          _progress = null;
          _status = 'Waiting for you to confirm the install…';
        });
        final outcome = await widget.apps.install(app, apk);
        if (mounted) setState(() => _status = outcome == 'installed' ? '${app.name} installed.' : 'Install cancelled.');
      } finally {
        dir.deleteSync(recursive: true);
      }
    } catch (e) {
      if (mounted) setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final installed = widget.version != null;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${widget.app.name} ${widget.app.about}', style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        Text(
          installed ? 'Installed${widget.version!.isEmpty ? '' : ' (version ${widget.version})'}' : 'Not installed',
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: _busy ? null : _install,
              icon: const Icon(Icons.download),
              label: Text(installed ? 'Update from GitHub' : 'Download & install'),
            ),
            if (installed && widget.app == HelperApp.lspatch)
              OutlinedButton(onPressed: () => widget.apps.launch(widget.app.packageName), child: const Text('Open')),
          ],
        ),
        if (_busy && _progress != null) ...[const SizedBox(height: 8), LinearProgressIndicator(value: _progress)],
        if (_status != null) ...[const SizedBox(height: 8), Text(_status!, style: theme.textTheme.bodySmall)],
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({required this.number, required this.title, required this.child, this.done = false});
  final int number;
  final String title;
  final Widget child;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: done ? scheme.primary : scheme.surfaceContainerHighest,
                  child: done
                      ? Icon(Icons.check, size: 16, color: scheme.onPrimary)
                      : Text('$number', style: TextStyle(color: scheme.onSurface)),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps(this.steps);
  final List<String> steps;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var i = 0; i < steps.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 22, child: Text('${i + 1}.')),
              Expanded(child: Text(steps[i])),
            ],
          ),
        ),
    ],
  );
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(12)),
      child: Text(text, style: TextStyle(color: scheme.onTertiaryContainer)),
    );
  }
}
