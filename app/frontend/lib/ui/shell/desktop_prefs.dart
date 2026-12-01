import 'dart:convert';

import 'package:flutter/material.dart';

import '../../data/app_state.dart';
import '../../services/local_kv_store.dart';
import '../../services/prefs_sync_service.dart';

const _kDesktopPrefsKey = 'desktop_prefs';

/// The strip along the dock's edge that brings a hidden dock back.
const double kDockHotZone = 10;

/// Desktop mode wallpapers. [halo] follows the light/dark theme; the others
/// are fixed scenes.
enum DeskWallpaper {
  halo('Halo'),
  aurora('Aurora'),
  mist('Mist'),
  graphite('Graphite'),
  sunrise('Sunrise');

  const DeskWallpaper(this.label);
  final String label;

  /// The painted background, or null for [halo] (the theme's own wallpaper).
  Gradient? get gradient => switch (this) {
    DeskWallpaper.halo => null,
    DeskWallpaper.aurora => const RadialGradient(center: Alignment(1.1, -1.1), radius: 1.4, colors: [Color(0xB3C04BDB), Color(0x00C04BDB)]),
    DeskWallpaper.mist => const RadialGradient(center: Alignment(-0.6, -0.9), radius: 1.4, colors: [Color(0xFFE9E4FF), Color(0x00E9E4FF)]),
    DeskWallpaper.graphite => const RadialGradient(center: Alignment(0, -1.2), radius: 1.4, colors: [Color(0xFF3A3D52), Color(0x003A3D52)]),
    DeskWallpaper.sunrise => const RadialGradient(
      center: Alignment(-1.1, 1.1),
      radius: 1.3,
      colors: [Color(0xFFFF9E7A), Color(0x00FF9E7A)],
    ),
  };

  /// A second glow layered under [gradient].
  Gradient? get secondGlow => switch (this) {
    DeskWallpaper.aurora => const RadialGradient(center: Alignment(-1.1, 1.1), radius: 1.3, colors: [Color(0x8C1EC8FF), Color(0x001EC8FF)]),
    DeskWallpaper.mist => const RadialGradient(center: Alignment(0.9, 0.9), radius: 1.3, colors: [Color(0xFFDDEFF0), Color(0x00DDEFF0)]),
    DeskWallpaper.sunrise => const RadialGradient(
      center: Alignment(1.1, -1.1),
      radius: 1.3,
      colors: [Color(0xFF8C7BFF), Color(0x008C7BFF)],
    ),
    _ => null,
  };

  Color? get base => switch (this) {
    DeskWallpaper.halo => null,
    DeskWallpaper.aurora => const Color(0xFF05060D),
    DeskWallpaper.mist => const Color(0xFFEEF0F5),
    DeskWallpaper.graphite => const Color(0xFF121420),
    DeskWallpaper.sunrise => const Color(0xFF2A1F3D),
  };
}

enum DockPosition { bottom, left, right }

enum DockSize {
  small(36, 18),
  medium(42, 20),
  large(50, 24);

  const DockSize(this.button, this.icon);
  final double button;
  final double icon;
}

/// How the person has arranged Desktop mode: wallpaper, dock and widget.
///
/// Everything is saved on this device. With a [PrefsSyncService] the wallpaper
/// (`cloud`) and the dock and widget (`deviceClass`) also follow the person
/// to their other devices through the server; see docs/dev/prefs-sync.md.
/// The wordmark, subtitle and edge-snapping switches stay on this device.
class DesktopPrefs extends ChangeNotifier {
  DesktopPrefs({PrefsSyncService? sync, LocalKvStore? store}) : _sync = sync, _store = store ?? LocalKvStore.instance {
    _stopListening = sync?.addApplier(_applySynced);
  }

  final PrefsSyncService? _sync;
  final LocalKvStore _store;
  VoidCallback? _stopListening;

  /// The synced keys this class owns.
  static const List<String> syncedKeys = [
    kPrefWallpaper,
    kPrefWallpaperPath,
    kPrefDockPosition,
    kPrefDockSize,
    kPrefDockAutoHide,
    kPrefDockPinned,
    kPrefShowWidget,
  ];

  DeskWallpaper _wallpaper = DeskWallpaper.halo;
  String? _wallpaperPath;
  DockPosition _dockPosition = DockPosition.bottom;
  DockSize _dockSize = DockSize.medium;
  bool _autoHide = false;
  bool _showWidget = true;
  bool _showWallpaperWordmark = true;
  bool _showWallpaperSubtitle = true;
  bool _snapToEdges = true;
  List<AxSection> _pinned = List.of(AxSection.values);

