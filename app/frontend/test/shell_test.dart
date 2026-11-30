import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:archangel/data/app_state.dart';
import 'package:archangel/screens/monitoring_screen.dart';
import 'package:archangel/screens/overview_screen.dart';
import 'package:archangel/screens/settings_screen.dart';
import 'package:archangel/services/archangeld_connection.dart';
import 'package:archangel/services/containers_service.dart';
import 'package:archangel/services/devops_service.dart';
import 'package:archangel/services/monitoring_service.dart';
import 'package:archangel/services/server_registry.dart';
import 'package:archangel/services/wireguard_controller.dart';
import 'package:archangel/ui/shell/archangel_shell.dart';
import 'package:archangel/ui/components/ax_wordmark.dart';
import 'package:archangel/ui/shell/desktop_customize.dart';
import 'package:archangel/ui/shell/desktop_mode.dart';
import 'package:archangel/ui/shell/desktop_prefs.dart';
import 'package:archangel/ui/shell/more_page.dart';
import 'package:archangel/ui/shell/sidebar.dart';
import 'package:archangel/ui/shell/terminal_focus_marker.dart';

import 'test_utils.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

T _read<T>(WidgetTester tester) => tester.element(find.byType(ArchangelShell)).read<T>();

ServerProfile _profile(String id, String host) =>
    ServerProfile(id: id, name: 'Server $id', host: host, token: 't$id', wgConfig: '', createdAt: DateTime.utc(2025));

