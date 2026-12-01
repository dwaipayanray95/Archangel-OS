import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:archangel/services/prefs_sync_service.dart';

import 'prefs_sync_fakes.dart';

/// Phase 2b: the rule that decides which devices share a `deviceClass` pref
/// (docs/dev/prefs-sync.md, "Device class"), and how the 2b keys are scoped.
void main() {
  final services = <PrefsSyncService>[];
  tearDown(() {
    for (final s in services) {
      s.dispose();
    }
    services.clear();
  });

  Future<(PrefsSyncService, MemoryKvStore)> device(FakePrefsServer server, String cls, String id) async {
    final kv = MemoryKvStore({kPrefsDeviceIdKey: id});
    final svc = PrefsSyncService(transport: server.transport(), store: kv, debounce: null, pollInterval: null, deviceClass: cls);
    services.add(svc);
    await svc.bind('srv');
    return (svc, kv);
  }

  group('which class a device is', () {
    test('decided by the platform, never by the window', () {
      PrefsSyncService on(TargetPlatform p) {
        debugDefaultTargetPlatformOverride = p;
        try {
          final s = PrefsSyncService(debounce: null, pollInterval: null);
          services.add(s);
          return s;
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }

      expect(on(TargetPlatform.macOS).deviceClass, 'desktop');
      expect(on(TargetPlatform.windows).deviceClass, 'desktop');
      expect(on(TargetPlatform.linux).deviceClass, 'desktop');
      expect(on(TargetPlatform.android).deviceClass, 'phone');
      expect(on(TargetPlatform.iOS).deviceClass, 'phone');
    });

    test('only desktop and phone exist', () {
      final s = PrefsSyncService(debounce: null, pollInterval: null, deviceClass: 'tablet');
      services.add(s);
      expect(kDeviceClasses, contains(s.deviceClass));
    });
  });

  group('sharing a deviceClass pref', () {
    test('a phone never receives a Mac\'s dock layout', () async {
      final server = FakePrefsServer();
      final (mac, _) = await device(server, 'desktop', 'mac-1');
      final (phone, phoneKv) = await device(server, 'phone', 'phone-1');
      await mac.setLocal(kPrefDockPosition, 'left');
      await mac.setLocal(kPrefDockPinned, '["home"]');
      await mac.setLocal(kPrefLayout, 'simple');
      await mac.syncNow();
      await phone.syncNow();

      expect(server.valueOf('desktop/$kPrefDockPosition'), 'left', reason: 'the Mac\'s layout is on the server');
      for (final k in [kPrefDockPosition, kPrefDockPinned, kPrefLayout]) {
        expect(phoneKv.data.containsKey(k), isFalse, reason: '$k is a Mac pref');
      }
      expect(phone.lastAdopted, isEmpty);
    });

    test('two Macs share one', () async {
      final server = FakePrefsServer();
      final (a, _) = await device(server, 'desktop', 'mac-1');
      final (b, bKv) = await device(server, 'desktop', 'mac-2');
      final applied = <Map<String, String?>>[];
      b.addApplier(applied.add);
      await a.setLocal(kPrefDockPosition, 'right');
      await a.setLocal(kPrefDockAutoHide, 'true');
      await a.syncNow();
      await b.syncNow();

      expect(bKv.data[kPrefDockPosition], 'right');
      expect(bKv.data[kPrefDockAutoHide], 'true');
      expect(applied.expand((m) => m.keys), containsAll([kPrefDockPosition, kPrefDockAutoHide]));
    });

    test('a Mac and a phone keep their own value for the same pref', () async {
      final server = FakePrefsServer();
      final (mac, macKv) = await device(server, 'desktop', 'mac-1');
      final (phone, phoneKv) = await device(server, 'phone', 'phone-1');
      await mac.setLocal(kPrefDockSize, 'large');
      await phone.setLocal(kPrefDockSize, 'small');
      await mac.syncNow();
      await phone.syncNow();
      await mac.syncNow();

      expect(macKv.data[kPrefDockSize], 'large');
      expect(phoneKv.data[kPrefDockSize], 'small');
      expect(server.valueOf('desktop/$kPrefDockSize'), 'large');
      expect(server.valueOf('phone/$kPrefDockSize'), 'small');
    });

    test('a removal reaches the same class and no other', () async {
      final server = FakePrefsServer();
      final (a, _) = await device(server, 'desktop', 'mac-1');
      final (b, bKv) = await device(server, 'desktop', 'mac-2');
      final (phone, phoneKv) = await device(server, 'phone', 'phone-1');
      await phone.setLocal(kPrefDockPinned, '["files"]');
      await a.setLocal(kPrefDockPinned, '["home"]');
      await a.syncNow();
      await b.syncNow();
      await phone.syncNow();
      expect(bKv.data[kPrefDockPinned], '["home"]');

      await a.deleteLocal(kPrefDockPinned);
      await a.syncNow();
      await b.syncNow();
      await phone.syncNow();
      expect(bKv.data.containsKey(kPrefDockPinned), isFalse);
      expect(phoneKv.data[kPrefDockPinned], '["files"]');
    });
  });

  group('on the wire', () {
    test('a deviceClass pref goes under its class, a cloud pref under no class', () async {
      final server = FakePrefsServer();
      final (mac, _) = await device(server, 'desktop', 'mac-1');
      await mac.setLocal(kPrefDockPosition, 'left');
      await mac.setLocal(kPrefWallpaperPath, '/home/me/dawn.png');
      await mac.setLocal(kPrefOpenScreens, '["files"]');
      await mac.syncNow();

      final body = server.patchBodies.last;
      expect(body['device_class'], 'desktop');
      final entries = body['entries'] as Map;
      expect(entries.keys, unorderedEquals(['desktop/$kPrefDockPosition', kPrefWallpaperPath, kPrefOpenScreens]));
      expect((entries['desktop/$kPrefDockPosition'] as Map)['scope'], 'deviceClass');
      expect((entries[kPrefWallpaperPath] as Map)['scope'], 'cloud');
    });

    test('a phone writes under its own class', () async {
      final server = FakePrefsServer();
      final (phone, _) = await device(server, 'phone', 'phone-1');
      await phone.setLocal(kPrefDockSize, 'small');
      await phone.syncNow();
      expect((server.patchBodies.last['entries'] as Map).keys, ['phone/$kPrefDockSize']);
    });

    test('window rectangles never leave the device', () async {
      final server = FakePrefsServer();
      final (mac, macKv) = await device(server, 'desktop', 'mac-1');
      await mac.setLocal(kPrefWindowGeometry, '{"files":[1,2,3,4]}');
      await mac.setLocal(kPrefOpenScreens, '["files"]');
      await mac.syncNow();
      expect(macKv.data[kPrefWindowGeometry], isNotNull, reason: 'kept here');
      final sent = jsonKeys(server.patchBodies.last);
      expect(sent, [kPrefOpenScreens]);
      for (final k in server.keys) {
        expect(k, isNot(contains('geometry')));
      }
    });

    test('keys of another class, or a deviceClass key with no class, are not taken', () async {
      final server = FakePrefsServer()
        ..seed('phone/$kPrefDockSize', 'small', scope: 'deviceClass')
        ..seed(kPrefDockPosition, 'left', scope: 'deviceClass')
        ..seed('desktop/$kPrefDockAutoHide', 'true', scope: 'deviceClass');
      final (mac, macKv) = await device(server, 'desktop', 'mac-1');
      await mac.syncNow();
      expect(macKv.data.containsKey(kPrefDockSize), isFalse);
      expect(macKv.data.containsKey(kPrefDockPosition), isFalse);
      expect(macKv.data[kPrefDockAutoHide], 'true');
    });

    test('the cloud prefs of 2b reach every class', () async {
      final server = FakePrefsServer();
      final (mac, _) = await device(server, 'desktop', 'mac-1');
      final (phone, phoneKv) = await device(server, 'phone', 'phone-1');
      await mac.setLocal(kPrefWallpaperPath, '/home/me/dawn.png');
      await mac.setLocal(kPrefOpenScreens, '["terminal","files"]');
      await mac.syncNow();
      await phone.syncNow();
      expect(phoneKv.data[kPrefWallpaperPath], '/home/me/dawn.png');
      expect(phoneKv.data[kPrefOpenScreens], '["terminal","files"]');
    });

    test('"don\'t take appearance from my server" holds back the dock and the wallpaper, not the open screens', () async {
      final server = FakePrefsServer();
      final (a, _) = await device(server, 'desktop', 'mac-1');
      final (b, bKv) = await device(server, 'desktop', 'mac-2');
      await b.setIgnoreServerAppearance(true);
      await a.setLocal(kPrefDockPosition, 'right');
      await a.setLocal(kPrefWallpaperPath, '/home/me/dawn.png');
      await a.setLocal(kPrefOpenScreens, '["files"]');
      await a.syncNow();
      await b.syncNow();
      expect(bKv.data.containsKey(kPrefDockPosition), isFalse);
      expect(bKv.data.containsKey(kPrefWallpaperPath), isFalse);
      expect(bKv.data[kPrefOpenScreens], '["files"]');
    });
  });

  group('the registry', () {
    test('every 2b key is registered with the scope the contract gives it', () {
      PrefScope scope(String k) => kPrefRegistry[k]!.scope;
      // Wallpaper (as a path) and which screens were open: everywhere.
      expect(scope(kPrefWallpaper), PrefScope.cloud);
      expect(scope(kPrefWallpaperPath), PrefScope.cloud);
      expect(scope(kPrefOpenScreens), PrefScope.cloud);
      // Layout, dock, auto-hide, pinned apps, the health widget: same shape of device.
      for (final k in [kPrefLayout, kPrefDockPosition, kPrefDockSize, kPrefDockAutoHide, kPrefDockPinned, kPrefShowWidget]) {
        expect(scope(k), PrefScope.deviceClass, reason: k);
      }
      // Pixel geometry never leaves the device.
      expect(scope(kPrefWindowGeometry), PrefScope.device);
    });
  });
}

List<String> jsonKeys(Map<String, Object?> body) => ((body['entries'] as Map).keys).cast<String>().toList();
