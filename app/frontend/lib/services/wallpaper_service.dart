import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../models/file_entry.dart';
import 'archangeld_connection.dart';
import 'files_service.dart';
import 'local_kv_store.dart';

// The desktop wallpaper picked from the person's own server (phase 2b of
// docs/dev/prefs-sync.md). The pref holds a path into server storage; this
// service turns that path into an image, keeps a copy on this device named
// after the image's content hash so it is not downloaded again at every
// launch, and says calmly what went wrong when it cannot.

/// The biggest picture used as a wallpaper. Anything larger is refused
/// without being downloaded (it would only be shrunk to the screen anyway).
const int kWallpaperMaxBytes = 25 * 1024 * 1024;

/// What the cache remembers per server lives under this prefix plus the
/// server key: path to {hash, size, mtime}.
const String kWallpaperIndexPrefix = 'wallpaper_cache/';

/// How many pictures the cache keeps on disk before the oldest go.
const int kWallpaperCacheFiles = 6;

/// The file types a wallpaper may be.
const Set<String> kWallpaperExtensions = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'};

/// Whether [name] ends like a picture Archangel can show.
bool looksLikeWallpaperName(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 && kWallpaperExtensions.contains(name.substring(dot + 1).toLowerCase());
}

/// The kind of picture [b] is by its first bytes, or null when it is not one
/// (a renamed text file, a PDF, a half-uploaded file).
String? sniffImageType(Uint8List b) {
  bool at(int offset, List<int> magic) {
    if (b.length < offset + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (b[offset + i] != magic[i]) return false;
    }
    return true;
  }

  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'png';
  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'jpeg';
  if (at(0, const [0x47, 0x49, 0x46, 0x38])) return 'gif';
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) && at(8, const [0x57, 0x45, 0x42, 0x50])) return 'webp';
  if (b.length > 26 && at(0, const [0x42, 0x4D])) return 'bmp';
  return null;
}

/// Where wallpaper pictures come from: the person's server.
abstract class WallpaperSource {
  Future<DirectoryPeek> list(String dir);
  Future<FileFetch> fetch(String path, {required int maxBytes});
}

/// [WallpaperSource] over [FilesService], so the picture is read the same
/// way the Files screen reads files.
class FilesWallpaperSource implements WallpaperSource {
  FilesWallpaperSource(this.files, this.backend);

  final FilesService files;
  final ArchangeldConnection backend;

  @override
  Future<DirectoryPeek> list(String dir) {
    files.attachBackend(backend);
    return files.peekDirectory(dir);
  }

  @override
  Future<FileFetch> fetch(String path, {required int maxBytes}) {
    files.attachBackend(backend);
    return files.fetchFileBytes(path, maxBytes: maxBytes);
  }
}

/// Where cached pictures are kept, by content hash.
abstract class WallpaperCache {
  Future<Uint8List?> read(String hash);
  Future<void> write(String hash, Uint8List bytes);
}

/// [WallpaperCache] in a folder next to the app's other local state.
class FileWallpaperCache implements WallpaperCache {
  FileWallpaperCache({Future<Directory> Function()? directory, this.maxFiles = kWallpaperCacheFiles}) : _directory = directory;

  final Future<Directory> Function()? _directory;
  final int maxFiles;

  Future<Directory> _dir() async {
    final base = await (_directory?.call() ?? getApplicationSupportDirectory());
    final dir = Directory('${base.path}/wallpapers');
    await dir.create(recursive: true);
    return dir;
  }

  static bool _safe(String hash) => RegExp(r'^[0-9a-f]{16,128}$').hasMatch(hash);