  /// The built-in wallpaper (also what shows when [wallpaperPath] cannot).
  DeskWallpaper get wallpaper => _wallpaper;

  /// A picture on the person's server (a path in server storage), or null.
  /// It sits on top of the built-in [wallpaper] while it can be shown.
  String? get wallpaperPath => _wallpaperPath;
  DockPosition get dockPosition => _dockPosition;
  DockSize get dockSize => _dockSize;
  bool get autoHide => _autoHide;
  bool get showWidget => _showWidget;
  bool get showWallpaperWordmark => _showWallpaperWordmark;
  bool get showWallpaperSubtitle => _showWallpaperSubtitle;

  /// Whether dragging a window to a screen edge snaps it (keyboard snapping is always on).
  bool get snapToEdges => _snapToEdges;

  /// The dock's apps, in order.
  List<AxSection> get pinned => List.unmodifiable(_pinned);

  set wallpaper(DeskWallpaper v) => _set(() => _wallpaper = v, const [kPrefWallpaper]);
  set wallpaperPath(String? v) => _set(() => _wallpaperPath = v == null || v.isEmpty ? null : v, const [kPrefWallpaperPath]);
  set dockPosition(DockPosition v) => _set(() => _dockPosition = v, const [kPrefDockPosition]);
  set dockSize(DockSize v) => _set(() => _dockSize = v, const [kPrefDockSize]);
  set autoHide(bool v) => _set(() => _autoHide = v, const [kPrefDockAutoHide]);
  set showWidget(bool v) => _set(() => _showWidget = v, const [kPrefShowWidget]);
  set showWallpaperWordmark(bool v) => _set(() => _showWallpaperWordmark = v);
  set showWallpaperSubtitle(bool v) => _set(() => _showWallpaperSubtitle = v);
  set snapToEdges(bool v) => _set(() => _snapToEdges = v);

  bool isPinned(AxSection s) => _pinned.contains(s);

  void togglePin(AxSection s) => _set(() => _pinned.contains(s) ? _pinned.remove(s) : _pinned.add(s), const [kPrefDockPinned]);

  /// Moves [s] one place earlier (-1) or later (+1) in the dock.
  void movePin(AxSection s, int by) {
    final i = _pinned.indexOf(s);
    final j = i + by;
    if (i < 0 || j < 0 || j >= _pinned.length) return;
    _set(() {
      _pinned
        ..removeAt(i)
        ..insert(j, s);
    }, const [kPrefDockPinned]);
  }

  void reset() => _set(() {
    _wallpaper = DeskWallpaper.halo;
    _wallpaperPath = null;
    _dockPosition = DockPosition.bottom;
    _dockSize = DockSize.medium;
    _autoHide = false;
    _showWidget = true;
    _showWallpaperWordmark = true;
    _showWallpaperSubtitle = true;
    _snapToEdges = true;
    _pinned = List.of(AxSection.values);
  }, syncedKeys);

  /// Space the dock takes along its edge, so windows stay clear of it.
  /// A dock that hides itself only keeps a thin strip to bring it back.
  EdgeInsets get reserve {
    final depth = _autoHide ? kDockHotZone : _dockSize.button + 44;
    return switch (_dockPosition) {
      DockPosition.bottom => EdgeInsets.only(bottom: depth),
      DockPosition.left => EdgeInsets.only(left: depth),
      DockPosition.right => EdgeInsets.only(right: depth),
    };
  }

  void _set(VoidCallback change, [List<String> keys = const []]) {
    change();
    notifyListeners();
    _save();
    final sync = _sync;
    if (sync == null) return;
    for (final k in keys) {
      final v = _encode(k);
      (v == null ? sync.deleteLocal(k) : sync.setLocal(k, v)).catchError((_) {});
    }
  }

  /// How a synced pref is written down (null: no value, the default).
  String? _encode(String key) => switch (key) {
    kPrefWallpaper => _wallpaper.name,
    kPrefWallpaperPath => _wallpaperPath,
    kPrefDockPosition => _dockPosition.name,
    kPrefDockSize => _dockSize.name,
    kPrefDockAutoHide => _autoHide.toString(),
    kPrefDockPinned => jsonEncode([for (final s in _pinned) s.name]),
    kPrefShowWidget => _showWidget.toString(),
    _ => null,
  };