void main() {
  const phone = Size(390, 844);

  group('phone layout', () {
    testWidgets('bottom bar has Home, Apps, Files, Terminal and More - no rail', (tester) async {
      await pumpAppShell(tester, size: phone);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      for (final l in ['Home', 'Apps', 'Files', 'Terminal', 'More']) {
        expect(
          find.descendant(of: find.byType(NavigationBar), matching: find.text(l)),
          findsOneWidget,
          reason: l,
        );
      }
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('Settings')), findsNothing);
    });

    testWidgets('More lists Activity, Services, Settings and the server switcher', (tester) async {
      await pumpAppShell(tester, size: phone);
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('More')));
      await _settle(tester);

      expect(find.byType(MorePage), findsOneWidget);
      expect(find.byKey(const ValueKey('more-activity')), findsOneWidget);
      expect(find.byKey(const ValueKey('more-services')), findsOneWidget);
      expect(find.byKey(const ValueKey('more-settings')), findsOneWidget);
      expect(find.text('Add a server'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('more-settings')));
      await _settle(tester);
      expect(_read<AppState>(tester).section, AxSection.settings);
      expect(find.byType(SettingsScreen), findsOneWidget);
      // Back arrow in the status strip returns to More.
      await tester.tap(find.byTooltip('Back to More'));
      await _settle(tester);
      expect(find.byKey(const ValueKey('more-activity')), findsOneWidget);
    });

    testWidgets('lists the registry\'s servers with the active one selected', (tester) async {
      await pumpAppShell(
        tester,
        size: phone,
        seedRegistry: (registry) async {
          await registry.add(_profile('a', 'h1'));
          await registry.add(_profile('b', 'h2'));
          await registry.setActive('a');
        },
      );
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('More')));
      await _settle(tester);
      expect(find.descendant(of: find.byKey(const ValueKey('server-a')), matching: find.text('Server a')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('server-b')), matching: find.text('Server b')), findsOneWidget);
      // The status strip names the active server too.
      expect(find.text('Server a'), findsNWidgets(2));
      final active = tester.widget<ListTile>(find.descendant(of: find.byKey(const ValueKey('server-a')), matching: find.byType(ListTile)));
      expect(active.selected, isTrue);
    });
  });

  group('server switching', () {
    testWidgets('switching servers re-points the connection and resets the destinations', (tester) async {
      await pumpAppShell(
        tester,
        size: phone,
        seedRegistry: (registry) async {
          await registry.add(_profile('a', '10.0.0.1:8443'));
          await registry.add(_profile('b', '10.0.0.2:8443'));
          await registry.setActive('a');
        },
      );
      final registry = _read<ServerRegistry>(tester);
      final backend = _read<ArchangeldConnection>(tester);
      final wg = _read<WireGuardController>(tester);

      Future<void> switchTo(String id) => tester.runAsync(() async {
        await switchToServer(id, registry: registry, wg: wg, backend: backend);
        while (backend.backendChecking) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

      await switchTo('a');
      await _settle(tester);
      expect(backend.host, '10.0.0.1:8443');
      final before = tester.state(find.byType(OverviewScreen));

      await switchTo('b');
      await _settle(tester);
      expect(registry.activeId, 'b');
      expect(backend.host, '10.0.0.2:8443');
      expect(backend.token, 'tb');
      expect(tester.state(find.byType(OverviewScreen)), isNot(same(before)));
      expect(find.text('Server b'), findsOneWidget); // status strip
    });

    testWidgets('desktop rail header opens the server sheet with Add a server', (tester) async {
      await pumpAppShell(
        tester,
        seedRegistry: (registry) async {
          await registry.add(_profile('a', 'h1'));
        },
      );
      await tester.tap(find.byTooltip('Switch server'));
      await _settle(tester);
      expect(find.text('Your servers'), findsOneWidget);
      expect(find.text('Add a server'), findsOneWidget);
    });
  });

  group('wide layout (sidebar)', () {
    testWidgets('extended sidebar at >= 1000 with all seven destinations and the wordmark', (tester) async {
      await pumpAppShell(tester);
      final side = tester.widget<AxSidebar>(find.byType(AxSidebar));
      expect(side.extended, isTrue);
      expect(find.byType(NavigationBar), findsNothing);
      for (final s in AxSection.values) {
        expect(
          find.descendant(of: find.byType(AxSidebar), matching: find.text(axSectionLabels[s]!)),
          findsOneWidget,
          reason: '$s',
        );
      }
      expect(find.byType(AxWordmark), findsOneWidget);
      expect(find.text('Desktop mode'), findsOneWidget);
    });

    testWidgets('icon-only sidebar between 720 and 1000', (tester) async {
      await pumpAppShell(tester, size: const Size(900, 700));
      final side = tester.widget<AxSidebar>(find.byType(AxSidebar));
      expect(side.extended, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no Desktop mode button below 900 wide', (tester) async {
      await pumpAppShell(tester, size: const Size(800, 700));
      expect(find.byTooltip('Switch to Desktop mode'), findsNothing);
      expect(find.text('Desktop mode'), findsNothing);
    });

    testWidgets('short windows scroll the sidebar instead of overflowing', (tester) async {
      final app = await pumpAppShell(tester, size: const Size(1400, 520));
      app.go(AxSection.files);
      await _settle(tester);
      expect(find.descendant(of: find.byType(AxSidebar), matching: find.byType(SingleChildScrollView)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sidebar selection navigates', (tester) async {
      final app = await pumpAppShell(tester);
      await tester.tap(find.descendant(of: find.byType(AxSidebar), matching: find.text('Files')));
      await _settle(tester);
      expect(app.section, AxSection.files);
    });
  });

  group('desktop mode', () {
    testWidgets('opens with windows, a dock and a top bar; Simple layout returns', (tester) async {
      final app = await pumpAppShell(tester);
      await tester.tap(find.text('Desktop mode'));
      await _settle(tester);
      expect(app.layout, AxLayout.desktop);
      expect(find.byType(DesktopModeView), findsOneWidget);
      expect(find.byType(AxSidebar), findsNothing);
      expect(find.byKey(const ValueKey('win-home')), findsOneWidget);
      expect(find.byTooltip('App Launcher'), findsOneWidget);
      expect(find.byType(OverviewScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Archangel OS menu'));
      await _settle(tester);
      await tester.tap(find.text('Switch to Simple Layout'));
      await _settle(tester);
      expect(app.layout, AxLayout.simple);
      expect(find.byType(AxSidebar), findsOneWidget);
    });

    testWidgets('keeps a destination alive when it moves into a window', (tester) async {
      final app = await pumpAppShell(tester);
      final before = tester.state(find.byType(OverviewScreen));
      app.layout = AxLayout.desktop;
      await _settle(tester);
      expect(tester.state(find.byType(OverviewScreen)), same(before));
    });

    testWidgets('navigating from a screen opens that window and polls every open window', (tester) async {
      final app = await pumpAppShell(tester);
      final mon = _read<MonitoringService>(tester);
      final cont = _read<ContainersService>(tester);
      app.layout = AxLayout.desktop;
      await _settle(tester);
      app.go(AxSection.activity);
      await _settle(tester);
      expect(find.byKey(const ValueKey('win-activity')), findsOneWidget);
      expect(find.byType(MonitoringScreen), findsOneWidget);
      // Home and Activity are both on screen.
      expect(mon.active, isTrue);
      expect(mon.pollingRateMs, 1000);
      expect(cont.active, isTrue);
    });

    testWidgets('Customize changes the wallpaper and moves the dock', (tester) async {
      final prefs = DesktopPrefs();
      await pumpAppShell(tester, layout: AxLayout.desktop, desktopPrefs: prefs);
      expect(find.byType(DesktopModeView), findsOneWidget);
      await tester.tap(find.byTooltip('Archangel OS menu'));
      await _settle(tester);
      await tester.tap(find.text('Customize Desktop…'));
      await _settle(tester);
      expect(find.byType(DesktopCustomizeDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wall-aurora')));
      await tester.tap(find.text('Right'));
      await _settle(tester);
      expect(prefs.wallpaper, DeskWallpaper.aurora);
      expect(prefs.dockPosition, DockPosition.right);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      expect(find.byType(DesktopCustomizeDialog), findsNothing);
      expect(find.byKey(const ValueKey('wallpaper-aurora')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('wallpaper wordmark can be hidden via desktop preferences', (tester) async {
      final prefs = DesktopPrefs();
      await pumpAppShell(tester, layout: AxLayout.desktop, desktopPrefs: prefs);
      await _settle(tester);

      // Wordmark is rendered on the wallpaper even while windows are open
      expect(find.byType(AxWordmark), findsWidgets);

      // Close the default seeded windows to reveal the empty desktop
      for (final name in ['Home', 'Terminal', 'Files']) {
        await tester.tap(find.byTooltip('Close $name'));
        await _settle(tester);
      }

      // No subtitle text is shown on desktop wallpaper (only wordmark)
      expect(find.text('Open something from the dock below.'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is AxWordmark && w.size == 32), findsOneWidget);

      // Hide wordmark
      prefs.showWallpaperWordmark = false;
      await _settle(tester);
      expect(find.byWidgetPredicate((w) => w is AxWordmark && w.size == 32), findsNothing);
    });

    testWidgets('Archangel OS menu offers system actions and opens Settings', (tester) async {
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);

      expect(find.byKey(const ValueKey('archangel-os-menu')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('archangel-os-menu')));
      await _settle(tester);

      expect(find.text('About Archangel OS'), findsOneWidget);
      expect(find.text('System Settings…'), findsOneWidget);
      expect(find.text('App Launcher'), findsOneWidget);
      expect(find.text('Customize Desktop…'), findsOneWidget);
      expect(find.text('Tidy Windows'), findsOneWidget);
      expect(find.text('Switch to Simple Layout'), findsOneWidget);
      expect(find.text('Reload interface…'), findsOneWidget);
      expect(find.text('Quit Archangel OS'), findsOneWidget);

      await tester.tap(find.text('About Archangel OS'));
      await _settle(tester);
      expect(find.byKey(const ValueKey('win-settings')), findsOneWidget);
    });

    testWidgets('Archangel OS menu Reload interface and Quit options prompt confirmation', (tester) async {
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);

      // Open menu -> Reload interface…
      await tester.tap(find.byKey(const ValueKey('archangel-os-menu')));
      await _settle(tester);
      await tester.tap(find.text('Reload interface…'));
      await _settle(tester);
      expect(find.text('Reload the interface?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(find.text('Reload the interface?'), findsNothing);

      // Open menu -> Quit Archangel OS
      await tester.tap(find.byKey(const ValueKey('archangel-os-menu')));
      await _settle(tester);
      await tester.tap(find.text('Quit Archangel OS'));
      await _settle(tester);
      expect(find.text('Quit Archangel OS?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(find.text('Quit Archangel OS?'), findsNothing);
    });

    testWidgets('apps left out of the dock still appear there while open', (tester) async {
      final prefs = DesktopPrefs()..togglePin(AxSection.settings);
      final app = await pumpAppShell(tester, layout: AxLayout.desktop, desktopPrefs: prefs);
      await _settle(tester);
      expect(find.byKey(const ValueKey('dock-settings')), findsNothing);
      expect(find.byKey(const ValueKey('dock-home')), findsOneWidget);
      app.go(AxSection.settings);
      await _settle(tester);
      expect(find.byKey(const ValueKey('dock-settings')), findsOneWidget);
    });

    testWidgets('right-clicking the desktop offers Tidy up windows', (tester) async {
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);
      await tester.tapAt(const Offset(4, 880), buttons: kSecondaryButton);
      await _settle(tester);
      expect(find.text('Tidy up windows'), findsOneWidget);
      expect(find.text('Hide health widget'), findsOneWidget);
      await tester.tap(find.text('Tidy up windows'));
      await _settle(tester);
      expect(find.text('Tidy up windows'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the health widget keeps monitoring on and can be hidden', (tester) async {
      final prefs = DesktopPrefs();
      await pumpAppShell(tester, layout: AxLayout.desktop, desktopPrefs: prefs);
      await _settle(tester);
      expect(find.byKey(const ValueKey('health-widget')), findsOneWidget);
      expect(_read<MonitoringService>(tester).active, isTrue);
      prefs.showWidget = false;
      await _settle(tester);
      expect(find.byKey(const ValueKey('health-widget')), findsNothing);
    });

    testWidgets('a self-hiding dock leaves a strip that brings it back', (tester) async {
      final prefs = DesktopPrefs()..autoHide = true;
      await pumpAppShell(tester, layout: AxLayout.desktop, desktopPrefs: prefs);
      await _settle(tester);
      expect(find.byKey(const ValueKey('dock-hot-zone')), findsOneWidget);
      final hidden = tester.widget<AnimatedOpacity>(
        find.ancestor(of: find.byTooltip('App Launcher'), matching: find.byType(AnimatedOpacity)).first,
      );
      expect(hidden.opacity, 0);
      await tester.tapAt(const Offset(700, 897));
      await _settle(tester);
      final shown = tester.widget<AnimatedOpacity>(
        find.ancestor(of: find.byTooltip('App Launcher'), matching: find.byType(AnimatedOpacity)).first,
      );
      expect(shown.opacity, 1);
    });

    testWidgets('App Launcher shows categorized sections, live Open status, and filters cleanly', (tester) async {
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);

      await tester.tap(find.byTooltip('App Launcher'));
      await _settle(tester);

      expect(find.text('WORKSPACE'), findsOneWidget);
      expect(find.text('SERVER & CLOUD'), findsOneWidget);
      expect(find.text('SYSTEM'), findsOneWidget);
      expect(find.text('Docker & server apps'), findsOneWidget);
      expect(find.text('Open'), findsWidgets);

      await tester.enterText(find.byType(TextField).last, 'docker');
      await _settle(tester);
      expect(find.text('Docker & server apps'), findsOneWidget);
      expect(find.text('WORKSPACE'), findsNothing);
    });

    testWidgets('phones never show Desktop mode', (tester) async {
      final app = await pumpAppShell(tester, size: phone);
      app.layout = AxLayout.desktop;
      await _settle(tester);
      expect(find.byType(DesktopModeView), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('app switcher HUD cycles and switches open windows on Alt+Tab', (tester) async {
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);

      // Trigger App Switcher by holding Alt and pressing Tab
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      expect(find.byKey(const ValueKey('app-switcher-scrim')), findsOneWidget);
      expect(find.bySemanticsLabel('Application Switcher'), findsOneWidget);

      // Release Alt to commit and switch
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await _settle(tester);

      expect(find.byKey(const ValueKey('app-switcher-scrim')), findsNothing);
    });

    testWidgets('keyboard shortcuts snap active window to halves and maximize (Cmd+Alt on macOS)', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);

      final windows = tester.widget<DesktopModeView>(find.byType(DesktopModeView)).windows;
      final initialRect = windows.windowFor(AxSection.home)!.rect;

      // Snap left with Alt + Meta + ArrowLeft
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await _settle(tester);

      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.left);
      expect(windows.windowFor(AxSection.home)!.rect.left, 4);

      // Maximize with Alt + Meta + ArrowUp
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await _settle(tester);

      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.maximize);
      expect(windows.windowFor(AxSection.home)!.maximized, isTrue);
      expect(windows.windowFor(AxSection.home)!.rect.top, 4);

      // Restore with Alt + Meta + ArrowDown
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await _settle(tester);

      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.none);
      expect(windows.windowFor(AxSection.home)!.maximized, isFalse);
      expect(windows.windowFor(AxSection.home)!.rect.size, initialRect.size);
      debugDefaultTargetPlatformOverride = null;
    });

    Future<void> chord(WidgetTester tester, List<LogicalKeyboardKey> mods, LogicalKeyboardKey key) async {
      for (final m in mods) {
        await tester.sendKeyDownEvent(m);
      }
      await tester.sendKeyEvent(key);
      for (final m in mods.reversed) {
        await tester.sendKeyUpEvent(m);
      }
      await _settle(tester);
    }

    testWidgets('Windows/Linux snap needs Ctrl+Alt; plain Alt+Arrow is left alone', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);
      final windows = tester.widget<DesktopModeView>(find.byType(DesktopModeView)).windows;

      await chord(tester, [LogicalKeyboardKey.altLeft], LogicalKeyboardKey.arrowLeft);
      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.none);

      await chord(tester, [LogicalKeyboardKey.altLeft, LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.arrowLeft);
      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.none);

      await chord(tester, [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altLeft], LogicalKeyboardKey.arrowLeft);
      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.left);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('shortcut handler yields while a terminal has focus', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);
      final windows = tester.widget<DesktopModeView>(find.byType(DesktopModeView)).windows;

      final node = FocusNode(debugLabel: 'fake-terminal');
      addTearDown(node.dispose);
      final overlay = Navigator.of(tester.element(find.byType(DesktopModeView))).overlay!;
      final entry = OverlayEntry(
        builder: (_) => TerminalFocusMarker(
          child: Focus(focusNode: node, child: const SizedBox.shrink()),
        ),
      );
      overlay.insert(entry);
      await tester.pump();
      node.requestFocus();
      await tester.pump();
      expect(TerminalFocusMarker.isFocusInside(), isTrue);

      // Ctrl+Alt+Arrow (tmux/vim) and Ctrl+Tab belong to the terminal.
      await chord(tester, [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altLeft], LogicalKeyboardKey.arrowLeft);
      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.none);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.byKey(const ValueKey('app-switcher-scrim')), findsNothing);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      // F11 belongs to the terminal too (htop, mc) and must not resize the window.
      final app = tester.element(find.byType(DesktopModeView)).read<AppState>();
      final wasFull = app.fullScreen;
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(app.fullScreen, wasFull);

      // Once focus leaves the terminal the shortcut works again.
      node.unfocus();
      await tester.pump();
      expect(TerminalFocusMarker.isFocusInside(), isFalse);
      await chord(tester, [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altLeft], LogicalKeyboardKey.arrowLeft);
      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.left);
      entry.remove();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('shortcut handler yields while a dialog is open', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pumpAppShell(tester, layout: AxLayout.desktop);
      await _settle(tester);
      final windows = tester.widget<DesktopModeView>(find.byType(DesktopModeView)).windows;

      showDialog<void>(
        context: tester.element(find.byType(DesktopModeView)),
        builder: (_) => const AlertDialog(title: Text('Hold on')),
      );
      await _settle(tester);
      await chord(tester, [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altLeft], LogicalKeyboardKey.arrowLeft);
      expect(windows.windowFor(AxSection.home)!.snapped, DeskSnap.none);
      debugDefaultTargetPlatformOverride = null;
    });

    group('window controls', () {
      test('only windowed Windows/Linux gets them', () {
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        for (final p in [TargetPlatform.windows, TargetPlatform.linux]) {
          debugDefaultTargetPlatformOverride = p;
          expect(showWindowControls(fullScreen: false), isTrue, reason: '$p windowed');
          expect(showWindowControls(fullScreen: true), isFalse, reason: '$p fullscreen');
        }
        for (final p in [TargetPlatform.macOS, TargetPlatform.android, TargetPlatform.iOS]) {
          debugDefaultTargetPlatformOverride = p;
          expect(showWindowControls(fullScreen: false), isFalse, reason: '$p');
        }
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('shown in the top bar when windowed on Linux, with tooltips', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final app = await pumpAppShell(tester, layout: AxLayout.desktop);
        await _settle(tester);
        expect(find.byKey(const ValueKey('window-close')), findsNothing, reason: 'fullscreen by default');

        await tester.runAsync(() async {
          app.fullScreen = false;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await _settle(tester);
        expect(find.byTooltip('Minimize'), findsOneWidget);
        expect(find.byTooltip('Maximize'), findsOneWidget);
        expect(find.byTooltip('Close'), findsOneWidget);
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('hidden on macOS even when windowed', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final app = await pumpAppShell(tester, layout: AxLayout.desktop);
        await tester.runAsync(() async {
          app.fullScreen = false;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await _settle(tester);
        expect(find.byKey(const ValueKey('window-close')), findsNothing);
        expect(find.byTooltip('Minimize'), findsNothing);
        debugDefaultTargetPlatformOverride = null;
      });
    });
  });

  group('destinations', () {
    testWidgets('are built lazily on first visit and kept alive afterwards', (tester) async {
      final app = await pumpAppShell(tester);
      expect(find.byType(OverviewScreen), findsOneWidget);
      expect(find.byType(MonitoringScreen, skipOffstage: false), findsNothing);

      app.go(AxSection.activity);
      await _settle(tester);
      expect(find.byType(MonitoringScreen), findsOneWidget);

      final homeState = tester.state(find.byType(OverviewScreen, skipOffstage: false));
      app.go(AxSection.home);
      await _settle(tester);
      expect(tester.state(find.byType(OverviewScreen)), same(homeState));
      expect(find.byType(MonitoringScreen, skipOffstage: false), findsOneWidget);
    });

    testWidgets('only the visible destination keeps its service polling', (tester) async {
      final app = await pumpAppShell(tester);
      final mon = _read<MonitoringService>(tester);
      final cont = _read<ContainersService>(tester);
      final dev = _read<DevopsService>(tester);

      expect([mon.active, cont.active, dev.active], [true, true, true]); // Home summarises all three

      app.go(AxSection.files);
      await _settle(tester);
      expect([mon.active, cont.active, dev.active], [false, false, false]);

      app.go(AxSection.apps);
      await _settle(tester);
      expect([mon.active, cont.active, dev.active], [false, true, false]);

      app.go(AxSection.services);
      await _settle(tester);
      expect([mon.active, cont.active, dev.active], [false, false, true]);

      app.go(AxSection.activity);
      await _settle(tester);
      expect([mon.active, cont.active, dev.active], [true, false, false]);
      expect(mon.pollingRateMs, 1000);

      app.go(AxSection.home);
      await _settle(tester);
      expect([mon.active, cont.active, dev.active], [true, true, true]);
      expect(mon.pollingRateMs, 5000);
    });

    testWidgets('phone: nothing polls while the More page is showing', (tester) async {
      await pumpAppShell(tester, size: phone);
      final mon = _read<MonitoringService>(tester);
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('More')));
      await _settle(tester);
      expect(mon.active, isFalse);
    });

    testWidgets('switching the connected server rebuilds destinations (fresh per-server state)', (tester) async {
      await pumpAppShell(tester);
      final backend = _read<ArchangeldConnection>(tester);
      Future<void> pair(String host, String token) => tester.runAsync(() async {
        await backend.pair(host: host, token: token);
        // pair() starts a background version check; let it finish.
        while (backend.backendChecking) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await pair('10.0.0.1:8443', 'a');
      await _settle(tester);
      final before = tester.state(find.byType(OverviewScreen));

      await pair('10.0.0.2:8443', 'b');
      await _settle(tester);
      expect(tester.state(find.byType(OverviewScreen)), isNot(same(before)));
    });

    testWidgets('switching to another server with the same host also rebuilds destinations', (tester) async {
      await pumpAppShell(tester);
      final backend = _read<ArchangeldConnection>(tester);
      Future<void> pair(String token) => tester.runAsync(() async {
        await backend.pair(host: '10.10.0.1:8443', token: token);
        while (backend.backendChecking) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await pair('a');
      await _settle(tester);
      final before = tester.state(find.byType(OverviewScreen));

      await pair('b');
      await _settle(tester);
      expect(tester.state(find.byType(OverviewScreen)), isNot(same(before)));
    });
  });

  group('back button', () {
    testWidgets('goes to Home first, then lets the app exit', (tester) async {
      final app = await pumpAppShell(tester);
      app.go(AxSection.files);
      await _settle(tester);

      expect(await tester.binding.handlePopRoute(), isTrue);
      await _settle(tester);
      expect(app.section, AxSection.home);

      // At Home the shell no longer intercepts back, so the system may exit.
      final route = ModalRoute.of(tester.element(find.byType(ArchangelShell)))!;
      expect(route.popDisposition, isNot(RoutePopDisposition.doNotPop));
    });

    testWidgets('closes the command palette before leaving the section', (tester) async {
      final app = await pumpAppShell(tester);
      app.go(AxSection.files);
      app.openPalette();
      await _settle(tester);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(app.paletteOpen, isFalse);
      expect(app.section, AxSection.files);
    });

    testWidgets('phone: from the More page back goes Home', (tester) async {
      final app = await pumpAppShell(tester, size: phone);
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('More')));
      await _settle(tester);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.byType(MorePage), findsNothing);
      expect(app.section, AxSection.home);
    });

    testWidgets('a dialog on top is popped before the shell reacts', (tester) async {
      final app = await pumpAppShell(tester);
      app.go(AxSection.files);
      await _settle(tester);
      showDialog<void>(
        context: tester.element(find.byType(ArchangelShell)),
        builder: (_) => const AlertDialog(title: Text('A dialog')),
      );
      await _settle(tester);
      expect(find.text('A dialog'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('A dialog'), findsNothing);
      expect(app.section, AxSection.files);
    });
  });

  group('status strip', () {
    testWidgets('shows the secure connection state in words, not only colour', (tester) async {
      await pumpAppShell(tester);
      expect(find.text('No server yet'), findsOneWidget);
    });

    testWidgets('search button opens the palette', (tester) async {
      final app = await pumpAppShell(tester);
      await tester.tap(find.byTooltip('Search (Ctrl K)'));
      await _settle(tester);
      expect(app.paletteOpen, isTrue);
    });
  });
}