  @override
  Future<Uint8List?> read(String hash) async {
    if (!_safe(hash)) return null;
    try {
      final f = File('${(await _dir()).path}/$hash.img');
      return await f.exists() ? await f.readAsBytes() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String hash, Uint8List bytes) async {
    if (!_safe(hash)) return;
    try {
      final dir = await _dir();
      await File('${dir.path}/$hash.img').writeAsBytes(bytes, flush: true);
      final files = [
        for (final e in dir.listSync())
          if (e is File && e.path.endsWith('.img')) e,
      ]..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      for (final old in files.skip(maxFiles)) {
        try {
          old.deleteSync();
        } catch (_) {}
      }
    } catch (_) {
      // A cache that cannot be written only costs a download next time.
    }
  }
}

/// Where the wallpaper stands.
enum WallpaperStatus {
  /// No picture from the server is chosen.
  none,

  /// Fetching, nothing to show yet.
  loading,

  /// [WallpaperService.image] is ready to paint.
  ready,

  /// The server says the file is not there (deleted or moved).
  missing,

  /// The server would not let the app open it.
  denied,

  /// The file is not a picture the app can show.
  notImage,

  /// The picture is bigger than [kWallpaperMaxBytes].
  tooLarge,

  /// The server could not be reached and there is no saved copy.
  unavailable,
}

/// What to tell the person about a wallpaper that is not simply showing, in
/// plain words. Null when there is nothing to say. [fileName] is the picture's
/// file name.
String? wallpaperStatusMessage(WallpaperStatus status, String fileName, {bool savedCopy = false, int maxBytes = kWallpaperMaxBytes}) {
  final name = '"$fileName"';
  return switch (status) {
    WallpaperStatus.none => null,
    WallpaperStatus.ready => savedCopy ? "Can't reach your server just now, so the saved copy of $name is showing." : null,
    WallpaperStatus.loading => 'Getting $name from your server…',
    WallpaperStatus.missing =>
      "$name isn't on your server any more, so the normal wallpaper is showing. Pick another picture, or choose a built-in one.",
    WallpaperStatus.denied =>
      "Your server wouldn't let Archangel open $name, so the normal wallpaper is showing. Pick another picture, or choose a built-in one.",
    WallpaperStatus.notImage =>
      "$name isn't a picture Archangel can show, so the normal wallpaper is showing. Pick a PNG, JPG, WebP, GIF or BMP.",
    WallpaperStatus.tooLarge =>
      '$name is too big to use as a wallpaper (over ${maxBytes ~/ (1024 * 1024)} MB), so the normal wallpaper is showing. Pick a smaller picture.',
    WallpaperStatus.unavailable =>
      "Can't reach your server, and $name hasn't been saved on this device yet, so the normal wallpaper is showing until it's back.",
  };
}

class _CacheEntry {
  const _CacheEntry(this.hash, this.size, this.mtime);
  final String hash;
  final int size;
  final String mtime;

  Map<String, Object?> toJson() => {'hash': hash, 'size': size, 'mtime': mtime};

  static _CacheEntry? fromJson(Object? j) {
    if (j is! Map || j['hash'] is! String) return null;
    return _CacheEntry(j['hash'] as String, (j['size'] as num?)?.toInt() ?? 0, j['mtime'] is String ? j['mtime'] as String : '');
  }
}

/// Turns the wallpaper path pref into an image and keeps it ready.
///
/// Nothing here throws and nothing blocks the desktop: [status] and [image]
/// change as the answer arrives, and the desktop paints its built-in
/// wallpaper whenever there is no [image].
class WallpaperService extends ChangeNotifier {
  WallpaperService({WallpaperSource? source, WallpaperCache? cache, LocalKvStore? store, this.maxBytes = kWallpaperMaxBytes})
    : _source = source,
      _cache = cache ?? FileWallpaperCache(),
      _store = store ?? LocalKvStore.instance;

  final WallpaperSource? _source;
  final WallpaperCache _cache;
  final LocalKvStore _store;

  /// The largest picture accepted, in bytes.
  final int maxBytes;

  WallpaperStatus _status = WallpaperStatus.none;
  String? _path;
  ImageProvider? _image;
  bool _savedCopy = false;
  int _gen = 0;
  bool _disposed = false;

