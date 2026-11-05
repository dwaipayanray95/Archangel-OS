import 'dart:convert';

import 'package:flutter/painting.dart';

import '../../data/app_state.dart';
import '../../services/local_kv_store.dart';
import '../../services/prefs_sync_service.dart';

/// What Desktop mode remembers about the last time it was used, so the same
/// screens come back (phase 2b of docs/dev/prefs-sync.md).
///
/// The two halves travel differently:
/// - [open] is *which* screens were open, back to front. It is a `cloud` pref
///   and follows the person to their other devices.
/// - [geometry] is *where* they were. It is a `device` pref and never leaves
///   this machine: a rectangle that fits one screen means nothing on another.
///   A screen with no rectangle here is laid out natively.
class DeskSession {
  const DeskSession({required this.open, this.geometry = const {}});

  final List<AxSection> open;
  final Map<AxSection, Rect> geometry;

  static String encodeOpen(List<AxSection> open) => jsonEncode([for (final s in open) s.name]);

  static String encodeGeometry(Map<AxSection, Rect> geometry) => jsonEncode({
    for (final e in geometry.entries)
      e.key.name: [e.value.left.round(), e.value.top.round(), e.value.width.round(), e.value.height.round()],
  });

  /// Reads the written-down list; unknown or repeated names are skipped, so a
  /// newer app's extra screens never break an older one.
  static List<AxSection>? decodeOpen(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is! List) return null;
      final out = <AxSection>[];
      for (final n in j) {
        for (final s in AxSection.values) {
          if (s.name == n && !out.contains(s)) out.add(s);
        }
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  static Map<AxSection, Rect> decodeGeometry(String? raw) {
    final out = <AxSection, Rect>{};
    if (raw == null) return out;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return out;
      for (final s in AxSection.values) {
        final r = j[s.name];
        if (r is List && r.length == 4 && r.every((n) => n is num && n.isFinite)) {
          final n = [for (final v in r) (v as num).toDouble()];
          if (n[2] > 0 && n[3] > 0) out[s] = Rect.fromLTWH(n[0], n[1], n[2], n[3]);
        }
      }
    } catch (_) {}
    return out;
  }
}

/// Reads and writes the [DeskSession]. Goes through the [PrefsSyncService]
/// when there is one (so the screens list is queued for the server);
/// otherwise it only touches the local store.
class DeskSessionStore {
  DeskSessionStore({PrefsSyncService? sync, LocalKvStore? store}) : _sync = sync, _store = store ?? LocalKvStore.instance;

  final PrefsSyncService? _sync;
  final LocalKvStore _store;
  String? _lastOpen;
  String? _lastGeometry;

  /// The last session, or null when none was ever saved (the desktop then
  /// opens its first layout).
  Future<DeskSession?> load() async {
    try {
      final rawOpen = await _store.read(kPrefOpenScreens);
      final open = DeskSession.decodeOpen(rawOpen);
      if (open == null) return null;
      final rawGeometry = await _store.read(kPrefWindowGeometry);
      _lastOpen = DeskSession.encodeOpen(open);
      final geometry = DeskSession.decodeGeometry(rawGeometry);
      _lastGeometry = DeskSession.encodeGeometry(geometry);
      return DeskSession(open: open, geometry: geometry);
    } catch (_) {
      return null;
    }
  }

  /// Notes that [session] is what is already stored (or is just the launch
  /// layout), so only later differences are written.
  void markSaved(DeskSession session) {
    _lastOpen = DeskSession.encodeOpen(session.open);
    _lastGeometry = _geometryOf(session);
  }

  static String _geometryOf(DeskSession session) => DeskSession.encodeGeometry({
    for (final s in session.open)
      if (session.geometry[s] != null) s: session.geometry[s]!,
  });

  /// Saves [session]; a half that has not changed is not written again.
  Future<void> save(DeskSession session) async {
    final open = DeskSession.encodeOpen(session.open);
    final geometry = _geometryOf(session);
    try {
      if (open != _lastOpen) {
        _lastOpen = open;
        await _write(kPrefOpenScreens, open);
      }
      if (geometry != _lastGeometry) {
        _lastGeometry = geometry;
        await _write(kPrefWindowGeometry, geometry);
      }
    } catch (_) {
      // Remembering windows is a convenience.
    }
  }

  Future<void> _write(String key, String value) {
    final sync = _sync;
    return sync != null ? sync.setLocal(key, value) : _store.write(key, value);
  }
}
