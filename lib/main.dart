import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'background/keep_alive.dart';
import 'ble/toy_manager.dart';
import 'config/cloud_config.dart';
import 'partner/partner_link.dart';
import 'patterns/pattern_store.dart';
import 'remote/remote_session.dart';
import 'ui/control_page.dart';
import 'ui/patterns_page.dart';
import 'ui/motor_control_theme.dart';
import 'ui/theme_controller.dart';
import 'ui/toys_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  initKeepAlive();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => RemoteSession()..load(), lazy: false),
        ChangeNotifierProvider(create: (c) => ToyManager()..attachRemote(c.read<RemoteSession>())),
        ChangeNotifierProvider(
          create: (c) {
            final manager = c.read<ToyManager>();
            final link = PartnerLink(manager)..load();
            manager.attachRemote(link);
            return link;
          },
          lazy: false,
        ),
        // Keeps the app alive in the background while toys are in use.
        Provider(create: (c) => BackgroundKeeper(c.read<ToyManager>()), dispose: (_, k) => k.dispose(), lazy: false),
        ChangeNotifierProvider(create: (_) => PatternStore()..load()),
        ChangeNotifierProvider(create: (_) => ThemeController()..load()),
      ],
      child: const _CloudDefaultsLoader(child: PulseRemoteApp()),
    ),
  );
}

/// True in the side-by-side test install (`flutter run --flavor dev`).
bool get isDevBuild => appFlavor == 'dev';

class PulseRemoteApp extends StatelessWidget {
  const PulseRemoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    final themes = context.watch<ThemeController>();
    return MaterialApp(
      title: isDevBuild ? 'Pulse Remote Dev' : 'Pulse Remote',
      debugShowCheckedModeBanner: false,
      theme: themes.light,
      darkTheme: themes.dark,
      themeMode: themes.themeMode,
      home: const HomeShell(),
      // Marks the test install so it's never mistaken for the real one.
      builder: isDevBuild
          ? (context, child) =>
                Banner(message: 'DEV', location: BannerLocation.topEnd, color: Colors.orange, child: child!)
          : null,
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  static const _pages = [ToysPage(), ControlPage(), PatternsPage()];

  @override
  void initState() {
    super.initState();
    FlutterForegroundTask.addTaskDataCallback(_onServiceMessage);
  }

  @override
  void dispose() {
    FlutterForegroundTask.removeTaskDataCallback(_onServiceMessage);
    super.dispose();
  }

  /// "Stop all" tapped on the background notification.
  void _onServiceMessage(Object data) {
    if (data == keepAliveStopMessage && mounted) context.read<ToyManager>().stopAll();
  }

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ToyManager>();
    final anyRunning = manager.player.isPlaying || manager.readyToys.any((t) => t.levels.any((l) => l > 0));
    return Scaffold(
      body: SafeArea(
        child: IndexedStack(index: _tab, children: _pages),
      ),
      floatingActionButton: anyRunning
          ? FloatingActionButton.extended(
              heroTag: 'stop',
              backgroundColor: HardwareStatusTheme.of(context).emergencyStop,
              foregroundColor: Colors.white,
              onPressed: manager.stopAll,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Stop all'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: Badge(
              backgroundColor: HardwareStatusTheme.of(context).connected,
              textColor: Colors.black,
              isLabelVisible: manager.readyToys.isNotEmpty,
              label: Text('${manager.readyToys.length}'),
              child: const Icon(Icons.bluetooth_outlined),
            ),
            selectedIcon: const Icon(Icons.bluetooth_connected),
            label: 'Toys',
          ),
          const NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: 'Control',
          ),
          const NavigationDestination(
            icon: Icon(Icons.graphic_eq_outlined),
            selectedIcon: Icon(Icons.graphic_eq),
            label: 'Patterns',
          ),
        ],
      ),
    );
  }
}

/// Loads defaults from Firebase Remote Config once the app is up, and passes
/// them (and later updates) to remote play and partner play.
class _CloudDefaultsLoader extends StatefulWidget {
  const _CloudDefaultsLoader({required this.child});
  final Widget child;

  @override
  State<_CloudDefaultsLoader> createState() => _CloudDefaultsLoaderState();
}

class _CloudDefaultsLoaderState extends State<_CloudDefaultsLoader> {
  @override
  void initState() {
    super.initState();
    final remote = context.read<RemoteSession>();
    final link = context.read<PartnerLink>();
    CloudConfig.start((d) {
      if (!mounted) return;
      remote.applyCloudDefaults(token: d.lovenseToken, websiteName: d.lovenseWebsiteName);
      link.applyCloudRelay(d.relayUrl);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