  WallpaperStatus get status => _status;

  /// The server path being shown (or tried), or null.
  String? get path => _path;

  /// The picture to paint, only while [status] is [WallpaperStatus.ready].
  ImageProvider? get image => _status == WallpaperStatus.ready ? _image : null;

  /// The picture on screen is the copy kept on this device because the
  /// server could not be reached just now.
  bool get usingSavedCopy => _savedCopy && _status == WallpaperStatus.ready;

  /// The file name of [path].
  String get fileName => _nameOf(_path ?? '');

  /// What to tell the person, in plain words, or null when all is well.
  String? get message => wallpaperStatusMessage(_status, fileName, savedCopy: usingSavedCopy, maxBytes: maxBytes);

  /// Lists a server folder for the picker (never throws).
  Future<DirectoryPeek> list(String dir) async {
    final source = _source;
    if (source == null) return const DirectoryPeek(FileAccess.unreachable);
    try {
      return await source.list(dir);
    } catch (_) {
      return const DirectoryPeek(FileAccess.unreachable);
    }
  }

  static String _nameOf(String path) => path.substring(path.lastIndexOf('/') + 1);
  static String _parentOf(String path) {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '/' : path.substring(0, i);
  }

  // ---- showing the pref ----

  /// Shows the picture at [path] (null for none) for the server [serverKey].
  /// Uses the copy on this device first, then checks the server in the
  /// background and updates if the picture changed or is gone.
  Future<void> show(String? path, {String? serverKey}) async {
    final gen = ++_gen;
    if (path == null || path.isEmpty) {
      _set(WallpaperStatus.none, path: null, image: null);
      return;
    }
    final key = serverKey ?? '_local';
    final index = await _readIndex(key);
    final entry = index[path];
    final cached = entry == null ? null : await _cache.read(entry.hash);
    if (gen != _gen) return;
    if (cached != null) {
      _set(WallpaperStatus.ready, path: path, image: _provider(cached));
    } else {
      _set(WallpaperStatus.loading, path: path, image: null);
    }
    await _revalidate(gen, path, key, entry, haveCopy: cached != null);
  }

  Future<void> _revalidate(int gen, String path, String key, _CacheEntry? entry, {required bool haveCopy}) async {
    final source = _source;
    if (source == null) {
      if (!haveCopy) _set(WallpaperStatus.unavailable, path: path, image: null);
      return;
    }
    final peek = await source.list(_parentOf(path));
    if (gen != _gen) return;
    switch (peek.access) {
      case FileAccess.unreachable:
        if (haveCopy) {
          _set(WallpaperStatus.ready, path: path, image: _image, savedCopy: true);
        } else {
          _set(WallpaperStatus.unavailable, path: path, image: null);
        }
        return;
      case FileAccess.denied:
        _set(WallpaperStatus.denied, path: path, image: null);
        return;
      case FileAccess.notFound:
        await _forget(key, path);
        _set(WallpaperStatus.missing, path: path, image: null);
        return;
      case FileAccess.ok:
        break;
    }
    final listing = peek.listing!;
    final name = _nameOf(path);
    FileEntryModel? file;
    for (final e in listing.entries) {
      if (e.name == name && !e.isDir) file = e;
    }
    if (file == null && listing.totalEntries <= listing.entries.length) {
      await _forget(key, path);
      _set(WallpaperStatus.missing, path: path, image: null);
      return;
    }
    final size = file?.sizeBytes;
    final mtime = file?.mtime ?? '';
    if (haveCopy && entry != null && file != null && entry.size == size && entry.mtime == mtime) {
      _set(WallpaperStatus.ready, path: path, image: _image);
      return;
    }
    final outcome = await _download(path, key, size: size, mtime: mtime);
    if (gen != _gen) return;
    if (outcome.status == WallpaperStatus.unavailable && haveCopy) {
      _set(WallpaperStatus.ready, path: path, image: _image, savedCopy: true);
    } else if (outcome.status == WallpaperStatus.ready) {
      _set(WallpaperStatus.ready, path: path, image: _provider(outcome.bytes!));
    } else {
      _set(outcome.status, path: path, image: null);
    }
  }

