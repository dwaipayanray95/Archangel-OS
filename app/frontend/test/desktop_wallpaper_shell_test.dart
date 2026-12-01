import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:archangel/data/app_state.dart';
import 'package:archangel/services/prefs_sync_service.dart';
import 'package:archangel/services/wallpaper_service.dart';
import 'package:archangel/ui/shell/archangel_shell.dart';
import 'package:archangel/ui/shell/desktop_customize.dart';
import 'package:archangel/ui/shell/desktop_mode.dart';
import 'package:archangel/ui/shell/desktop_prefs.dart';
import 'package:archangel/ui/shell/desktop_session.dart';
import 'package:archangel/ui/shell/desktop_wallpaper_picker.dart';

import 'prefs_sync_fakes.dart';
import 'test_utils.dart';
import 'wallpaper_fakes.dart';

const _pic = '/home/me/Pictures/dawn.png';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// Real async work (hashing, in-memory cache) must not run in the fake zone.
Future<void> _real(WidgetTester tester, Future<void> Function() body) async {
  await tester.runAsync(body);
}

void main() {
  late FakeWallpaperSource server;
  late MemoryWallpaperCache cache;
  late MemoryKvStore kv;
  late WallpaperService wallpaper;
  late DesktopPrefs prefs;

  setUp(() {
    server = FakeWallpaperSource()
      ..put(_pic, kTinyPng)
      ..put('/home/me/Pictures/Trips/beach.jpg', Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0]))
      ..put('/home/me/Pictures/readme.txt', Uint8List.fromList('hello'.codeUnits))
      ..put('/home/me/Pictures/notreally.jpg', Uint8List.fromList('this is text'.codeUnits))
      ..put('/home/me/Pictures/huge.png', kTinyPng, size: 40 * 1024 * 1024);
    cache = MemoryWallpaperCache();
    kv = MemoryKvStore();
    wallpaper = WallpaperService(source: server, cache: cache, store: kv);
    prefs = DesktopPrefs(store: MemoryKvStore());
    addTearDown(() {
      wallpaper.dispose();
      prefs.dispose();
    });
  });

  Future<void> pumpDesk(WidgetTester tester, {Size size = const Size(1400, 900), DeskSessionStore? sessionStore}) async {
    await pumpAppShell(tester, layout: AxLayout.desktop, size: size, desktopPrefs: prefs, wallpaper: wallpaper, sessionStore: sessionStore);
    await _settle(tester);
    await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _settle(tester);
  }

  group('the wallpaper on the desktop', () {
    testWidgets('no picture chosen: the built-in wallpaper, nothing else', (tester) async {
      await pumpDesk(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsNothing);
      expect(find.byType(DesktopModeView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a picture from the server covers the built-in one', (tester) async {
      prefs.wallpaper = DeskWallpaper.aurora;
      prefs.wallpaperPath = _pic;
      await pumpDesk(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallpaper-aurora')), findsOneWidget, reason: 'the built-in scene is still under it');
      expect(server.fetched, [_pic]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the file was deleted: the built-in wallpaper shows and the desktop is whole', (tester) async {
      prefs.wallpaperPath = '/home/me/Pictures/gone.png';
      await pumpDesk(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsNothing);
      expect(wallpaper.status, WallpaperStatus.missing);
      expect(find.byKey(const ValueKey('win-home')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the server is out of reach and a copy exists: the copy shows', (tester) async {
      await _real(tester, () => WallpaperService(source: server, cache: cache, store: kv).show(_pic, serverKey: '_local'));
      server.unreachable = true;
      prefs.wallpaperPath = _pic;
      await pumpDesk(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsOneWidget);
      expect(wallpaper.usingSavedCopy, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('not reachable and nothing saved: built-in wallpaper, no error', (tester) async {
      server.unreachable = true;
      prefs.wallpaperPath = _pic;
      await pumpDesk(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsNothing);
      expect(wallpaper.status, WallpaperStatus.unavailable);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a picture that is not one, or is huge, never reaches the screen', (tester) async {
      prefs.wallpaperPath = '/home/me/Pictures/notreally.jpg';
      await pumpDesk(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsNothing);
      expect(wallpaper.status, WallpaperStatus.notImage);

      prefs.wallpaperPath = '/home/me/Pictures/huge.png';
      await _settle(tester);
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(wallpaper.status, WallpaperStatus.tooLarge);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('choosing another picture swaps it; clearing the path goes back to built-in', (tester) async {
      await pumpDesk(tester);
      prefs.wallpaperPath = _pic;
      await _settle(tester);
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsOneWidget);
      prefs.wallpaperPath = null;
      await _settle(tester);
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.byKey(const ValueKey('wallpaper-picture')), findsNothing);
    });
  });

  group('session restore in the shell', () {
    testWidgets('the same screens come back in their order, and not the first layout', (tester) async {
      final store = MemoryKvStore({kPrefOpenScreens: '["settings","files"]', kPrefWindowGeometry: '{"files":[100,40,500,400]}'});
      await pumpDesk(tester, sessionStore: DeskSessionStore(store: store));
      expect(find.byKey(const ValueKey('win-settings')), findsOneWidget);
      expect(find.byKey(const ValueKey('win-files')), findsOneWidget);
      expect(find.byKey(const ValueKey('win-home')), findsNothing);
      expect(find.byKey(const ValueKey('win-terminal')), findsNothing);
      final desk = tester.widget<DesktopModeView>(find.byType(DesktopModeView)).windows;
      expect(desk.openOrder, [AxSection.settings, AxSection.files]);
      expect(desk.windowFor(AxSection.files)!.rect, const Rect.fromLTWH(100, 40, 500, 400));
      expect(tester.takeException(), isNull);
    });

    testWidgets('first run with a store but nothing saved: the usual first layout', (tester) async {
      await pumpDesk(tester, sessionStore: DeskSessionStore(store: MemoryKvStore()));
      expect(find.byKey(const ValueKey('win-home')), findsOneWidget);
      expect(find.byKey(const ValueKey('win-terminal')), findsOneWidget);
      expect(find.byKey(const ValueKey('win-files')), findsOneWidget);
    });

    testWidgets('opening and closing windows is remembered', (tester) async {
      final store = MemoryKvStore();
      await pumpDesk(tester, sessionStore: DeskSessionStore(store: store));
      expect(store.data[kPrefOpenScreens], isNull, reason: 'the first layout is not written until something changes');
      final desk = tester.widget<DesktopModeView>(find.byType(DesktopModeView)).windows;
      desk.open(AxSection.apps);
      desk.close(AxSection.terminal);
      await _settle(tester);
      expect(DeskSession.decodeOpen(store.data[kPrefOpenScreens]), [
        AxSection.files,
        AxSection.home,
        AxSection.apps,
      ], reason: 'Home was raised at launch');
      expect(DeskSession.decodeGeometry(store.data[kPrefWindowGeometry]).keys, containsAll([AxSection.apps, AxSection.home]));
    });

    testWidgets('a drag is saved once, when it ends', (tester) async {
      final store = MemoryKvStore();
      await pumpDesk(tester, sessionStore: DeskSessionStore(store: store));
      final desk = tester.widget<DesktopModeView>(find.byType(DesktopModeView)).windows;
      desk.open(AxSection.apps);
      await _settle(tester);
      final before = store.data[kPrefWindowGeometry];
      desk.startMove(AxSection.apps);
      desk.move(AxSection.apps, const Offset(50, 40));
      await _settle(tester);
      expect(store.data[kPrefWindowGeometry], before, reason: 'not mid-drag');
      desk.endMove(AxSection.apps);
      await _settle(tester);
      expect(store.data[kPrefWindowGeometry], isNot(before));
    });

    for (final size in const [Size(900, 600), Size(640, 480), Size(340, 260)]) {
      testWidgets('every screen restored at its smallest still fits a ${size.width.toInt()}x${size.height.toInt()} desk', (tester) async {
        final store = MemoryKvStore({
          kPrefOpenScreens: '["home","apps","files","terminal","browser","activity","services","settings"]',
          kPrefWindowGeometry: '{"files":[0,0,340,260],"terminal":[0,0,340,260],"settings":[0,0,340,260],"apps":[0,0,340,260]}',
        });
        await pumpDesk(
          tester,
          size: size,
          sessionStore: DeskSessionStore(store: store),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('choosing a picture', () {
    Future<void> openCustomize(WidgetTester tester) async {
      unawaited(showDesktopCustomize(tester.element(find.byType(ArchangelShell))));
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> openPicker(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const ValueKey('wallpaper-server-pick')));
      await tester.tap(find.byKey(const ValueKey('wallpaper-server-pick')));
      await _settle(tester);
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
    }

    testWidgets('the section is not offered where there is no wallpaper service', (tester) async {
      await pumpAppShell(tester, layout: AxLayout.desktop, desktopPrefs: prefs);
      unawaited(showDesktopCustomize(tester.element(find.byType(ArchangelShell))));
      await _settle(tester);
      expect(find.byType(DesktopCustomizeDialog), findsOneWidget);
      expect(find.byKey(const ValueKey('wallpaper-server-pick')), findsNothing);
    });

    testWidgets('browse, open a folder and pick a picture', (tester) async {
      await pumpDesk(tester);
      await openCustomize(tester);
      await openPicker(tester);
      expect(find.byType(WallpaperPickerDialog), findsOneWidget);
      // Only folders and pictures are listed.
      expect(find.byKey(const ValueKey('wallpaper-entry-readme.txt')), findsNothing);

      // Go to the pictures folder: the root lists "home".
      await tester.tap(find.byKey(const ValueKey('wallpaper-entry-home')));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('wallpaper-entry-me')));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('wallpaper-entry-Pictures')));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.byKey(const ValueKey('wallpaper-picker-path')), findsOneWidget);
      expect(find.text('/home/me/Pictures'), findsOneWidget);
      expect(find.byKey(const ValueKey('wallpaper-entry-readme.txt')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('wallpaper-entry-dawn.png')));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.byType(WallpaperPickerDialog), findsNothing);
      expect(prefs.wallpaperPath, _pic);
      expect(find.byKey(const ValueKey('wallpaper-server-name')), findsOneWidget);
      expect(find.text('dawn.png'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a pick that cannot work is explained and not saved', (tester) async {
      await pumpDesk(tester);
      await openCustomize(tester);
      await openPicker(tester);
      for (final name in ['home', 'me', 'Pictures']) {
        await tester.tap(find.byKey(ValueKey('wallpaper-entry-$name')));
        await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await _settle(tester);
      }

      await tester.tap(find.byKey(const ValueKey('wallpaper-entry-notreally.jpg')));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.textContaining("isn't a picture"), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('wallpaper-entry-huge.png')));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.textContaining('too big'), findsOneWidget);

      server.remove(_pic);
      await tester.tap(find.byKey(const ValueKey('wallpaper-entry-dawn.png')));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.textContaining("isn't on your server any more"), findsOneWidget);

      expect(find.byType(WallpaperPickerDialog), findsOneWidget, reason: 'the person can pick again');
      expect(prefs.wallpaperPath, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a server that cannot be reached says so and can be tried again', (tester) async {
      server.unreachable = true;
      await pumpDesk(tester);
      await openCustomize(tester);
      await openPicker(tester);
      expect(find.byKey(const ValueKey('wallpaper-picker-failure')), findsOneWidget);
      expect(find.textContaining("Can't reach your server"), findsOneWidget);

      server.unreachable = false;
      await tester.tap(find.text('Try again'));
      await _real(tester, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await _settle(tester);
      expect(find.byKey(const ValueKey('wallpaper-picker-failure')), findsNothing);
      expect(find.byKey(const ValueKey('wallpaper-entry-home')), findsOneWidget);
    });

    testWidgets('the saved choice says plainly when the file is gone, and a built-in can be chosen', (tester) async {
      prefs.wallpaperPath = '/home/me/Pictures/gone.png';
      await pumpDesk(tester);
      await openCustomize(tester);
      expect(find.byKey(const ValueKey('wallpaper-server-name')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallpaper-server-message')), findsOneWidget);
      expect(find.textContaining('"gone.png" isn\'t on your server any more'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('wallpaper-server-remove')));
      await tester.tap(find.byKey(const ValueKey('wallpaper-server-remove')));
      await _settle(tester);
      expect(prefs.wallpaperPath, isNull);
      expect(find.byKey(const ValueKey('wallpaper-server-message')), findsNothing);
    });

    testWidgets('a built-in swatch replaces a picture from the server', (tester) async {
      prefs.wallpaperPath = _pic;
      await pumpDesk(tester);
      await openCustomize(tester);
      await tester.tap(find.byKey(const ValueKey('wall-mist')));
      await _settle(tester);
      expect(prefs.wallpaperPath, isNull);
      expect(prefs.wallpaper, DeskWallpaper.mist);
    });

    for (final size in const [Size(390, 800), Size(340, 600), Size(768, 1024)]) {
      testWidgets('customise and the picker fit ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        prefs.wallpaperPath = '/home/me/Pictures/a-rather-long-picture-name-that-goes-on-and-on-and-on.png';
        await pumpAppShell(tester, layout: AxLayout.simple, size: size, desktopPrefs: prefs, wallpaper: wallpaper);
        await _settle(tester);
        await openCustomize(tester);
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        await openPicker(tester);
        expect(find.byType(WallpaperPickerDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
