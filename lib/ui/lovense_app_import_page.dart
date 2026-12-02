import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../patterns/lovense_app_import.dart';
import '../patterns/pattern.dart';
import '../patterns/pattern_store.dart';
import '../setup/helper_apps.dart';
import '../setup/shell_helper.dart';
import 'lovense_setup_page.dart';
import 'pattern_preview.dart';

Future<void> openLovenseAppImport(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LovenseAppImportPage()));

/// ADB command that copies Lovense's pattern files where any app can pick them.
const copyPatternFilesCommand =
    'adb shell cp -r /sdcard/Android/data/com.lovense.wear/files /sdcard/Download/lovense_files';

/// Imports patterns straight from the Lovense Remote app on this phone.
///
/// Two sources, read together:
///  * the app's private data (LSPatch "Expose Private Data", or a folder
///    picked as "Lovense Remote"), for `databases/wear.db`: names and authors;
///  * `Android/data/com.lovense.wear/files`, where the pattern files are.
class LovenseAppImportPage extends StatefulWidget {
  const LovenseAppImportPage({super.key, this.folderOverride, this.iadb, this.shizuku, this.apps});

  /// For tests.
  final ShellFileClient? iadb;
  final ShellFileClient? shizuku;

  /// Checks whether LSPatch is installed (tests pass a fake).
  final HelperApps? apps;

  /// For tests: scan this folder instead of the picked ones.
  final LovenseDataFolder? folderOverride;

  static const folderKey = 'lovense_app_folder_uri';
  static const patternsKey = 'lovense_patterns_folder_uri';

  /// Which helper to use when both iAdb and Shizuku are installed and running.
  static const helperKey = 'lovense_import_helper';

  /// Where names come from when LSPatch and Shizuku are both installed:
  /// 'lspatch' or 'shizuku'.
  static const namesKey = 'lovense_import_names';

  /// The last folder chosen through LSPatch, kept while names come from Shizuku.
  static const lspatchFolderKey = 'lovense_lspatch_folder_uri';

  @override
  State<LovenseAppImportPage> createState() => _LovenseAppImportPageState();
}

enum _Show { saved, all }

/// Where names (wear.db) come from.
enum _Names { lspatch, shizuku }

class _LovenseAppImportPageState extends State<LovenseAppImportPage> {
  String? _dataUri;
  String? _patternsUri;
  bool _scanning = false;
  int _checked = 0;
  String? _error;
  LovenseScanResult? _result;
  _Show _show = _Show.saved;
  final _picked = <Pattern>{};
  late final Map<ShellHelper, ShellFileClient> _helpers = {
    ShellHelper.iadb: widget.iadb ?? IadbClient(),
    ShellHelper.shizuku: widget.shizuku ?? ShizukuClient(),
  };
  final Map<ShellHelper, ShellStatus> _helperStatus = {for (final h in ShellHelper.values) h: const ShellStatus()};

  /// The helper chosen when both are available (null: not chosen yet).
  ShellHelper? _preferred;

  bool _lspatchInstalled = false;

  /// Where names come from: LSPatch (a picked folder) or Shizuku with root.
  _Names? _namesPreferred;
  String? _lspatchUri;

  _Names get _namesVia =>
      _namesPreferred ?? (ShellHelper.forSource(_dataUri) == ShellHelper.shizuku ? _Names.shizuku : _Names.lspatch);

  /// Switches where names come from. Uses what that way already has: a
  /// remembered LSPatch folder, or Shizuku if it runs with root.
  Future<void> _preferNames(_Names names) async {
    setState(() => _namesPreferred = names);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(LovenseAppImportPage.namesKey, names.name);
    if (_scanning) return;
    if (names == _Names.shizuku) {
      if (_helperStatus[ShellHelper.shizuku]!.mode == 'root') await _readNamesWithShizuku();
    } else if (_lspatchUri != null && _dataUri != _lspatchUri) {
      await prefs.setString(LovenseAppImportPage.folderKey, _lspatchUri!);
      setState(() => _dataUri = _lspatchUri);
      await _scan();
    }
  }

