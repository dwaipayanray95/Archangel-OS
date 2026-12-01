import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'data/app_state.dart';
import 'screens/setup/setup_landing_screen.dart';
import 'services/admin_mode_service.dart';
import 'services/archangeld_connection.dart';
import 'services/browser_service.dart';
import 'services/containers_service.dart';
import 'services/devices_service.dart';
import 'services/devops_service.dart';
import 'services/files_service.dart';
import 'services/monitoring_service.dart';
import 'services/prefs_sync_service.dart';
import 'services/update_check_service.dart';
import 'services/wallpaper_service.dart';
import 'services/wireguard_controller.dart';
import 'services/hotkey_service.dart';
import 'services/server_registry.dart';
import 'services/window_service.dart';
import 'ui/boot/boot_splash.dart';
import 'ui/boot/lock_screen.dart';
import 'ui/components/ax_scaled_canvas.dart';
import 'ui/screens/browser/in_app_web_controller.dart';
import 'ui/prefs_sync_binder.dart';
import 'ui/screens/browser/web_view_host.dart';
import 'ui/shell/archangel_shell.dart';
import 'ui/shell/desktop_prefs.dart';
import 'ui/shell/desktop_session.dart';
import 'ui/theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Launch in fullscreen mode like a game (immersive sticky on mobile/tablets)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  await WindowService.init(fullScreen: true);
  await HotkeyService.init();
  // The Browser screen only knows the AxWebController seam; this is the one place the real web view is wired in.
  AxWebControllers.factory = InAppWebController.create;
  runApp(const ArchangelApp());
}

/// No Android-style stretch/glow overscroll: it clashes with the calm
/// Halo motion language.
class _NoOverscrollBehavior extends MaterialScrollBehavior {
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

class ArchangelApp extends StatelessWidget {
  const ArchangelApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ServerRegistry()..load()),
        ChangeNotifierProvider(create: (_) => WireGuardController()..bootstrap()),
        ChangeNotifierProvider(create: (_) => ArchangeldConnection()..load()),
        // Settings that follow the person between devices. Local values render first; sync lands after (see docs/dev/prefs-sync.md).
        ChangeNotifierProvider(create: (ctx) => PrefsSyncService(transport: HttpPrefsTransport(ctx.read<ArchangeldConnection>()))),
        ChangeNotifierProvider(create: (ctx) => DesktopPrefs(sync: ctx.read<PrefsSyncService>())..load()),
        ChangeNotifierProvider(create: (ctx) => AppState(sync: ctx.read<PrefsSyncService>())..loadAppearance()),
        Provider(create: (ctx) => DeskSessionStore(sync: ctx.read<PrefsSyncService>())),
        ChangeNotifierProvider(create: (_) => MonitoringService()),
        ChangeNotifierProvider(create: (_) => FilesService()),
        ChangeNotifierProvider(
          create: (ctx) => WallpaperService(source: FilesWallpaperSource(ctx.read<FilesService>(), ctx.read<ArchangeldConnection>())),
        ),
        ChangeNotifierProvider(create: (_) => BrowserService()..load()),
        ChangeNotifierProvider(create: (_) => ContainersService()),
        ChangeNotifierProvider(create: (_) => DevopsService()),
        ChangeNotifierProvider(create: (_) => DevicesService()),
        ChangeNotifierProvider(create: (_) => AdminModeService()),
        ChangeNotifierProvider(create: (_) => UpdateCheckService()..loadCache()),
      ],
      child: PrefsSyncBinder(
        child: Consumer<AppState>(
          builder: (context, app, _) => MaterialApp(
            title: 'Archangel OS',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light, app.accentChoice),
            darkTheme: buildTheme(Brightness.dark, app.accentChoice),
            themeMode: app.themeMode,
            scrollBehavior: _NoOverscrollBehavior(),
            // The start-up animation plays over everything while the app
            // bootstraps underneath, scaled for elegant desktop viewing.
            builder: (context, child) => AxScaledCanvas(
              scaleFactor: app.uiScaleFactor,
              child: BootGate(child: child ?? const SizedBox.shrink()),
            ),
            home: const _RootRouter(),
          ),
        ),
      ),
    );
  }
}

/// Decides between the setup wizard (neither the tunnel nor the backend
/// is paired yet), the post-boot lockscreen, and the main app shell once
/// all controllers have finished loading their saved state.
class _RootRouter extends StatelessWidget {
  const _RootRouter();

  @override
  Widget build(BuildContext context) {
    final wg = context.watch<WireGuardController>();
    final backend = context.watch<ArchangeldConnection>();
    final registry = context.watch<ServerRegistry>();
    final locked = context.select<AppState, bool>((a) => a.locked);

    if (!wg.isBootstrapped || !backend.isLoaded || !registry.isLoaded) {
      return Scaffold(
        backgroundColor: context.ax.colors.bg,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (registry.isEmpty && !wg.isPaired && !backend.isPaired) {
      return const SetupLandingScreen();
    }

    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return AnimatedSwitcher(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 350),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: locked
          ? LockScreen(key: const ValueKey('lockscreen'), onUnlocked: () => context.read<AppState>().unlock())
          : const ArchangelShell(key: ValueKey('shell')),
    );
  }
}
