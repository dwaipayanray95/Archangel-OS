import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archangel/models/file_entry.dart';
import 'package:archangel/services/files_service.dart';
import 'package:archangel/services/wallpaper_service.dart';

/// A tiny real PNG (1x1), so the first bytes are those of a picture.
final Uint8List kTinyPng = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

/// A different picture (one byte differs), so it hashes differently.
Uint8List otherPng() => Uint8List.fromList([...kTinyPng, 0]);

/// The server's storage as the wallpaper sees it: no network, no disk.
class FakeWallpaperSource implements WallpaperSource {
  final Map<String, Uint8List> files = {};
  final Map<String, String> mtimes = {};

  /// Sizes to report instead of the real length (to fake a huge file).
  final Map<String, int> sizes = {};
  final Set<String> dirs = {};

  /// True makes every call fail to arrive.
  bool unreachable = false;

  /// True makes the server refuse every call.
  bool denied = false;

  /// When set, [list] waits for it (the server answering slowly).
  Completer<void>? gate;

  final List<String> listed = [];
  final List<String> fetched = [];

  void put(String path, Uint8List bytes, {String mtime = 't1', int? size}) {
    files[path] = bytes;
    mtimes[path] = mtime;
    if (size != null) sizes[path] = size;
  }

  void remove(String path) => files.remove(path);

  static String _parent(String path) {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '/' : path.substring(0, i);
  }

  static String _norm(String dir) => dir.isEmpty ? '/' : dir;

  Set<String> get _allDirs {
    final out = <String>{'/', ...dirs};
    for (final f in [...files.keys, ...dirs]) {
      var d = _parent(f);
      while (d != '/') {
        out.add(d);
        d = _parent(d);
      }
    }
    return out;
  }

  @override
  Future<DirectoryPeek> list(String dir) async {
    listed.add(dir);
    final g = gate;
    if (g != null) await g.future;
    if (unreachable) return const DirectoryPeek(FileAccess.unreachable);
    if (denied) return const DirectoryPeek(FileAccess.denied);
    final d = _norm(dir);
    if (!_allDirs.contains(d)) return const DirectoryPeek(FileAccess.notFound);
    final entries = <FileEntryModel>[
      for (final sub in _allDirs)
        if (sub != '/' && _parent(sub) == d)
          FileEntryModel(
            name: sub.substring(sub.lastIndexOf('/') + 1),
            path: sub,
            kind: 'dir',
            sizeBytes: 0,
            size: '—',
            perms: 'drwxr-xr-x',
            mtime: '',
          ),
      for (final f in files.entries)
        if (_parent(f.key) == d)
          FileEntryModel(
            name: f.key.substring(f.key.lastIndexOf('/') + 1),
            path: f.key,
            kind: 'file',
            sizeBytes: sizes[f.key] ?? f.value.length,
            size: '${sizes[f.key] ?? f.value.length} B',
            perms: '-rw-r--r--',
            mtime: mtimes[f.key] ?? '',
          ),
    ];
    return DirectoryPeek(
      FileAccess.ok,
      DirectoryListingModel(path: d, parent: _parent(d), entries: entries, totalEntries: entries.length, readable: true),
    );
  }

  @override
  Future<FileFetch> fetch(String path, {required int maxBytes}) async {
    fetched.add(path);
    if (unreachable) return const FileFetch(FileAccess.unreachable);
    if (denied) return const FileFetch(FileAccess.denied);
    final bytes = files[path];
    if (bytes == null) return const FileFetch(FileAccess.notFound);
    if ((sizes[path] ?? bytes.length) > maxBytes) return const FileFetch(FileAccess.ok, tooLarge: true);
    return FileFetch(FileAccess.ok, bytes: bytes);
  }
}

/// A cache that lives in memory.
class MemoryWallpaperCache implements WallpaperCache {
  final Map<String, Uint8List> data = {};
  int writes = 0;

  @override
  Future<Uint8List?> read(String hash) async => data[hash];

  @override
  Future<void> write(String hash, Uint8List bytes) async {
    writes++;
    data[hash] = bytes;
  }
}
