import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:archangel/data/app_state.dart';
import 'package:archangel/services/prefs_sync_service.dart';
import 'package:archangel/ui/shell/desktop_prefs.dart';

import 'prefs_sync_fakes.dart';

/// The desktop's own prefs on top of the sync (phase 2b).
void main() {
  final disposables = <ChangeNotifier>[];
  tearDown(() {
    for (final d in disposables) {
      d.dispose();
    }
    disposables.clear();
  });

  /// One device: its sync service, its store and its desktop prefs.
  Future<(PrefsSyncService, MemoryKvStore, DesktopPrefs)> device(
    FakePrefsServer server, {
    String cls = 'desktop',
    String id = 'mac-1',
    Map<String, String>? seed,
  }) async {
    final kv = MemoryKvStore({kPrefsDeviceIdKey: id, ...?seed});
    final sync = PrefsSyncService(transport: server.transport(), store: kv, debounce: null, pollInterval: null, deviceClass: cls);
    final prefs = DesktopPrefs(sync: sync, store: kv);
    disposables.addAll([sync, prefs]);
    await prefs.load();
    await sync.bind('srv');
    return (sync, kv, prefs);
  }

  group('what is written to the server', () {
    test('a dock change goes up under the device class', () async {
      final server = FakePrefsServer();
      final (sync, _, prefs) = await device(server);
      prefs
        ..dockPosition = DockPosition.right
        ..dockSize = DockSize.large
        ..autoHide = true
        ..showWidget = false
        ..togglePin(AxSection.settings);
      await sync.syncNow();

      expect(server.valueOf('desktop/$kPrefDockPosition'), 'right');
      expect(server.valueOf('desktop/$kPrefDockSize'), 'large');
      expect(server.valueOf('desktop/$kPrefDockAutoHide'), 'true');
      expect(server.valueOf('desktop/$kPrefShowWidget'), 'false');
      expect(jsonDecode(server.valueOf('desktop/$kPrefDockPinned')!), isNot(contains('settings')));
    });

    test('the wallpaper is a path, never the picture', () async {
      final server = FakePrefsServer();
      final (sync, _, prefs) = await device(server);
      prefs
        ..wallpaper = DeskWallpaper.aurora
        ..wallpaperPath = '/home/me/Pictures/dawn.png';
      await sync.syncNow();

      expect(server.valueOf(kPrefWallpaper), 'aurora');
      expect(server.valueOf(kPrefWallpaperPath), '/home/me/Pictures/dawn.png');
      expect(server.patchBodies.last.toString(), isNot(contains('PNG')));
    });

    test('taking the picture away removes it everywhere', () async {
      final server = FakePrefsServer();
      final (a, _, aPrefs) = await device(server);
      final (b, _, bPrefs) = await device(server, id: 'mac-2');
      aPrefs.wallpaperPath = '/home/me/dawn.png';
      await a.syncNow();
      await b.syncNow();
      expect(bPrefs.wallpaperPath, '/home/me/dawn.png');

      aPrefs.wallpaperPath = null;
      await a.syncNow();
      await b.syncNow();
      expect(server.isDeleted(kPrefWallpaperPath), isTrue);
      expect(bPrefs.wallpaperPath, isNull);
    });

    test('what is only about this device stays here', () async {
      final server = FakePrefsServer();
      final (sync, _, prefs) = await device(server);
      prefs
        ..showWallpaperWordmark = false
        ..showWallpaperSubtitle = false
        ..snapToEdges = false;
      await sync.syncNow();
      expect(server.keys, isEmpty);
    });

    test('reset to default is handed over as a choice', () async {
      final server = FakePrefsServer();
      final (sync, _, prefs) = await device(server);
      prefs
        ..dockPosition = DockPosition.left
        ..wallpaperPath = '/a.png';
      await sync.syncNow();
      prefs.reset();
      await sync.syncNow();
      expect(server.valueOf('desktop/$kPrefDockPosition'), 'bottom');
      expect(server.isDeleted(kPrefWallpaperPath), isTrue);
      expect(prefs.wallpaperPath, isNull);
    });
  });

  group('what comes from the server', () {
    test('another Mac\'s dock lands on this one, live', () async {
      final server = FakePrefsServer();
      final (a, _, aPrefs) = await device(server);
      final (b, _, bPrefs) = await device(server, id: 'mac-2');
      var told = 0;
      bPrefs.addListener(() => told++);
      aPrefs
        ..dockPosition = DockPosition.left
        ..dockSize = DockSize.small
        ..togglePin(AxSection.terminal);
      await a.syncNow();
      await b.syncNow();

      expect(bPrefs.dockPosition, DockPosition.left);
      expect(bPrefs.dockSize, DockSize.small);
      expect(bPrefs.isPinned(AxSection.terminal), isFalse);
      expect(told, greaterThan(0));
    });

    test('a phone\'s DesktopPrefs ignore the Mac\'s dock but take the wallpaper', () async {
      final server = FakePrefsServer();
      final (mac, _, macPrefs) = await device(server);
      final (phone, _, phonePrefs) = await device(server, cls: 'phone', id: 'phone-1');
      macPrefs
        ..dockPosition = DockPosition.left
        ..wallpaperPath = '/home/me/dawn.png';
      await mac.syncNow();
      await phone.syncNow();
      expect(phonePrefs.dockPosition, DockPosition.bottom);
      expect(phonePrefs.wallpaperPath, '/home/me/dawn.png');
    });

    test('a wallpaper path that comes in is kept for the next launch', () async {
      final server = FakePrefsServer();
      final (mac, _, macPrefs) = await device(server);
      macPrefs.wallpaperPath = '/home/me/dawn.png';
      await mac.syncNow();

      final (other, otherKv, _) = await device(server, id: 'mac-2');
      await other.syncNow();
      final next = DesktopPrefs(sync: other, store: otherKv);
      disposables.add(next);
      await next.load();
      expect(next.wallpaperPath, '/home/me/dawn.png');
    });
  });

  group('upgrading', () {
    test('an arrangement made before sync is the person\'s own choice and wins over the server\'s default', () async {
      final server = FakePrefsServer()..seed('desktop/$kPrefDockPosition', 'right', scope: 'deviceClass');
      final blob = jsonEncode({
        'dock': 'left',
        'size': 'large',
        'pinned': ['home', 'files'],
      });
      final (sync, kv, prefs) = await device(server, seed: {'desktop_prefs': blob});
      expect(prefs.dockPosition, DockPosition.left);
      expect(kv.data[kPrefDockPosition], 'left');

      await sync.syncNow();
      // Handed over as the person's choice, so it is sent, and it is newer than the server's copy.
      expect(server.valueOf('desktop/$kPrefDockPosition'), 'left');
      expect(server.valueOf('desktop/$kPrefDockSize'), 'large');
      expect(jsonDecode(server.valueOf('desktop/$kPrefDockPinned')!), ['home', 'files']);
      expect(prefs.dockPosition, DockPosition.left);
    });

    test('values the sync stored beat the old local copy at launch', () async {
      final blob = jsonEncode({'dock': 'left'});
      final (_, _, prefs) = await device(FakePrefsServer(), seed: {'desktop_prefs': blob, kPrefDockPosition: 'right'});
      expect(prefs.dockPosition, DockPosition.right);
    });

    test('a fresh install has nothing to hand over', () async {
      final server = FakePrefsServer();
      final (sync, _, _) = await device(server);
      await sync.syncNow();
      expect(server.keys, isEmpty);
    });
  });

  group('the layout', () {
    test('Simple or Desktop follows devices of the same class only', () async {
      final server = FakePrefsServer();
      final kvA = MemoryKvStore({kPrefsDeviceIdKey: 'mac-1'});
      final syncA = PrefsSyncService(transport: server.transport(), store: kvA, debounce: null, pollInterval: null, deviceClass: 'desktop');
      final kvB = MemoryKvStore({kPrefsDeviceIdKey: 'mac-2'});
      final syncB = PrefsSyncService(transport: server.transport(), store: kvB, debounce: null, pollInterval: null, deviceClass: 'desktop');
      final kvP = MemoryKvStore({kPrefsDeviceIdKey: 'phone-1'});
      final syncP = PrefsSyncService(transport: server.transport(), store: kvP, debounce: null, pollInterval: null, deviceClass: 'phone');
      final a = AppState(sync: syncA);
      final b = AppState(sync: syncB);
      final p = AppState(sync: syncP);
      disposables.addAll([syncA, syncB, syncP, a, b, p]);
      for (final s in [syncA, syncB, syncP]) {
        await s.bind('srv');
      }

      a.layout = AxLayout.simple;
      await Future<void>.delayed(Duration.zero);
      await syncA.syncNow();
      await syncB.syncNow();
      await syncP.syncNow();

      expect(b.layout, AxLayout.simple);
      expect(p.layout, AxLayout.desktop, reason: 'a phone keeps its own choice (here the default)');
      expect(server.valueOf('desktop/$kPrefLayout'), 'simple');
    });
  });
}