  /// Checks that [path] can be used as a wallpaper, fetching and keeping a
  /// copy on the way, without changing what is on screen. The picker calls
  /// it before the choice is saved, so a bad pick never reaches the pref.
  /// Returns [WallpaperStatus.ready] when the picture is good.
  Future<WallpaperStatus> prepare(String path, {String? serverKey, int? sizeBytes, String mtime = ''}) async {
    if (!looksLikeWallpaperName(_nameOf(path))) return WallpaperStatus.notImage;
    if (sizeBytes != null && sizeBytes > maxBytes) return WallpaperStatus.tooLarge;
    return (await _download(path, serverKey ?? '_local', size: sizeBytes, mtime: mtime)).status;
  }

  Future<({WallpaperStatus status, Uint8List? bytes})> _download(String path, String key, {int? size, String mtime = ''}) async {
    final source = _source;
    if (source == null) return (status: WallpaperStatus.unavailable, bytes: null);
    final FileFetch got;
    try {
      got = await source.fetch(path, maxBytes: maxBytes);
    } catch (_) {
      return (status: WallpaperStatus.unavailable, bytes: null);
    }
    switch (got.access) {
      case FileAccess.unreachable:
        return (status: WallpaperStatus.unavailable, bytes: null);
      case FileAccess.denied:
        return (status: WallpaperStatus.denied, bytes: null);
      case FileAccess.notFound:
        await _forget(key, path);
        return (status: WallpaperStatus.missing, bytes: null);
      case FileAccess.ok:
        break;
    }
    if (got.tooLarge) return (status: WallpaperStatus.tooLarge, bytes: null);
    final bytes = got.bytes;
    if (bytes == null || sniffImageType(bytes) == null) return (status: WallpaperStatus.notImage, bytes: null);
    final hash = await _hash(bytes);
    await _cache.write(hash, bytes);
    final index = await _readIndex(key);
    index[path] = _CacheEntry(hash, size ?? bytes.length, mtime);
    await _writeIndex(key, index);
    return (status: WallpaperStatus.ready, bytes: bytes);
  }

  static Future<String> _hash(Uint8List bytes) async {
    final h = await Sha256().hash(bytes);
    return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  // ---- the index ----

  Future<Map<String, _CacheEntry>> _readIndex(String key) async {
    final out = <String, _CacheEntry>{};
    try {
      final raw = await _store.read('$kWallpaperIndexPrefix$key');
      final j = raw == null ? null : jsonDecode(raw);
      if (j is Map) {
        for (final e in j.entries) {
          final entry = _CacheEntry.fromJson(e.value);
          if (e.key is String && entry != null) out[e.key as String] = entry;
        }
      }
    } catch (_) {}
    return out;
  }

  Future<void> _writeIndex(String key, Map<String, _CacheEntry> index) async {
    try {
      await _store.write('$kWallpaperIndexPrefix$key', jsonEncode({for (final e in index.entries) e.key: e.value.toJson()}));
    } catch (_) {}
  }

  Future<void> _forget(String key, String path) async {
    final index = await _readIndex(key);
    if (index.remove(path) != null) await _writeIndex(key, index);
  }

  // ---- state ----

  ImageProvider _provider(Uint8List bytes) =>
      ResizeImage(MemoryImage(bytes), width: 2560, height: 1600, policy: ResizeImagePolicy.fit, allowUpscaling: false);

  void _set(WallpaperStatus status, {required String? path, required ImageProvider? image, bool savedCopy = false}) {
    _status = status;
    _path = path;
    _image = image;
    _savedCopy = savedCopy;
    if (!_disposed) notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
