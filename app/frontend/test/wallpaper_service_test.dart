import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:archangel/services/wallpaper_service.dart';

import 'prefs_sync_fakes.dart';
import 'wallpaper_fakes.dart';

const _pic = '/home/me/Pictures/dawn.png';

void main() {
  late FakeWallpaperSource server;
  late MemoryWallpaperCache cache;
  late MemoryKvStore kv;
  final services = <WallpaperService>[];

  /// One launch of the app: a service over the same cache and index.
  WallpaperService launch({int maxBytes = kWallpaperMaxBytes}) {
    final s = WallpaperService(source: server, cache: cache, store: kv, maxBytes: maxBytes);
    services.add(s);
    return s;
  }

  setUp(() {
    server = FakeWallpaperSource()..put(_pic, kTinyPng);
    cache = MemoryWallpaperCache();
    kv = MemoryKvStore();
  });
  tearDown(() {
    for (final s in services) {
      s.dispose();
    }
    services.clear();
  });

  group('what is a picture', () {
    test('by name', () {
      expect(looksLikeWallpaperName('a.PNG'), isTrue);
      expect(looksLikeWallpaperName('a.jpeg'), isTrue);
      expect(looksLikeWallpaperName('notes.txt'), isFalse);
      expect(looksLikeWallpaperName('png'), isFalse);
    });

    test('by first bytes, so a renamed file is caught', () {
      expect(sniffImageType(kTinyPng), 'png');
      expect(sniffImageType(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0])), 'jpeg');
      expect(sniffImageType(Uint8List.fromList('GIF89a....'.codeUnits)), 'gif');
      expect(sniffImageType(Uint8List.fromList('RIFF....WEBPVP8 '.codeUnits)), 'webp');
      expect(sniffImageType(Uint8List.fromList('just some words'.codeUnits)), isNull);
      expect(sniffImageType(Uint8List(0)), isNull);
    });
  });

  group('no wallpaper chosen', () {
    test('nothing to show and nothing to say', () async {
      final s = launch();
      await s.show(null);
      expect(s.status, WallpaperStatus.none);
      expect(s.image, isNull);
      expect(s.message, isNull);
      await s.show('');
      expect(s.status, WallpaperStatus.none);
      expect(server.listed, isEmpty);
    });
  });

  group('cached by content hash', () {
    test('the first show downloads once and keeps a copy', () async {
      final s = launch();
      await s.show(_pic, serverKey: 'srv');
      expect(s.status, WallpaperStatus.ready);
      expect(s.image, isNotNull);
      expect(s.message, isNull);
      expect(server.fetched, [_pic]);
      expect(cache.data, hasLength(1));
      // Named by the hash of what it holds.
      expect(cache.data.keys.single, matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('the next launch shows the copy at once and does not download again', () async {
      await launch().show(_pic, serverKey: 'srv');
      server.fetched.clear();
      server.gate = Completer<void>(); // the server is slow to answer

      final again = launch();
      final shown = again.show(_pic, serverKey: 'srv');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(again.status, WallpaperStatus.ready, reason: 'the copy shows before the server answers');
      expect(again.image, isNotNull);

      server.gate!.complete();
      await shown;
      expect(again.status, WallpaperStatus.ready);
      expect(server.fetched, isEmpty, reason: 'size and date unchanged: no download');
      expect(cache.writes, 1);
    });

    test('a changed picture is downloaded again and cached under its own hash', () async {
      await launch().show(_pic, serverKey: 'srv');
      server.put(_pic, otherPng(), mtime: 't2');
      final again = launch();
      await again.show(_pic, serverKey: 'srv');
      expect(server.fetched, [_pic, _pic]);
      expect(cache.data, hasLength(2));
      expect(again.status, WallpaperStatus.ready);
    });

    test('two servers do not share what they remember', () async {
      await launch().show(_pic, serverKey: 'one');
      server.fetched.clear();
      await launch().show(_pic, serverKey: 'two');
      expect(server.fetched, [_pic], reason: 'the same path on another server is another picture');
    });

    test('the same picture under two names is kept once', () async {
      server.put('/home/me/copy.png', kTinyPng);
      final s = launch();
      await s.show(_pic, serverKey: 'srv');
      await s.show('/home/me/copy.png', serverKey: 'srv');
      expect(cache.data, hasLength(1));
    });
  });

  group('when it goes wrong', () {
    test('deleted on the server: calm words, nothing broken, and it is forgotten', () async {
      await launch().show(_pic, serverKey: 'srv');
      server.remove(_pic);
      final s = launch();
      await s.show(_pic, serverKey: 'srv');
      expect(s.status, WallpaperStatus.missing);
      expect(s.image, isNull);
      expect(s.message, contains('"dawn.png"'));
      expect(s.message, contains("isn't on your server any more"));
      expect(s.message, contains('normal wallpaper'));

      // A later launch does not resurrect it from the copy.
      final later = launch();
      await later.show(_pic, serverKey: 'srv');
      expect(later.status, WallpaperStatus.missing);
    });

    test('moved away (its folder is gone) reads the same', () async {
      final s = launch();
      await s.show('/home/me/Old pictures/dawn.png', serverKey: 'srv');
      expect(s.status, WallpaperStatus.missing);
      expect(s.image, isNull);
    });

    test('not a picture, whatever the name says', () async {
      server.put('/home/me/fake.jpg', Uint8List.fromList('this is text'.codeUnits));
      final s = launch();
      await s.show('/home/me/fake.jpg', serverKey: 'srv');
      expect(s.status, WallpaperStatus.notImage);
      expect(s.image, isNull);
      expect(s.message, contains("isn't a picture"));
      expect(cache.data, isEmpty, reason: 'nothing worth keeping');
    });

    test('a very large picture is refused without downloading it', () async {
      server.put('/home/me/huge.png', kTinyPng, size: 40 * 1024 * 1024);
      final s = launch();
      await s.show('/home/me/huge.png', serverKey: 'srv');
      expect(s.status, WallpaperStatus.tooLarge);
      expect(s.message, contains('too big'));
      expect(s.message, contains('25 MB'));
      expect(s.image, isNull);
      expect(cache.data, isEmpty);
    });

    test('the server cannot be reached and there is a copy: the copy keeps showing', () async {
      await launch().show(_pic, serverKey: 'srv');
      server.unreachable = true;
      final s = launch();
      await s.show(_pic, serverKey: 'srv');
      expect(s.status, WallpaperStatus.ready);
      expect(s.image, isNotNull);
      expect(s.usingSavedCopy, isTrue);
      expect(s.message, contains('saved copy'));
    });

    test('and when the server comes back it is a normal picture again', () async {
      await launch().show(_pic, serverKey: 'srv');
      server.unreachable = true;
      final s = launch();
      await s.show(_pic, serverKey: 'srv');
      server.unreachable = false;
      await s.show(_pic, serverKey: 'srv');
      expect(s.usingSavedCopy, isFalse);
      expect(s.message, isNull);
    });

    test('no copy and no server: the normal wallpaper stays, with a reason', () async {
      server.unreachable = true;
      final s = launch();
      await s.show(_pic, serverKey: 'srv');
      expect(s.status, WallpaperStatus.unavailable);
      expect(s.image, isNull);
      expect(s.message, contains("Can't reach your server"));
    });

    test('a server that says no', () async {
      server.denied = true;
      final s = launch();
      await s.show(_pic, serverKey: 'srv');
      expect(s.status, WallpaperStatus.denied);
      expect(s.message, contains("wouldn't let Archangel open"));
    });

    test('no source at all (not paired) is the same as unreachable', () async {
      final s = WallpaperService(cache: cache, store: kv);
      services.add(s);
      await s.show(_pic);
      expect(s.status, WallpaperStatus.unavailable);
    });

    test('a newer choice wins over a slower older one', () async {
      server.put('/home/me/b.png', otherPng());
      final slow = Completer<void>();
      server.gate = slow;
      final s = launch();
      final first = s.show(_pic, serverKey: 'srv');
      await Future<void>.delayed(Duration.zero);
      server.gate = null;
      await s.show('/home/me/b.png', serverKey: 'srv');
      slow.complete();
      await first;
      expect(s.path, '/home/me/b.png');
      expect(s.status, WallpaperStatus.ready);
    });
  });

  group('prepare: checking a pick before it is saved', () {
    test('a good picture is fetched and kept, nothing else changes', () async {
      final s = launch();
      expect(await s.prepare(_pic, serverKey: 'srv', sizeBytes: kTinyPng.length, mtime: 't1'), WallpaperStatus.ready);
      expect(s.status, WallpaperStatus.none);
      expect(cache.data, hasLength(1));
      // Showing it afterwards needs no download.
      server.fetched.clear();
      await s.show(_pic, serverKey: 'srv');
      expect(server.fetched, isEmpty);
    });

    test('a name that is not a picture never touches the server', () async {
      expect(await launch().prepare('/home/me/notes.txt'), WallpaperStatus.notImage);
      expect(server.fetched, isEmpty);
    });

    test('a size over the limit never touches the server', () async {
      expect(await launch().prepare(_pic, sizeBytes: 26 * 1024 * 1024), WallpaperStatus.tooLarge);
      expect(server.fetched, isEmpty);
    });

    test('gone, unreachable and refused say so', () async {
      expect(await launch().prepare('/home/me/none.png'), WallpaperStatus.missing);
      server.unreachable = true;
      expect(await launch().prepare(_pic), WallpaperStatus.unavailable);
      server.unreachable = false;
      server.denied = true;
      expect(await launch().prepare(_pic), WallpaperStatus.denied);
    });
  });

  group('the cache on disk', () {
    test('keeps what it is given and trims the oldest', () async {
      final dir = await Directory.systemTemp.createTemp('wallpaper_cache_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final disk = FileWallpaperCache(directory: () async => dir, maxFiles: 2);
      String h(int i) => i.toRadixString(16).padLeft(64, '0');
      for (var i = 1; i <= 3; i++) {
        await disk.write(h(i), Uint8List.fromList([i]));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await disk.read(h(3)), [3]);
      expect(await disk.read(h(2)), [2]);
      expect(await disk.read(h(1)), isNull);
      expect(await disk.read('../../etc/passwd'), isNull, reason: 'a hash is never a path');
    });
  });
}