  /// Reads wear.db from Lovense Remote's private folder through Shizuku (root).
  Future<void> _readNamesWithShizuku() async {
    if (!await _connect(ShellHelper.shizuku)) return;
    if (_helperStatus[ShellHelper.shizuku]!.mode != 'root') {
      setState(
        () => _error =
            'Shizuku is running without root, so it can\'t open Lovense Remote\'s private data. Start Shizuku with '
            'root, or use LSPatch for names.',
      );
      return;
    }
    final source = '${ShellHelper.shizuku.sourcePrefix}${ShellFileClient.lovensePrivateDatabases}';
    await (await SharedPreferences.getInstance()).setString(LovenseAppImportPage.folderKey, source);
    setState(() => _dataUri = source);
    await _scan();
  }

  /// Chooses between iAdb and Shizuku. If the pattern files are being read
  /// through the other one, switches to the chosen one and reads again.
  Future<void> _prefer(ShellHelper helper) async {
    setState(() => _preferred = helper);
    (await SharedPreferences.getInstance()).setString(LovenseAppImportPage.helperKey, helper.name);
    final current = ShellHelper.forSource(_patternsUri);
    if (current != null && current != helper && !_scanning) await _useHelper(helper);
  }

  late final AppLifecycleListener _lifecycle;

  bool get _canScan => widget.folderOverride != null || _dataUri != null || _patternsUri != null;