  /// Takes written-down values (null: back to the default). No saving, no
  /// notifying: the callers do that.
  void _decode(Map<String, String?> changes) {
    T pick<T extends Enum>(List<T> values, String? name, T fallback) => values.firstWhere((v) => v.name == name, orElse: () => fallback);
    for (final e in changes.entries) {
      final v = e.value;
      switch (e.key) {
        case kPrefWallpaper:
          _wallpaper = pick(DeskWallpaper.values, v, DeskWallpaper.halo);
        case kPrefWallpaperPath:
          _wallpaperPath = v == null || v.isEmpty ? null : v;
        case kPrefDockPosition:
          _dockPosition = pick(DockPosition.values, v, DockPosition.bottom);
        case kPrefDockSize:
          _dockSize = pick(DockSize.values, v, DockSize.medium);
        case kPrefDockAutoHide:
          _autoHide = v == 'true';
        case kPrefShowWidget:
          _showWidget = v != 'false';
        case kPrefDockPinned:
          if (v == null) {
            _pinned = List.of(AxSection.values);
            break;
          }
          try {
            final list = jsonDecode(v);
            if (list is List) {
              _pinned = [
                for (final n in list)
                  for (final s in AxSection.values)
                    if (s.name == n) s,
              ];
            }
          } catch (_) {}
      }
    }
  }

  /// Server changes land here (already stored by the sync service).
  void _applySynced(Map<String, String?> changes) {
    if (!changes.keys.any(syncedKeys.contains)) return;
    _decode(changes);
    notifyListeners();
    _save();
  }

  Map<String, Object> toJson() => {
    'wallpaper': _wallpaper.name,
    'dock': _dockPosition.name,
    'size': _dockSize.name,
    'autoHide': _autoHide,
    'widget': _showWidget,
    'showWordmark': _showWallpaperWordmark,
    'showSubtitle': _showWallpaperSubtitle,
    'snap': _snapToEdges,
    'pinned': [for (final s in _pinned) s.name],
    'wallpaperPath': ?_wallpaperPath,
  };

  void applyJson(Map<String, dynamic> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) => values.firstWhere((v) => v.name == name, orElse: () => fallback);
    _wallpaper = pick(DeskWallpaper.values, j['wallpaper'], DeskWallpaper.halo);
    _wallpaperPath = j['wallpaperPath'] is String && (j['wallpaperPath'] as String).isNotEmpty ? j['wallpaperPath'] as String : null;
    _dockPosition = pick(DockPosition.values, j['dock'], DockPosition.bottom);
    _dockSize = pick(DockSize.values, j['size'], DockSize.medium);
    _autoHide = j['autoHide'] == true;
    _showWidget = j['widget'] != false;
    _showWallpaperWordmark = j['showWordmark'] != false;
    _showWallpaperSubtitle = j['showSubtitle'] != false;
    _snapToEdges = j['snap'] != false;
    final pins = j['pinned'];
    if (pins is List) {
      _pinned = [
        for (final n in pins)
          for (final s in AxSection.values)
            if (s.name == n) s,
      ];
    }
  }

  /// Restores the saved arrangement (call once at start-up). With a sync
  /// service, values the server gave this device win over the local copy,
  /// and an arrangement made before sync existed is handed to the sync as the
  /// person's own choice.
  Future<void> load() async {
    try {
      final raw = await _store.read(_kDesktopPrefsKey);
      if (raw != null) {
        final j = jsonDecode(raw);
        if (j is Map<String, dynamic>) applyJson(j);
      }
      final sync = _sync;
      if (sync != null) {
        await sync.load();
        final live = <String, String?>{};
        final legacy = <String>[];
        final defaults = DesktopPrefs(store: _store);
        for (final k in syncedKeys) {
          final v = await _store.read(k);
          if (v != null) {
            live[k] = v;
          } else if (raw != null && _encode(k) != defaults._encode(k)) {
            legacy.add(k);
          }
        }
        defaults.dispose();
        _decode(live);
        for (final k in legacy) {
          final v = _encode(k);
          if (v != null) await sync.setLocal(k, v);
        }
      }
      notifyListeners();
    } catch (_) {
      // A convenience: defaults are fine if storage fails.
    }
  }

  void _save() {
    _store.write(_kDesktopPrefsKey, jsonEncode(toJson())).catchError((_) {});
  }

  @override
  void dispose() {
    _stopListening?.call();
    super.dispose();
  }
}
