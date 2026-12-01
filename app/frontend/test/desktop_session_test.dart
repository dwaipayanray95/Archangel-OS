import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:archangel/data/app_state.dart';
import 'package:archangel/services/prefs_sync_service.dart';
import 'package:archangel/ui/shell/desktop_mode.dart';
import 'package:archangel/ui/shell/desktop_session.dart';

import 'prefs_sync_fakes.dart';

/// Session restore (phase 2b): which screens come back, in what order, and
/// where. Only the screens travel between devices; rectangles stay put.
void main() {
  final disposables = <ChangeNotifier>[];
  tearDown(() {
    for (final d in disposables) {
      d.dispose();
    }
    disposables.clear();
  });

  DesktopWindows desk([Size area = const Size(1200, 700)]) {
    final d = DesktopWindows()..area = area;
    disposables.add(d);
    return d;
  }

  group('writing it down', () {
    test('screens round-trip, unknown and repeated names are dropped', () {
      expect(DeskSession.decodeOpen(DeskSession.encodeOpen([AxSection.files, AxSection.home])), [AxSection.files, AxSection.home]);
      expect(DeskSession.decodeOpen('["files","nope","files","home"]'), [AxSection.files, AxSection.home]);
      expect(DeskSession.decodeOpen('[]'), isEmpty);
      expect(DeskSession.decodeOpen(null), isNull);
      expect(DeskSession.decodeOpen('{"not":"a list"}'), isNull);
      expect(DeskSession.decodeOpen('garbage'), isNull);
    });

    test('rectangles round-trip, bad ones are dropped', () {
      final g = {AxSection.files: const Rect.fromLTWH(10, 20, 400, 300)};
      expect(DeskSession.decodeGeometry(DeskSession.encodeGeometry(g)), g);
      final odd = DeskSession.decodeGeometry('{"files":[1,2,0,5],"home":[1,2,3],"terminal":["a",1,2,3],"apps":[0,0,50,60]}');
      expect(odd.keys, [AxSection.apps]);
      expect(DeskSession.decodeGeometry('nope'), isEmpty);
    });
  });

  group('the window manager', () {
    test('reports the open screens back to front and where they float', () {
      final d = desk()
        ..open(AxSection.files)
        ..open(AxSection.terminal)
        ..open(AxSection.files);
      expect(d.openOrder, [AxSection.terminal, AxSection.files]);
      expect(d.geometry.keys, unorderedEquals([AxSection.terminal, AxSection.files]));
      d.toggleMaximize(AxSection.files);
      expect(
        d.geometry[AxSection.files]!.width,
        lessThan(d.area.width - 10),
        reason: 'a maximized window reports the size it goes back to',
      );
    });

    test('a session brings the same screens back in the same order', () {
      final d = desk();
      d.ensureDefaults(
        session: const DeskSession(
          open: [AxSection.settings, AxSection.files, AxSection.home],
          geometry: {AxSection.files: Rect.fromLTWH(100, 40, 500, 400)},
        ),
      );
      expect(d.seeded, isTrue);
      expect(d.openOrder, [AxSection.settings, AxSection.files, AxSection.home]);
      expect(d.front, AxSection.home);
      expect(d.windowFor(AxSection.files)!.rect, const Rect.fromLTWH(100, 40, 500, 400));
      expect(d.windowFor(AxSection.terminal), isNull, reason: 'the first layout is not mixed in');
    });

    test('screens without a rectangle here are laid out natively, one cascade step apart', () {
      final d = desk();
      d.ensureDefaults(session: const DeskSession(open: [AxSection.files, AxSection.terminal, AxSection.home]));
      final lefts = [for (final s in d.openOrder) d.windowFor(s)!.rect.left];
      expect(lefts, [60, 92, 124]);
      for (final w in d.windows) {
        expect(w.rect.width, greaterThanOrEqualTo(kDeskMinWindow.width));
        expect(w.rect.height, greaterThanOrEqualTo(kDeskMinWindow.height));
      }
    });

    test('a rectangle from a bigger screen is brought inside a smaller one', () {
      final d = desk(const Size(500, 400));
      d.ensureDefaults(
        session: const DeskSession(open: [AxSection.files], geometry: {AxSection.files: Rect.fromLTWH(1800, 900, 1600, 1000)}),
      );
      final r = d.windowFor(AxSection.files)!.rect;
      expect(r.width, lessThanOrEqualTo(500));
      expect(r.height, lessThanOrEqualTo(400));
      expect(r.left, lessThan(500));
      expect(r.top, lessThan(400));
    });

    test('a desk that was left empty is restored empty, not refilled', () {
      final d = desk()..ensureDefaults(session: const DeskSession(open: []));
      expect(d.isEmpty, isTrue);
      expect(d.seeded, isTrue);
    });

    test('with no session the first layout is the usual one', () {
      final d = desk()..ensureDefaults();
      expect(d.openOrder.toSet(), {AxSection.home, AxSection.terminal, AxSection.files});
    });

    test('a session is used once: a later call does not redo the desk', () {
      final d = desk()
        ..ensureDefaults(session: const DeskSession(open: [AxSection.files]))
        ..open(AxSection.apps);
      d.ensureDefaults(session: const DeskSession(open: [AxSection.home]));
      expect(d.openOrder, [AxSection.files, AxSection.apps]);
    });
  });

  group('the store', () {
    test('never saved means the first layout (null)', () async {
      expect(await DeskSessionStore(store: MemoryKvStore()).load(), isNull);
    });

    test('without sync it only touches the local store', () async {
      final kv = MemoryKvStore();
      final store = DeskSessionStore(store: kv);
      await store.save(const DeskSession(open: [AxSection.files], geometry: {AxSection.files: Rect.fromLTWH(1, 2, 300, 200)}));
      expect(kv.data[kPrefOpenScreens], '["files"]');
      final back = await DeskSessionStore(store: kv).load();
      expect(back!.open, [AxSection.files]);
      expect(back.geometry[AxSection.files], const Rect.fromLTWH(1, 2, 300, 200));
    });

    test('the screens go to the server and the rectangles do not', () async {
      final server = FakePrefsServer();
      final kv = MemoryKvStore({kPrefsDeviceIdKey: 'mac-1'});
      final sync = PrefsSyncService(transport: server.transport(), store: kv, debounce: null, pollInterval: null, deviceClass: 'desktop');
      disposables.add(sync);
      await sync.bind('srv');
      await DeskSessionStore(
        sync: sync,
        store: kv,
      ).save(const DeskSession(open: [AxSection.files, AxSection.terminal], geometry: {AxSection.files: Rect.fromLTWH(1, 2, 300, 200)}));
      await sync.syncNow();
      expect(jsonDecode(server.valueOf(kPrefOpenScreens)!), ['files', 'terminal']);
      expect(server.keys.where((k) => k.contains('geometry')), isEmpty);
      expect(kv.data[kPrefWindowGeometry], isNotNull, reason: 'kept on this device');
    });

    test('a half that did not change is not written again', () async {
      final kv = _CountingStore();
      final store = DeskSessionStore(store: kv);
      const s = DeskSession(open: [AxSection.files], geometry: {AxSection.files: Rect.fromLTWH(1, 2, 300, 200)});
      await store.save(s);
      await store.save(s);
      await store.save(const DeskSession(open: [AxSection.files], geometry: {AxSection.files: Rect.fromLTWH(5, 2, 300, 200)}));
      expect(kv.writes[kPrefOpenScreens], 1);
      expect(kv.writes[kPrefWindowGeometry], 2);
    });
  });

  group('across devices', () {
    test('another Mac reopens the same screens, laid out for itself', () async {
      final server = FakePrefsServer();

      Future<(PrefsSyncService, MemoryKvStore)> mac(String id) async {
        final kv = MemoryKvStore({kPrefsDeviceIdKey: id});
        final sync = PrefsSyncService(transport: server.transport(), store: kv, debounce: null, pollInterval: null, deviceClass: 'desktop');
        disposables.add(sync);
        await sync.bind('srv');
        return (sync, kv);
      }

      final (a, aKv) = await mac('mac-1');
      final (b, bKv) = await mac('mac-2');
      final left = desk(const Size(1600, 900))
        ..open(AxSection.terminal)
        ..open(AxSection.settings)
        ..open(AxSection.files);
      left.move(AxSection.files, const Offset(300, 200));
      await DeskSessionStore(sync: a, store: aKv).save(DeskSession(open: left.openOrder, geometry: left.geometry));
      await a.syncNow();
      await b.syncNow();

      final restored = await DeskSessionStore(sync: b, store: bKv).load();
      expect(restored!.open, [AxSection.terminal, AxSection.settings, AxSection.files]);
      expect(restored.geometry, isEmpty, reason: 'rectangles never crossed over');

      final right = desk(const Size(700, 500))..ensureDefaults(session: restored);
      expect(right.openOrder, [AxSection.terminal, AxSection.settings, AxSection.files]);
      for (final w in right.windows) {
        expect(w.rect.left, lessThan(700), reason: 'placed for this screen');
        expect(w.rect.width, lessThanOrEqualTo(700));
      }
      expect(right.windowFor(AxSection.files)!.rect, isNot(left.windowFor(AxSection.files)!.rect));
    });

    test('a phone reads the same list but has no windows to put it in', () async {
      final server = FakePrefsServer()..seed(kPrefOpenScreens, '["files","terminal"]');
      final kv = MemoryKvStore({kPrefsDeviceIdKey: 'phone-1'});
      final sync = PrefsSyncService(transport: server.transport(), store: kv, debounce: null, pollInterval: null, deviceClass: 'phone');
      disposables.add(sync);
      await sync.bind('srv');
      await sync.syncNow();
      final restored = await DeskSessionStore(sync: sync, store: kv).load();
      expect(restored!.open, [AxSection.files, AxSection.terminal]);
      expect(restored.geometry, isEmpty);
    });
  });
}

class _CountingStore extends MemoryKvStore {
  final Map<String, int> writes = {};

  @override
  Future<void> write(String key, String value) {
    writes[key] = (writes[key] ?? 0) + 1;
    return super.write(key, value);
  }
}