  @override
  void initState() {
    super.initState();
    // Coming back from iAdb or Shizuku: check their status again.
    _lifecycle = AppLifecycleListener(onResume: _checkAccess);
    _checkAccess();
    _restore();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _checkAccess() async {
    for (final h in ShellHelper.values) {
      final s = await _helpers[h]!.status();
      if (mounted) setState(() => _helperStatus[h] = s);
    }
    final lsp = await (widget.apps ?? HelperApps()).installedVersion(HelperApp.lspatch.packageName) != null;
    if (mounted) setState(() => _lspatchInstalled = lsp);
  }

  /// Connects to [helper], explaining what's missing if it can't. True when ready.
  Future<bool> _connect(ShellHelper helper, {bool quiet = false}) async {
    final client = _helpers[helper]!;
    final String outcome;
    try {
      outcome = await client.connect();
    } catch (e) {
      if (mounted) setState(() => _error = '${helper.label}: $e');
      return false;
    }
    final status = await client.status();
    if (mounted) setState(() => _helperStatus[helper] = status);
    if (outcome == 'connected') return true;
    if (quiet || !mounted) return false;
    setState(
      () => _error = switch ((helper, outcome)) {
        (ShellHelper.iadb, 'unsupported') => 'iAdb needs Android 11 or newer. Try Shizuku instead.',
        (ShellHelper.iadb, 'not_installed') =>
          'Install iAdb (by File Container) from the Play Store first. Tap "Install iAdb".',
        (ShellHelper.iadb, 'not_running') =>
          'Pulse Remote hasn\'t heard from iAdb. Make sure iAdb shows it is started (Wireless debugging on, '
              'paired, Start on) and that Pulse Remote is allowed under iAdb\'s Permissions. If you started iAdb '
              'after opening Pulse Remote, close Pulse Remote fully (swipe it away) and open it again.',
        (ShellHelper.shizuku, 'not_installed') => 'Install Shizuku-Next (or Shizuku) first.',
        (ShellHelper.shizuku, 'not_running') =>
          'Shizuku isn\'t running, or hasn\'t reached Pulse Remote yet. Open Shizuku and start it (Wireless '
              'debugging, ADB or root). If you started it after opening Pulse Remote, close Pulse Remote fully '
              '(swipe it away) and open it again.',
        (_, 'denied') =>
          '${helper.label} access was denied. Allow Pulse Remote in ${helper.label}\'s prompt, or in its list of '
              'apps (Shizuku: Authorized apps; iAdb: Permissions).',
        _ => '${helper.label} didn\'t answer in time. Make sure it is running, then try again.',
      },
    );
    return false;
  }

  /// Reads the pattern files straight from Android/data with [helper].
  Future<void> _useHelper(ShellHelper helper) async {
    if (!await _connect(helper)) return;
    // The whole Android/data/com.lovense.wear folder (patterns are in files/).
    final source = '${helper.sourcePrefix}${ShellFileClient.lovenseRoot}';
    await (await SharedPreferences.getInstance()).setString(LovenseAppImportPage.patternsKey, source);
    setState(() => _patternsUri = source);
    await _scan();
  }

  Future<void> _restore() async {
    if (widget.folderOverride == null) {
      final prefs = await SharedPreferences.getInstance();
      _dataUri = prefs.getString(LovenseAppImportPage.folderKey);
      _patternsUri = prefs.getString(LovenseAppImportPage.patternsKey);
      final saved = prefs.getString(LovenseAppImportPage.helperKey);
      _preferred = ShellHelper.values.where((h) => h.name == saved).firstOrNull;
      final names = prefs.getString(LovenseAppImportPage.namesKey);
      _namesPreferred = _Names.values.where((n) => n.name == names).firstOrNull;
      _lspatchUri =
          prefs.getString(LovenseAppImportPage.lspatchFolderKey) ??
          (ShellHelper.forSource(_dataUri) == null ? _dataUri : null);
    }
    if (mounted && _canScan) await _scan();
  }

  LovenseDataFolder _folder() =>
      widget.folderOverride ??
      MergedDataFolder([
        if (_dataUri != null) _open(_dataUri!),
        if (_patternsUri != null) _open(_patternsUri!, name: 'files'),
      ]);

  /// A saved source: a file path (found automatically), an iAdb or Shizuku
  /// path, or a picker URI.
  LovenseDataFolder _open(String source, {String name = 'Lovense Remote'}) {
    final helper = ShellHelper.forSource(source);
    if (helper != null) {
      return ShellDataFolder(_helpers[helper]!, path: source.substring(helper.sourcePrefix.length));
    }
    return source.startsWith('/') ? LocalDataFolder(source) : SafDataFolder(source, name: name);
  }

  Future<void> _choose({required bool patterns}) async {
    final SafDataFolder? folder;
    try {
      folder = await SafDataFolder.pick(initialUri: patterns ? SafDataFolder.downloadUri : null);
    } catch (e) {
      setState(() => _error = 'Could not open the folder picker: $e');
      return;
    }
    if (folder == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(patterns ? LovenseAppImportPage.patternsKey : LovenseAppImportPage.folderKey, folder.root.id);
    if (!patterns) {
      await prefs.setString(LovenseAppImportPage.lspatchFolderKey, folder.root.id);
      _lspatchUri = folder.root.id;
    }
    setState(() => patterns ? _patternsUri = folder!.root.id : _dataUri = folder!.root.id);
    await _scan();
  }

  Future<void> _scan() async {
    // A remembered iAdb or Shizuku source needs the file service started again.
    if (widget.folderOverride == null) {
      for (final h in {
        for (final s in [_dataUri, _patternsUri]) ?ShellHelper.forSource(s),
      }) {
        if (!(await _helpers[h]!.status()).connected && !await _connect(h)) return;
      }
    }
    if (!mounted) return;
    setState(() {
      _scanning = true;
      _checked = 0;
      _error = null;
    });
    try {
      final r = await LovenseAppReader(_folder())
          .scan(onProgress: (n) => mounted ? setState(() => _checked = n) : null);
      if (!mounted) return;
      final store = context.read<PatternStore>();
      setState(() {
        _result = r;
        // Start with every new saved pattern ticked.
        _picked
          ..clear()
          ..addAll([
            for (final f in r.patterns)
              if (f.saved && !store.has(f.pattern)) f.pattern,
          ]);
        _show = r.patterns.any((f) => f.saved) ? _Show.saved : _Show.all;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not read a folder ($e). Choose it again.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _import() async {
    final store = context.read<PatternStore>();
    final messenger = ScaffoldMessenger.of(context);
    final chosen = [
      for (final f in _result!.patterns)
        if (_picked.contains(f.pattern)) f.pattern,
    ];
    final added = await store.importPatterns(chosen);
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text('Imported $added pattern${added == 1 ? '' : 's'} from the Lovense app')),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<PatternStore>();
    final result = _scanning ? null : _result;
    final shown = result == null
        ? const <FoundPattern>[]
        : [
            for (final f in result.patterns)
              if (_show == _Show.all || f.saved) f,
          ];
    final fresh = [
      for (final f in shown)
        if (!store.has(f.pattern)) f.pattern,
    ];
    final allPicked = fresh.isNotEmpty && fresh.every(_picked.contains);
    final savedCount = result?.patterns.where((f) => f.saved).length ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Import from Lovense app'),
        actions: [
          if (_canScan && !_scanning)
            IconButton(tooltip: 'Scan again', icon: const Icon(Icons.refresh), onPressed: _scan),
        ],
      ),
      bottomNavigationBar: result == null || result.patterns.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton.icon(
                  onPressed: _picked.isEmpty ? null : _import,
                  icon: const Icon(Icons.file_download_outlined),
                  label: Text(_picked.isEmpty ? 'Nothing selected' : 'Import ${_picked.length}'),
                ),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          if (_error != null) _ErrorCard(_error!),
          if (widget.folderOverride == null)
            _SourcesCard(
              dataChosen: _dataUri != null,
              patternsChosen: _patternsUri != null,
              foundDatabase: result?.foundDatabase,
              patternFiles: result?.patterns.length,
              onChooseData: _scanning ? null : () => _choose(patterns: false),
              onChoosePatterns: _scanning ? null : () => _choose(patterns: true),
              patternsVia: ShellHelper.forSource(_patternsUri),
              helperStatus: _helperStatus,
              onUseHelper: _scanning ? null : _useHelper,
              onOpenHelper: (h) => _helpers[h]!.openApp(),
              onHelperChanged: _checkAccess,
              preferred: _preferred,
              onPrefer: _scanning ? null : _prefer,
              lspatchInstalled: _lspatchInstalled,
              namesVia: _namesVia,
              dataVia: ShellHelper.forSource(_dataUri),
              onPreferNames: _scanning ? null : _preferNames,
              onReadNamesWithShizuku: _scanning ? null : _readNamesWithShizuku,
            ),
          if (_scanning)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text('Looking for patterns… checked $_checked files'),
                ],
              ),
            )
          else if (result != null) ...[
            if (result.patterns.isEmpty)
              const _ErrorCard(
                'No pattern files found. Choose the pattern files folder '
                '(Android/data/com.lovense.wear/files), or a copy of it.',
              )
            else ...[
              if (!result.foundDatabase)
                const _ErrorCard(
                  "The app's database (wear.db) wasn't found, so names are missing. "
                  'Choose the Lovense Remote data folder too.',
                ),
              SegmentedButton<_Show>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: _Show.saved, label: Text('Saved ($savedCount)')),
                  ButtonSegment(value: _Show.all, label: Text('All (${result.patterns.length})')),
                ],
                selected: {_show},
                onSelectionChanged: (s) => setState(() => _show = s.first),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _show == _Show.saved
                      ? 'Patterns saved in the Lovense app, with their names.'
                      : 'Also patterns you only previewed or downloaded. These have no names and '
                            'are named after their toy.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(fresh.isEmpty ? 'You already have all of these' : 'Select all new (${fresh.length})'),
                value: allPicked,
                onChanged: fresh.isEmpty
                    ? null
                    : (on) => setState(() => on! ? _picked.addAll(fresh) : _picked.removeAll(fresh)),
              ),
              const Divider(height: 1),
              for (final f in shown)
                _FoundTile(
                  found: f,
                  have: store.has(f.pattern),
                  picked: _picked.contains(f.pattern),
                  onChanged: (on) => setState(() => on ? _picked.add(f.pattern) : _picked.remove(f.pattern)),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

/// The two folders the import reads, with how to choose each.
class _SourcesCard extends StatelessWidget {
  const _SourcesCard({
    required this.dataChosen,
    required this.patternsChosen,
    required this.foundDatabase,
    required this.patternFiles,
    required this.onChooseData,
    required this.onChoosePatterns,
    required this.patternsVia,
    required this.helperStatus,
    required this.onUseHelper,
    required this.onOpenHelper,
    required this.onHelperChanged,
    required this.preferred,
    required this.onPrefer,
    required this.lspatchInstalled,
    required this.namesVia,
    required this.dataVia,
    required this.onPreferNames,
    required this.onReadNamesWithShizuku,
  });

  final bool lspatchInstalled;
  final _Names namesVia;
  final ShellHelper? dataVia;
  final void Function(_Names)? onPreferNames;
  final VoidCallback? onReadNamesWithShizuku;

  final ShellHelper? preferred;
  final void Function(ShellHelper)? onPrefer;

  final ShellHelper? patternsVia;
  final Map<ShellHelper, ShellStatus> helperStatus;
  final void Function(ShellHelper)? onUseHelper;
  final void Function(ShellHelper) onOpenHelper;
  final VoidCallback onHelperChanged;

  final bool dataChosen;
  final bool patternsChosen;
  final bool? foundDatabase;
  final int? patternFiles;
  final VoidCallback? onChooseData;
  final VoidCallback? onChoosePatterns;

  /// Names through LSPatch: a picked folder from the patched Lovense Remote.
  List<Widget> _lspatch(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return [
      const SizedBox(height: 4),
      Text(
        'Needs Lovense Remote patched with LSPatch\'s "Expose Private Data". Tap Choose, open the files '
        'picker\'s side menu and select "Lovense Remote", then "Use this folder".',
        style: small,
      ),
      const SizedBox(height: 8),
      _SourceRow(
        chosen: dataChosen,
        status: dataVia == ShellHelper.shizuku ? 'Not used (names come from Shizuku)' : _dbStatus,
        onChoose: onChooseData,
      ),
      const SizedBox(height: 12),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Optional: set up LSPatch', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Needed only for the names above. Installs LSPatch from GitHub and shows how to patch Lovense '
              'Remote with "Expose Private Data". Not needed for the pattern files.',
              style: small,
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => openLovenseSetup(context),
              icon: const Icon(Icons.build_circle_outlined),
              label: const Text('Set up LSPatch'),
            ),
          ],
        ),
      ),
    ];
  }

  String? get _dbStatus => foundDatabase == null ? null : (foundDatabase! ? 'wear.db found' : 'wear.db not found');

  /// Names through Shizuku: only works when Shizuku runs with root.
  List<Widget> _shizukuNames(BuildContext context, {bool alternative = false}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = helperStatus[ShellHelper.shizuku]!;
    final root = s.mode == 'root';
    final active = dataVia == ShellHelper.shizuku;
    final state = !s.running
        ? 'Shizuku isn\'t running'
        : root
        ? (active ? (_dbStatus ?? 'Reading…') : 'Ready (root)')
        : s.mode == null
        ? 'Pulse Remote will check whether Shizuku has root'
        : 'Shizuku is running without root (ADB), so it can\'t open Lovense Remote\'s private data';
    return [
      const SizedBox(height: 12),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              alternative ? 'Or: names with Shizuku (root)' : 'Names with Shizuku (root)',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              'Shizuku started with root can read wear.db straight from Lovense Remote\'s private folder, read-only, '
              'with no patching. Started with Wireless debugging or ADB it can\'t: Android only lets root open '
              'another app\'s private data.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text('Status: $state', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: s.running && s.mode != 'adb' ? onReadNamesWithShizuku : null,
              icon: const Icon(Icons.storage_outlined),
              label: Text(active ? 'Read names with Shizuku again' : 'Read names with Shizuku'),
            ),
          ],
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('1. Pattern files (required)', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Lovense Remote keeps the patterns in Android/data/com.lovense.wear/files. Android hides that folder '
              'from other apps, so it can only be read through ADB, Shizuku or iAdb. iAdb and Shizuku both run on '
              'this phone, with no computer; use whichever you have.',
              style: small,
            ),
            const SizedBox(height: 8),
            if (_bothAvailable(helperStatus)) ...[
              _HelperChoice(
                selected: preferred ?? patternsVia ?? ShellHelper.iadb,
                onSelect: onPrefer,
                box: (h) => _HelperBox(
                  helper: h,
                  status: helperStatus[h]!,
                  active: patternsVia == h,
                  onUse: onUseHelper == null ? null : () => onUseHelper!(h),
                  onOpen: () => onOpenHelper(h),
                  onChanged: onHelperChanged,
                ),
              ),
              const SizedBox(height: 8),
            ] else
              for (final h in _order(helperStatus)) ...[
                _HelperBox(
                  helper: h,
                  status: helperStatus[h]!,
                  active: patternsVia == h,
                  onUse: onUseHelper == null ? null : () => onUseHelper!(h),
                  onOpen: () => onOpenHelper(h),
                  onChanged: onHelperChanged,
                ),
                const SizedBox(height: 8),
              ],
            const SizedBox(height: 4),
            Text('Or copy them with ADB', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Copy the folder to Download/lovense_files with ADB from a computer (command below), or with a file '
              'manager. Then tap Choose and pick Download/lovense_files.',
              style: small,
            ),
            const SizedBox(height: 4),
            _CommandBox(copyPatternFilesCommand),
            const SizedBox(height: 8),
            _SourceRow(
              chosen: patternsChosen,
              status: patternFiles == null
                  ? (patternsVia != null ? 'Via ${patternsVia!.label}' : null)
                  : '$patternFiles patterns found${patternsVia != null ? ' (via ${patternsVia!.label})' : ''}',
              onChoose: onChoosePatterns,
            ),
            const Divider(height: 24),
            Text('2. Lovense Remote data (optional, for names)', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Only used to match names, authors and playlists to the patterns automatically, from the app\'s '
              'database (databases/wear.db). Without it, patterns still import, named after their toy '
              '("Hush pattern 3").',
              style: small,
            ),
            const SizedBox(height: 4),
            Text(
              'Two ways to get it: LSPatch (no root), or Shizuku, but only when Shizuku is started with root. '
              'Shizuku started with Wireless debugging or ADB can read the pattern files above, not this.',
              style: small,
            ),
            const SizedBox(height: 8),
            if (lspatchInstalled && helperStatus[ShellHelper.shizuku]!.installed) ...[
              Text('LSPatch and Shizuku are both installed. Get the names with:', style: small),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<_Names>(
                  segments: const [
                    ButtonSegment(value: _Names.lspatch, label: Text('LSPatch')),
                    ButtonSegment(value: _Names.shizuku, label: Text('Shizuku (root)')),
                  ],
                  selected: {namesVia},
                  onSelectionChanged: onPreferNames == null ? null : (s) => onPreferNames!(s.single),
                ),
              ),
              if (namesVia == _Names.lspatch) ..._lspatch(context) else ..._shizukuNames(context),
            ] else ...[
              ..._lspatch(context),
              if (helperStatus[ShellHelper.shizuku]!.installed) ..._shizukuNames(context, alternative: true),
            ],
          ],
        ),
      ),
    );
  }
}

/// Both iAdb and Shizuku are installed and running, so the user picks one.
bool _bothAvailable(Map<ShellHelper, ShellStatus> s) =>
    ShellHelper.values.every((h) => s[h]!.supported && s[h]!.installed && s[h]!.running);

/// "Read with: iAdb | Shizuku", then the chosen helper's box.
class _HelperChoice extends StatelessWidget {
  const _HelperChoice({required this.selected, required this.onSelect, required this.box});
  final ShellHelper selected;
  final void Function(ShellHelper)? onSelect;
  final Widget Function(ShellHelper) box;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'iAdb and Shizuku are both running. Read the pattern files with:',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<ShellHelper>(
          segments: [for (final h in ShellHelper.values) ButtonSegment(value: h, label: Text(h.label))],
          selected: {selected},
          onSelectionChanged: onSelect == null ? null : (s) => onSelect!(s.single),
        ),
      ),
      const SizedBox(height: 8),
      box(selected),
    ],
  );
}

/// Shizuku first when it's the one already running or installed; else iAdb first.
List<ShellHelper> _order(Map<ShellHelper, ShellStatus> s) {
  int rank(ShellStatus x) => x.running ? 2 : (x.installed ? 1 : 0);
  return rank(s[ShellHelper.shizuku]!) > rank(s[ShellHelper.iadb]!)
      ? const [ShellHelper.shizuku, ShellHelper.iadb]
      : const [ShellHelper.iadb, ShellHelper.shizuku];
}

/// Reading Android/data through iAdb or Shizuku: status and steps.
class _HelperBox extends StatelessWidget {
  const _HelperBox({
    required this.helper,
    required this.status,
    required this.active,
    required this.onUse,
    required this.onOpen,
    required this.onChanged,
  });
  final ShellHelper helper;
  final ShellStatus status;
  final bool active;
  final VoidCallback? onUse;
  final VoidCallback onOpen;
  final VoidCallback onChanged;

  String get _state {
    final name = helper.label;
    if (!status.supported) return 'Needs Android 11 or newer';
    if (status.connected) return status.mode == 'root' ? 'Connected (root)' : 'Connected';
    if (status.running) return status.permitted ? 'Ready' : 'Running; Pulse Remote will ask for access';
    if (!status.installed) return '$name is not installed';
    return helper == ShellHelper.iadb
        ? 'iAdb hasn\'t connected to Pulse Remote yet'
        : 'Shizuku isn\'t running, or hasn\'t reached Pulse Remote yet';
  }

  String get _steps => switch (helper) {
    ShellHelper.iadb =>
      'iAdb (by File Container, free on the Play Store) uses this phone\'s own Wireless debugging so '
          'Pulse Remote can read Android/data/com.lovense.wear, read-only.\n'
          '1. Install iAdb (button below).\n'
          '2. Developer options → turn on Wireless debugging (needs Wi-Fi).\n'
          '3. In iAdb, tap Pairing and confirm, then turn on Start.\n'
          '4. Come back and tap Read with iAdb, then allow Pulse Remote in iAdb\'s prompt.\n'
          'After a reboot, turn Wireless debugging and iAdb\'s Start on again.',
    ShellHelper.shizuku =>
      'Shizuku-Next, the official Shizuku, or another Shizuku fork. Pulse Remote can read '
          'Android/data/com.lovense.wear through it, read-only.\n'
          '1. Install Shizuku-Next (below), or use the Shizuku you have.\n'
          '2. Start it in the Shizuku app: Wireless debugging (Android 11+), a computer with ADB, or root.\n'
          '3. Come back and tap Read with Shizuku, then allow Pulse Remote in Shizuku\'s prompt.\n'
          'Unless it starts on boot, start Shizuku again after a reboot.\n'
          'Any start method works for the pattern files. For the Lovense Remote data (names, below), Shizuku must '
          'be started with root.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final recommended = helper == ShellHelper.iadb;
    final bg = recommended ? scheme.secondaryContainer : scheme.surfaceContainerHigh;
    final fg = recommended ? scheme.onSecondaryContainer : scheme.onSurface;
    final needsInstall = status.supported && !status.installed;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            recommended ? 'Use iAdb (recommended)' : 'Use Shizuku or Shizuku-Next',
            style: theme.textTheme.titleSmall?.copyWith(color: fg),
          ),
          const SizedBox(height: 4),
          Text(_steps, style: theme.textTheme.bodySmall?.copyWith(color: fg)),
          const SizedBox(height: 8),
          Text('Status: $_state', style: theme.textTheme.labelMedium?.copyWith(color: fg)),
          const SizedBox(height: 8),
          if (needsInstall && helper == ShellHelper.shizuku)
            HelperAppSection(app: HelperApp.shizukuNext, version: null, apps: HelperApps(), onChanged: onChanged)
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (needsInstall)
                  FilledButton.icon(
                    onPressed: onOpen,
                    icon: const Icon(Icons.shop_outlined),
                    label: Text('Install ${helper.label}'),
                  )
                else ...[
                  FilledButton.icon(
                    onPressed: status.supported ? onUse : null,
                    icon: const Icon(Icons.usb_outlined),
                    label: Text(active ? 'Read with ${helper.label} again' : 'Read with ${helper.label}'),
                  ),
                  OutlinedButton(onPressed: onOpen, child: Text('Open ${helper.label}')),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.chosen, required this.status, required this.onChoose});
  final bool chosen;
  final String? status;
  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(chosen ? Icons.check_circle : Icons.radio_button_unchecked, size: 20),
      const SizedBox(width: 8),
      Expanded(child: Text(chosen ? (status ?? 'Chosen') : 'Not chosen')),
      OutlinedButton(onPressed: onChoose, child: Text(chosen ? 'Change' : 'Choose')),
    ],
  );
}

class _CommandBox extends StatelessWidget {
  const _CommandBox(this.command);
  final String command;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(command, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ),
          IconButton(
            tooltip: 'Copy command',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: command));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Command copied')));
            },
          ),
        ],
      ),
    );
  }
}

class _FoundTile extends StatelessWidget {
  const _FoundTile({required this.found, required this.have, required this.picked, required this.onChanged});

  final FoundPattern found;
  final bool have;
  final bool picked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = found.pattern;
    final scheme = Theme.of(context).colorScheme;
    final details = [
      if (p.author != null && p.author!.isNotEmpty) 'by ${p.author}',
      if (p.toy != null) p.toy!,
      formatPatternDuration(p.duration),
      if (found.playlists.isNotEmpty) found.playlists.join(', '),
      if (have) 'already in Pulse Remote',
    ].join(' · ');
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      value: have || picked,
      onChanged: have ? null : (v) => onChanged(v ?? false),
      title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          PatternPreviewBars(peaks: patternPeaks(p), color: have ? scheme.outline : scheme.primary),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(text, style: TextStyle(color: scheme.onErrorContainer)),
      ),
    );
  }
}
