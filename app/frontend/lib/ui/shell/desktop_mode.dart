import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../main.dart' show ArchangelApp;
import '../../services/archangeld_connection.dart';
import '../../services/hotkey_service.dart';
import '../../services/monitoring_service.dart';
import '../../services/prefs_sync_service.dart';
import '../../services/server_registry.dart';
import '../../services/sound_effects.dart';
import '../../services/wallpaper_service.dart';
import '../../services/window_service.dart';
import '../screens/home/home_logic.dart';
import '../components/ax_glass.dart';
import '../components/ax_icon_button.dart';
import '../components/ax_page.dart' show DesktopWindowChrome, DesktopWindowScope;
import '../components/status_badge.dart';
import '../components/ax_wordmark.dart';
import '../components/confirm_dialog.dart';
import '../theme.dart';
import 'desktop_customize.dart';
import 'desktop_prefs.dart';
import 'desktop_session.dart';
import 'destinations.dart';
import 'dock_tree.dart';
import 'server_switcher.dart';
import 'status_strip.dart';
import 'terminal_focus_marker.dart';

export 'dock_tree.dart' show DockLeaf, DockNode, DockSide, DockSplit, DockSplitter, DockTarget;

/// Height of Desktop mode's top bar.
const double kDeskTopBarHeight = 42;

/// Width of the health widget in the desktop's top-right corner.
const double kDeskWidgetWidth = 248;

/// How close (in logical px) the POINTER must be to a desktop edge to ask for
/// a snap. The window's own edge does not count.
const double kDeskSnapEdge = 10;

/// How close (in logical px) the POINTER must be to another window's edge
/// to offer docking onto that side. Kept tight so normal window dragging
/// never triggers accidental snaps.
const double kDeskDockEdge = 24;

/// Corner zone along the edge for snapping into quadrant corners.
const double kDeskSnapCorner = 24;

/// The pointer must stay in an edge snap zone this long before the ghost
/// preview shows and a release snaps. Quick flicks across an edge never snap.
const Duration kDeskSnapDwell = Duration(milliseconds: 320);

/// Calm dwell for window-to-window auto-docking so intentional edge holds
/// dock smoothly while normal dragging past another window does not.
const Duration kDeskDockDwell = Duration(milliseconds: 320);

/// Dragging a snapped or docked window further than this pulls it out and
/// restores its floating size.
const double kDeskUnsnapDistance = 16;

/// Margin and spacing gap between arranged windows and the desktop edges.
const double kDeskWindowGap = 4.0;

/// Where a dragged window will land when let go.
enum DeskSnap {
  none,
  maximize,
  left,
  right,
  bottom,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  thirdLeft,
  thirdCenter,
  thirdRight,
  docked,
}

/// Smallest a window may be resized to.
const Size kDeskMinWindow = Size(340, 260);

/// Whether [s] supports opening multiple independent windows (e.g. via Cmd/Ctrl+N).
bool supportsMultipleWindows(AxSection s) => s == AxSection.browser || s == AxSection.files || s == AxSection.terminal;

/// One open window in Desktop mode.
class DeskWindow {
  DeskWindow({String? id, required this.section, required this.rect, required this.z}) : id = id ?? section.name;

  final String id;
  final AxSection section;
  Rect rect;
  int z;
  bool minimized = false;
  Rect? restoreRect;

  /// How the window is snapped while [restoreRect] is set.
  DeskSnap snapped = DeskSnap.none;

  /// Whether the window is currently being actively dragged or resized by pointer.
  bool isDragging = false;

  /// Maximized or snapped to half the screen ("Restore" brings it back).
  bool get maximized => restoreRect != null;
}

/// Window manager state for Desktop mode: which destinations are open,
/// where, in which stacking order, and whether the launcher is showing.
///
/// Pure geometry and bookkeeping, no widgets, so it can be unit tested.
class DesktopWindows extends ChangeNotifier {
  final List<DeskWindow> _windows = [];
  final Map<AxSection, int> _instanceCounts = {};
  int _z = 0;
  bool _launcherOpen = false;
  bool _seeded = false;
  DeskSnap _snap = DeskSnap.none;

  /// What the pointer is in the zone of, waiting out [kDeskSnapDwell].
  DeskSnap _pendingSnap = DeskSnap.none;

  /// Hierarchical docking tree for tiled/docked windows.
  DockNode? _dockRoot;

  /// Active and pending window-to-window dock target while dragging.
  DockTarget? _dockTarget;
  DockTarget? _pendingDock;
  AxSection? _draggingSection;

  Timer? _dwell;

  /// Distance dragged since the title-bar drag began (for pulling out).
  Offset _pulled = Offset.zero;

  /// After pulling a snapped window out, no snap until the pointer has left
  /// every zone once.
  bool _needZoneExit = false;

  /// Whether dragging to an edge may snap (Settings > Windows and layout).
  /// Keyboard snapping ([snapWindow]) is not affected.
  bool snapEnabled = true;

  @override
  void dispose() {
    _dwell?.cancel();
    super.dispose();
  }

  void _clearDwell() {
    _dwell?.cancel();
    _dwell = null;
    _pendingSnap = DeskSnap.none;
    _snap = DeskSnap.none;
    _pendingDock = null;
    _dockTarget = null;
  }

  /// The usable area for windows (below the top bar, above the dock).
  Size area = const Size(1200, 700);

  Rect get _dockBounds => Rect.fromLTWH(
    kDeskWindowGap,
    kDeskWindowGap,
    math.max(0.0, area.width - kDeskWindowGap * 2),
    math.max(0.0, area.height - kDeskWindowGap * 2),
  );

  List<DeskWindow> get windows => List.unmodifiable(_windows);

  /// Back-to-front order for painting.
  List<DeskWindow> get stacked => [..._windows]..sort((a, b) => a.z.compareTo(b.z));

  bool get launcherOpen => _launcherOpen;

  /// The current hierarchical dock tree, or null when no windows are docked.
  DockNode? get dockRoot => _dockRoot;

  /// Whether [s] is currently docked in the hierarchical layout tree.
  bool isDocked(AxSection s) => _dockRoot?.contains(s) ?? false;

  /// Interactive splitters between docked panes.
  List<DockSplitter> get dockSplitters {
    if (_dockRoot == null) return const [];
    final out = <DockSplitter>[];
    _dockRoot!.collectSplitters(_dockBounds, kDeskWindowGap, out);
    return out;
  }

  /// Active window-to-window dock target while dragging, if any.
  DockTarget? get dockTarget => _dockTarget;

  /// The snap a window drag would make if let go right now (only set once
  /// the pointer has dwelled in a zone).
  DeskSnap get snap => _snap;

  /// The outline shown while dragging toward an edge or docked window, or null.
  Rect? get snapPreview {
    if (_dockTarget != null && _draggingSection != null) {
      final previewTree = dockIntoNode(
        cloneDockTree(_dockRoot),
        source: _draggingSection!,
        target: _dockTarget!.target,
        side: _dockTarget!.side,
      );
      final rects = <AxSection, Rect>{};
      previewTree.layout(_dockBounds, kDeskWindowGap, rects);
      return rects[_draggingSection!];
    }
    if (_snap != DeskSnap.none && _dockRoot != null && _draggingSection != null) {
      final rootSide = switch (_snap) {
        DeskSnap.left => DockSide.left,
        DeskSnap.right => DockSide.right,
        DeskSnap.bottom => DockSide.bottom,
        _ => null,
      };
      if (rootSide != null) {
        final previewTree = dockAtRoot(cloneDockTree(_dockRoot), source: _draggingSection!, side: rootSide);
        final rects = <AxSection, Rect>{};
        previewTree.layout(_dockBounds, kDeskWindowGap, rects);
        return rects[_draggingSection!];
      }
    }
    return snapRect(_snap);
  }

  static bool get _systemAltPressed {
    try {
      return HardwareKeyboard.instance.isAltPressed;
    } catch (_) {
      return false;
    }
  }

  /// The rectangle a window takes when snapped to [snap].
  Rect? snapRect(DeskSnap snap) {
    const g = kDeskWindowGap;
    final half = (area.width - g * 3) / 2;
    final halfH = (area.height - g * 3) / 2;
    final third = (area.width - g * 4) / 3;
    return switch (snap) {
      DeskSnap.none => null,
      DeskSnap.left => Rect.fromLTWH(g, g, half, area.height - g * 2),
      DeskSnap.right => Rect.fromLTWH(g * 2 + half, g, half, area.height - g * 2),
      DeskSnap.bottom => Rect.fromLTWH(g, g * 2 + halfH, area.width - g * 2, halfH),
      DeskSnap.maximize => Rect.fromLTWH(g, g, area.width - g * 2, area.height - g * 2),
      DeskSnap.topLeft => Rect.fromLTWH(g, g, half, halfH),
      DeskSnap.topRight => Rect.fromLTWH(g * 2 + half, g, half, halfH),
      DeskSnap.bottomLeft => Rect.fromLTWH(g, g * 2 + halfH, half, halfH),
      DeskSnap.bottomRight => Rect.fromLTWH(g * 2 + half, g * 2 + halfH, half, halfH),
      DeskSnap.thirdLeft => Rect.fromLTWH(g, g, third, area.height - g * 2),
      DeskSnap.thirdCenter => Rect.fromLTWH(g * 2 + third, g, third, area.height - g * 2),
      DeskSnap.thirdRight => Rect.fromLTWH(g * 3 + third * 2, g, third, area.height - g * 2),
      DeskSnap.docked => null,
    };
  }

  /// Which snap a pointer at [p] (in window-area coordinates) asks for.
  ///
  /// - Top center: [DeskSnap.maximize]
  /// - 4 Corners: [DeskSnap.topLeft], [DeskSnap.topRight],
  ///   [DeskSnap.bottomLeft], [DeskSnap.bottomRight] (quadrants)
  /// - Left / Right mid-edges: [DeskSnap.left], [DeskSnap.right] (halves)
  /// - Bottom edge: 1:1:1 thirds ([DeskSnap.thirdLeft], [DeskSnap.thirdCenter], [DeskSnap.thirdRight])
  /// - Holding Alt / Option while dragging to any edge: 1:1:1 thirds
  DeskSnap snapAt(Offset p, {bool? altPressed}) {
    final alt = altPressed ?? _systemAltPressed;
    final nearLeft = p.dx <= kDeskSnapEdge;
    final nearRight = p.dx >= area.width - kDeskSnapEdge;
    final nearTop = p.dy <= kDeskSnapEdge;
    final nearBottom = p.dy >= area.height - kDeskSnapEdge;

    if (!nearLeft && !nearRight && !nearTop && !nearBottom) {
      return DeskSnap.none;
    }

    if (alt) {
      if (p.dx < area.width / 3) return DeskSnap.thirdLeft;
      if (p.dx > area.width * 2 / 3) return DeskSnap.thirdRight;
      return DeskSnap.thirdCenter;
    }

    final corner = math.min(kDeskSnapCorner, area.height * 0.25);

    // 1. Check four corners first (triggered near corner along either adjacent edge).
    final isTopCorner = p.dy <= corner;
    final isBottomCorner = p.dy >= area.height - corner;
    final isLeftCorner = p.dx <= corner;
    final isRightCorner = p.dx >= area.width - corner;

    if ((nearTop && isLeftCorner) || (nearLeft && isTopCorner)) {
      return DeskSnap.topLeft;
    }
    if ((nearTop && isRightCorner) || (nearRight && isTopCorner)) {
      return DeskSnap.topRight;
    }
    if ((nearBottom && isLeftCorner) || (nearLeft && isBottomCorner)) {
      return DeskSnap.bottomLeft;
    }
    if ((nearBottom && isRightCorner) || (nearRight && isBottomCorner)) {
      return DeskSnap.bottomRight;
    }

    // 2. Top edge (between corners) -> Maximize
    if (nearTop) {
      return DeskSnap.maximize;
    }

    // 3. Bottom edge (between corners) -> 1:1:1 Thirds
    if (nearBottom) {
      if (p.dx < area.width / 3) return DeskSnap.thirdLeft;
      if (p.dx > area.width * 2 / 3) return DeskSnap.thirdRight;
      return DeskSnap.thirdCenter;
    }

    // 4. Left and Right edges (between corners) -> Halves
    if (nearLeft) return DeskSnap.left;
    if (nearRight) return DeskSnap.right;

    return DeskSnap.none;
  }

  /// Finds whether [pointer] is hovering in an edge-docking zone of another
  /// visible window (front-to-back). Returns null if [pointer] is in the
  /// center of a window or over empty desktop.
  DockTarget? dockTargetAt(AxSection moving, Offset pointer) {
    for (final w in stacked.reversed) {
      if (w.section == moving || w.minimized) continue;
      final r = w.rect;
      if (!r.contains(pointer)) continue;

      final zoneW = math.min(kDeskDockEdge, r.width * 0.15);
      final zoneH = math.min(kDeskDockEdge, r.height * 0.15);

      final dLeft = pointer.dx - r.left;
      final dRight = r.right - pointer.dx;
      final dTop = pointer.dy - r.top;
      final dBottom = r.bottom - pointer.dy;

      final candidates = <(DockSide, double)>[
        if (dLeft <= zoneW) (DockSide.left, dLeft / zoneW),
        if (dRight <= zoneW) (DockSide.right, dRight / zoneW),
        if (dTop <= zoneH) (DockSide.top, dTop / zoneH),
        if (dBottom <= zoneH) (DockSide.bottom, dBottom / zoneH),
      ];

      if (candidates.isEmpty) return null;
      candidates.sort((a, b) => a.$2.compareTo(b.$2));
      return DockTarget(target: w.section, side: candidates.first.$1);
    }
    return null;
  }

  bool get isEmpty => _windows.isEmpty;

  /// Whether the first layout (or a restored session) has been laid out.
  bool get seeded => _seeded;

  /// The open screens, back to front.
  List<AxSection> get openOrder => [for (final w in stacked) w.section];

  /// Where each open screen floats. A maximized or snapped window reports the
  /// size it goes back to, not the screen-filling one.
  Map<AxSection, Rect> get geometry => {for (final w in _windows) w.section: w.restoreRect ?? w.rect};

  DeskWindow? windowFor(AxSection s) {
    DeskWindow? best;
    for (final w in _windows) {
      if (w.section == s && (best == null || w.z > best.z)) best = w;
    }
    return best;
  }

  List<DeskWindow> windowsFor(AxSection s) => [
    for (final w in _windows)
      if (w.section == s) w,
  ];

  DeskWindow? windowById(String id) {
    for (final w in _windows) {
      if (w.id == id) return w;
    }
    return null;
  }

  bool isOpen(AxSection s) => windowFor(s) != null;

  /// The front-most window that isn't minimized.
  DeskWindow? get frontWindow {
    DeskWindow? best;
    for (final w in _windows) {
      if (w.minimized) continue;
      if (best == null || w.z > best.z) best = w;
    }
    return best;
  }

  /// The front-most section that isn't minimized.
  AxSection? get front => frontWindow?.section;

  /// Destinations currently on screen (open and not minimized).
  Set<AxSection> get visible => {
    for (final w in _windows)
      if (!w.minimized) w.section,
  };

  /// The first layout: Home on the left, Terminal and Files cascaded.
  /// Runs once per session (closing every window later leaves the desk
  /// empty). Doesn't notify: it is called while building.
  ///
  /// [rightInset] keeps the windows clear of the health widget.
  ///
  /// With a [session] the same screens come back instead, in their order:
  /// each at the rectangle this device remembers for it, or, with none (a
  /// session from another device, or a screen opened since), laid out the
  /// way a newly opened window is. Rectangles are never taken from anywhere
  /// else. An empty session is an empty desk, as it was left.
  void ensureDefaults({double rightInset = 0, DeskSession? session}) {
    if (_seeded) return;
    _seeded = true;
    if (_windows.isNotEmpty) return;
    if (session != null) {
      for (final s in session.open) {
        final r = session.geometry[s];
        _add(s, r ?? _cascadeRect(_windows.length));
      }
      return;
    }
    final a = Size(math.max(kDeskMinWindow.width * 2 + 64, area.width - rightInset), area.height);
    final homeW = math.min(380.0, a.width * 0.32);
    _add(AxSection.home, Rect.fromLTWH(20, 12, homeW, math.max(kDeskMinWindow.height, a.height - 24)));
    final right = 20 + homeW + 16;
    final termW = math.max(kDeskMinWindow.width, math.min(600.0, a.width - right - 20));
    _add(AxSection.terminal, Rect.fromLTWH(right, 12, termW, math.max(kDeskMinWindow.height, a.height * 0.50)));
    final filesW = math.max(kDeskMinWindow.width, math.min(620.0, a.width - right - 40));
    final filesTop = math.min(a.height * 0.38, a.height - kDeskMinWindow.height - 8);
    _add(
      AxSection.files,
      Rect.fromLTWH(
        math.min(right + 40, math.max(20, a.width - filesW - 20)),
        math.max(12, filesTop),
        filesW,
        math.max(kDeskMinWindow.height, a.height - filesTop - 12),
      ),
    );
  }

  /// Where a newly opened window goes when the [n]th is already open.
  Rect _cascadeRect(int n) {
    final width = math.max(kDeskMinWindow.width, math.min(820.0, area.width - 120));
    final height = math.max(kDeskMinWindow.height, math.min(580.0, area.height - 40));
    return Rect.fromLTWH(60.0 + (n % 6) * 32, 20.0 + (n % 6) * 26, width, height);
  }

  String _nextId(AxSection s) {
    if (!isOpen(s)) return s.name;
    var n = _instanceCounts[s] ?? 1;
    String candidate;
    do {
      n++;
      candidate = '${s.name}-$n';
    } while (windowById(candidate) != null);
    _instanceCounts[s] = n;
    return candidate;
  }

  Rect _defaultRectFor(int n) {
    final width = math.max(kDeskMinWindow.width, math.min(980.0, area.width - 64));
    final height = math.max(kDeskMinWindow.height, math.min(590.0, area.height - 40));
    final maxLeft = math.max(0.0, area.width - width);
    final maxTop = math.max(0.0, area.height - height);
    final left = math.min(maxLeft, 32.0 + (n % 6) * 28);
    final top = math.min(maxTop, 16.0 + (n % 6) * 24);
    return Rect.fromLTWH(left, top, width, height);
  }

  DeskWindow _add(AxSection s, Rect r, {String? id}) {
    final w = DeskWindow(id: id ?? _nextId(s), section: s, rect: _clamp(r), z: ++_z);
    _windows.add(w);
    return w;
  }

  /// Opens [s] (or brings it back from the dock) in front of the others.
  void open(AxSection s) {
    final w = windowFor(s);
    if (w == null) {
      _add(s, _defaultRectFor(_windows.length));
      SoundEffects.play(AxSound.windowOpen);
    } else {
      if (w.minimized) SoundEffects.play(AxSound.windowOpen);
      w.minimized = false;
      w.z = ++_z;
    }
    _launcherOpen = false;
    notifyListeners();
  }

  /// Opens a brand-new window instance of [s] when [supportsMultipleWindows]
  /// is true (e.g. Browser, Files, Terminal); otherwise behaves like [open].
  DeskWindow newWindow(AxSection s) {
    if (!supportsMultipleWindows(s) && isOpen(s)) {
      open(s);
      return windowFor(s)!;
    }
    final w = _add(s, _defaultRectFor(_windows.length));
    SoundEffects.play(AxSound.windowOpen);
    _launcherOpen = false;
    notifyListeners();
    return w;
  }

  /// Brings window [id] to the front. Returns true if stacking changed.
  bool focusId(String id) {
    final w = windowById(id);
    if (w == null) return false;
    if (w.z == _z && !w.minimized) return false;
    w.minimized = false;
    w.z = ++_z;
    notifyListeners();
    return true;
  }

  /// Raises [s] to the front. Returns false if it already was.
  bool focus(AxSection s) {
    final w = windowFor(s);
    if (w == null || front == s) return false;
    w.z = ++_z;
    w.minimized = false;
    notifyListeners();
    return true;
  }

  void _layoutDock() {
    if (_dockRoot == null) return;
    final rects = <AxSection, Rect>{};
    _dockRoot!.layout(_dockBounds, kDeskWindowGap, rects);
    for (final entry in rects.entries) {
      final w = windowFor(entry.key);
      if (w == null) continue;
      w.restoreRect ??= w.rect;
      w.minimized = false;
      if (w.snapped == DeskSnap.none) w.snapped = DeskSnap.docked;
      w.rect = entry.value;
    }
  }

  void _removeFromDock(AxSection s) {
    if (_dockRoot == null || !_dockRoot!.contains(s)) return;
    _dockRoot = removeFromDockTree(_dockRoot, s);
    _layoutDock();
  }

  /// Docks [source] next to [target] on [side] in the hierarchical dock tree.
  void dockWindow(AxSection source, {required AxSection target, required DockSide side}) {
    final sw = windowFor(source);
    final tw = windowFor(target);
    if (sw == null || tw == null || source == target) return;
    sw.isDragging = false;
    sw.restoreRect ??= sw.rect;
    tw.restoreRect ??= tw.rect;
    _dockRoot = dockIntoNode(_dockRoot, source: source, target: target, side: side);
    sw.snapped = DeskSnap.docked;
    tw.snapped = DeskSnap.docked;
    _layoutDock();
    sw.z = ++_z;
    notifyListeners();
  }

  /// Docks [source] along the outer [side] of the desktop dock tree.
  void dockWindowAtEdge(AxSection source, DockSide side) {
    final sw = windowFor(source);
    if (sw == null) return;
    sw.isDragging = false;
    sw.restoreRect ??= sw.rect;
    _dockRoot = dockAtRoot(_dockRoot, source: source, side: side);
    sw.snapped = switch (side) {
      DockSide.left => DeskSnap.left,
      DockSide.right => DeskSnap.right,
      _ => DeskSnap.docked,
    };
    _layoutDock();
    sw.z = ++_z;
    notifyListeners();
  }

  /// Resizes a [DockSplit] divider by [delta] within [parentBounds].
  void resizeSplit(DockSplit node, Offset delta, Rect parentBounds) {
    final total = node.axis == Axis.horizontal ? parentBounds.width : parentBounds.height;
    final available = total - kDeskWindowGap;
    if (available <= 0) return;
    final d = node.axis == Axis.horizontal ? delta.dx : delta.dy;
    node.ratio = (node.ratio + d / available).clamp(kDockMinRatio, kDockMaxRatio);
    _layoutDock();
    notifyListeners();
  }

  void minimize(AxSection s) {
    final w = windowFor(s);
    if (w != null) _minimizeWindow(w);
  }

  void minimizeId(String id) {
    final w = windowById(id);
    if (w != null) _minimizeWindow(w);
  }

  void _minimizeWindow(DeskWindow w) {
    if (windowsFor(w.section).length == 1) _removeFromDock(w.section);
    w.minimized = true;
    notifyListeners();
  }

  void close(AxSection s) {
    final had = _windows.any((w) => w.section == s);
    _removeFromDock(s);
    _windows.removeWhere((w) => w.section == s);
    if (had) SoundEffects.play(AxSound.windowClose);
    notifyListeners();
  }

  void closeId(String id) {
    final w = windowById(id);
    if (w == null) return;
    if (windowsFor(w.section).length == 1) _removeFromDock(w.section);
    _windows.removeWhere((item) => item.id == id);
    SoundEffects.play(AxSound.windowClose);
    notifyListeners();
  }

  void toggleMaximize(AxSection s) {
    final w = windowFor(s);
    if (w != null) _toggleMaximizeWindow(w);
  }

  void toggleMaximizeId(String id) {
    final w = windowById(id);
    if (w != null) _toggleMaximizeWindow(w);
  }

  void _toggleMaximizeWindow(DeskWindow w) {
    w.isDragging = false;
    if (w.maximized) {
      if (windowsFor(w.section).length == 1) _removeFromDock(w.section);
      w.rect = _clamp(w.restoreRect ?? Rect.fromLTWH(60, 20, math.min(820, area.width - 120), math.min(580, area.height - 40)));
      w.restoreRect = null;
      w.snapped = DeskSnap.none;
    } else {
      if (windowsFor(w.section).length == 1) _removeFromDock(w.section);
      w.restoreRect = w.rect;
      w.snapped = DeskSnap.maximize;
      w.rect = snapRect(DeskSnap.maximize)!;
    }
    w.z = ++_z;
    notifyListeners();
  }

  /// Snaps [s] to the requested [snap] zone (e.g. left half, right half, maximize).
  void snapWindow(AxSection s, DeskSnap snap) {
    final w = windowFor(s);
    if (w == null) return;
    w.isDragging = false;
    if (snap == DeskSnap.none) {
      _removeFromDock(s);
      if (w.restoreRect != null) {
        w.rect = _clamp(w.restoreRect!);
        w.restoreRect = null;
        w.snapped = DeskSnap.none;
        notifyListeners();
      }
      return;
    }
    if (snap == DeskSnap.left || snap == DeskSnap.right) {
      dockWindowAtEdge(s, snap == DeskSnap.left ? DockSide.left : DockSide.right);
      return;
    }
    final target = snapRect(snap);
    if (target != null) {
      _removeFromDock(s);
      w.restoreRect ??= w.rect;
      w.snapped = snap;
      w.rect = target;
      w.minimized = false;
      w.z = ++_z;
      notifyListeners();
    }
  }

  /// Restores a snapped or maximized window, or minimizes it if already normal.
  void restoreOrMinimize(AxSection s) {
    final w = windowFor(s);
    if (w == null) return;
    w.isDragging = false;
    if (w.snapped != DeskSnap.none || w.restoreRect != null) {
      _removeFromDock(s);
      w.rect = _clamp(w.restoreRect ?? Rect.fromLTWH(60, 20, math.min(820, area.width - 120), math.min(580, area.height - 40)));
      w.restoreRect = null;
      w.snapped = DeskSnap.none;
      w.z = ++_z;
      notifyListeners();
    } else {
      minimize(s);
    }
  }

  void startMove(AxSection s) {
    final w = windowFor(s);
    if (w != null) _startMoveWindow(w);
  }

  void startMoveId(String id) {
    final w = windowById(id);
    if (w != null) _startMoveWindow(w);
  }

  void _startMoveWindow(DeskWindow w) {
    w.isDragging = true;
    _draggingSection = w.section;
    _pulled = Offset.zero;
    _needZoneExit = false;
    _clearDwell();
    notifyListeners();
  }

  /// Moves [s] by [delta] (a title-bar drag). [pointer] (window-area
  /// coordinates) drives edge snapping and window-to-window auto-docking:
  /// the pointer must dwell in a zone before the preview shows; [endMove]
  /// then snaps/docks. A snapped or docked window stays put until pulled
  /// [kDeskUnsnapDistance].
  void move(AxSection s, Offset delta, {Offset? pointer, bool? altPressed}) {
    final w = windowFor(s);
    if (w != null) _moveWindow(w, delta, pointer: pointer, altPressed: altPressed);
  }

  void moveId(String id, Offset delta, {Offset? pointer, bool? altPressed}) {
    final w = windowById(id);
    if (w != null) _moveWindow(w, delta, pointer: pointer, altPressed: altPressed);
  }

  void _moveWindow(DeskWindow w, Offset delta, {Offset? pointer, bool? altPressed}) {
    final s = w.section;
    w.isDragging = true;
    _draggingSection = s;
    _pulled += delta;
    if (w.maximized) {
      if (_pulled.distance <= kDeskUnsnapDistance) {
        notifyListeners();
        return;
      }
      // Pulled out: undock if docked, back to the floating size under the
      // pointer, and no re-snap until the pointer has left the zones.
      if (windowsFor(s).length == 1) _removeFromDock(s);
      final restore = w.restoreRect!;
      w.restoreRect = null;
      w.snapped = DeskSnap.none;
      _needZoneExit = true;
      final x = pointer == null ? w.rect.left : pointer.dx - restore.width / 2;
      w.rect = _clamp(Rect.fromLTWH(x, w.rect.top, restore.width, restore.height));
    }
    w.rect = _clamp(w.rect.shift(delta));
    _trackZone(s, pointer, altPressed);
    notifyListeners();
  }

  void _trackZone(AxSection moving, Offset? pointer, bool? altPressed) {
    final alt = altPressed ?? _systemAltPressed;
    var edgeZone = (!snapEnabled || pointer == null) ? DeskSnap.none : snapAt(pointer, altPressed: alt);
    if (_dockRoot != null &&
        !alt &&
        (edgeZone == DeskSnap.thirdLeft || edgeZone == DeskSnap.thirdCenter || edgeZone == DeskSnap.thirdRight)) {
      edgeZone = DeskSnap.bottom;
    }
    final dockCandidate = (!snapEnabled || pointer == null || edgeZone != DeskSnap.none) ? null : dockTargetAt(moving, pointer);

    if (edgeZone == DeskSnap.none && dockCandidate == null) {
      _needZoneExit = false;
    }
    if (_needZoneExit) return;

    if (edgeZone != DeskSnap.none) {
      if (edgeZone == _pendingSnap && _pendingDock == null) return;
      _clearDwell();
      _pendingSnap = edgeZone;
      _dwell = Timer(kDeskSnapDwell, () {
        _dwell = null;
        _snap = _pendingSnap;
        notifyListeners();
      });
      return;
    }

    if (dockCandidate != null) {
      if (dockCandidate == _pendingDock && _pendingSnap == DeskSnap.none) return;
      _clearDwell();
      _pendingDock = dockCandidate;
      _dwell = Timer(kDeskDockDwell, () {
        _dwell = null;
        _dockTarget = _pendingDock;
        notifyListeners();
      });
      return;
    }

    _clearDwell();
  }

  /// Ends a title-bar drag. Snaps or docks [s] only if the pointer had dwelled
  /// in a zone; otherwise (released outside, or moved out first) nothing happens.
  void endMove(AxSection s) => _endMoveWindow(windowFor(s));

  void endMoveId(String id) => _endMoveWindow(windowById(id));

  void _endMoveWindow(DeskWindow? w) {
    final pendingDock = _dockTarget;
    final pendingSnap = _snap;
    if (w != null) {
      final s = w.section;
      w.isDragging = false;
      if (pendingDock != null && snapEnabled) {
        dockWindow(s, target: pendingDock.target, side: pendingDock.side);
      } else if (pendingSnap != DeskSnap.none && snapEnabled) {
        if (pendingSnap == DeskSnap.left || pendingSnap == DeskSnap.right || (_dockRoot != null && pendingSnap == DeskSnap.bottom)) {
          final side = switch (pendingSnap) {
            DeskSnap.left => DockSide.left,
            DeskSnap.right => DockSide.right,
            _ => DockSide.bottom,
          };
          dockWindowAtEdge(s, side);
        } else {
          final target = snapRect(pendingSnap);
          if (target != null) {
            if (windowsFor(s).length == 1) _removeFromDock(s);
            w.restoreRect = w.rect;
            w.snapped = pendingSnap;
            w.rect = target;
          }
        }
      }
    }
    _clearDwell();
    _draggingSection = null;
    _pulled = Offset.zero;
    _needZoneExit = false;
    notifyListeners();
  }

  /// "Tidy up windows": lays the windows on screen out in a neat grid.
  void tidy() {
    _dockRoot = null;
    final shown = stacked.where((w) => !w.minimized).toList()..sort((a, b) => a.section.index.compareTo(b.section.index));
    if (shown.isEmpty) return;
    const g = kDeskWindowGap;
    final cols = shown.length <= 3 ? shown.length : (shown.length / 2).ceil();
    final rows = (shown.length / cols).ceil();
    final cw = (area.width - g * (cols + 1)) / cols;
    final rh = (area.height - g * (rows + 1)) / rows;
    for (var i = 0; i < shown.length; i++) {
      final c = i % cols;
      final r = i ~/ cols;
      shown[i]
        ..isDragging = false
        ..restoreRect = null
        ..snapped = DeskSnap.none
        ..rect = _clamp(Rect.fromLTWH(g + c * (cw + g), g + r * (rh + g), cw, rh));
    }
    notifyListeners();
  }

  void startResize(AxSection s) => _startResizeWindow(windowFor(s));

  void startResizeId(String id) => _startResizeWindow(windowById(id));

  void _startResizeWindow(DeskWindow? w) {
    if (w == null) return;
    w.isDragging = true;
    notifyListeners();
  }

  void endResize(AxSection s) => _endResizeWindow(windowFor(s));

  void endResizeId(String id) => _endResizeWindow(windowById(id));

  void _endResizeWindow(DeskWindow? w) {
    if (w == null) return;
    w.isDragging = false;
    notifyListeners();
  }

  void resize(AxSection s, Offset delta) => _resizeWindow(windowFor(s), delta);

  void resizeId(String id, Offset delta) => _resizeWindow(windowById(id), delta);

  void _resizeWindow(DeskWindow? w, Offset delta) {
    if (w == null) return;
    if (windowsFor(w.section).length == 1) _removeFromDock(w.section);
    w.isDragging = true;
    w.restoreRect = null;
    w.snapped = DeskSnap.none;
    final r = w.rect;
    w.rect = Rect.fromLTWH(
      r.left,
      r.top,
      (r.width + delta.dx).clamp(kDeskMinWindow.width, math.max(kDeskMinWindow.width, area.width - r.left)).toDouble(),
      (r.height + delta.dy).clamp(kDeskMinWindow.height, math.max(kDeskMinWindow.height, area.height - r.top)).toDouble(),
    );
    notifyListeners();
  }

  /// Re-fits every window after the screen size changes.
  void fitTo(Size newArea) {
    if (newArea == area) return;
    area = newArea;
    if (_dockRoot != null) {
      _layoutDock();
    }
    for (final w in _windows) {
      if (isDocked(w.section)) continue;
      if (w.maximized) {
        w.rect = snapRect(w.snapped) ?? _clamp(w.rect);
      } else {
        w.rect = _clamp(w.rect);
      }
    }
  }

  void toggleLauncher([bool? open]) {
    _launcherOpen = open ?? !_launcherOpen;
    notifyListeners();
  }

  /// Keeps a window's title bar reachable and its size within the area.
  Rect _clamp(Rect r) {
    final double w = r.width.clamp(kDeskMinWindow.width, math.max(kDeskMinWindow.width, area.width)).toDouble();
    final double h = r.height.clamp(kDeskMinWindow.height, math.max(kDeskMinWindow.height, area.height)).toDouble();
    final double left = r.left.clamp(-w + 120, math.max(0.0, area.width - 120)).toDouble();
    final double top = r.top.clamp(0.0, math.max(0.0, area.height - 48)).toDouble();
    return Rect.fromLTWH(left, top, w, h);
  }
}

/// Desktop mode: a wallpaper, a top bar, freely arranged windows hosting
/// the destinations, a dock and a launcher, all arranged the way the person
/// likes ([DesktopPrefs]). The main experience on tablets and computers.
class DesktopModeView extends StatefulWidget {
  const DesktopModeView({
    super.key,
    required this.windows,
    required this.buildContent,
    required this.onFocus,
    required this.onSimpleLayout,
  });

  final DesktopWindows windows;

  /// Builds (or re-parents, via a GlobalKey) the destination for a window.
  final Widget Function(AxSection) buildContent;

  /// Called when a window comes to the front (keeps AppState.section in step).
  final void Function(AxSection) onFocus;
  final VoidCallback onSimpleLayout;

  @override
  State<DesktopModeView> createState() => _DesktopModeViewState();
}

class _DesktopModeViewState extends State<DesktopModeView> {
  /// What the wallpaper service was last pointed at (path, server, reachable).
  String? _wallpaperStamp;
  bool _switcherOpen = false;
  List<AxSection> _switcherApps = [];
  int _switcherIndex = 0;

  final Map<String, Widget> _extraHosts = {};

  @override
  void initState() {
    super.initState();
    widget.windows.addListener(_pruneExtraHosts);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void didUpdateWidget(covariant DesktopModeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windows != widget.windows) {
      oldWidget.windows.removeListener(_pruneExtraHosts);
      widget.windows.addListener(_pruneExtraHosts);
      _pruneExtraHosts();
    }
  }

  @override
  void dispose() {
    widget.windows.removeListener(_pruneExtraHosts);
    _extraHosts.clear();
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  void _pruneExtraHosts() {
    if (_extraHosts.isEmpty) return;
    final activeIds = {for (final w in widget.windows.windows) w.id};
    _extraHosts.removeWhere((id, _) => !activeIds.contains(id));
  }

  Widget _contentForWindow(DeskWindow w) {
    if (w.id == w.section.name) return widget.buildContent(w.section);
    return _extraHosts.putIfAbsent(w.id, () => KeyedSubtree(key: ValueKey('extra-${w.id}'), child: buildIsolatedDestination(w.section)));
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted) return false;

    // Handle Switcher KeyUp (release modifier to commit switch)
    if (_switcherOpen && event is KeyUpEvent) {
      final key = event.logicalKey;
      final isModifierKey =
          key == LogicalKeyboardKey.metaLeft ||
          key == LogicalKeyboardKey.metaRight ||
          key == LogicalKeyboardKey.altLeft ||
          key == LogicalKeyboardKey.altRight ||
          key == LogicalKeyboardKey.controlLeft ||
          key == LogicalKeyboardKey.controlRight;
      if (isModifierKey) {
        final anyModifierHeld =
            HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isAltPressed || HardwareKeyboard.instance.isControlPressed;
        if (!anyModifierHeld) {
          _commitSwitcher();
          return true;
        }
      }
    }

    if (event is! KeyDownEvent) return false;

    final isAlt = HardwareKeyboard.instance.isAltPressed;
    final isMeta = HardwareKeyboard.instance.isMetaPressed;
    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;

    // 1. App Switcher Navigation while open
    if (_switcherOpen) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        setState(() => _switcherOpen = false);
        return true;
      }
      if (event.logicalKey == LogicalKeyboardKey.tab || event.logicalKey == LogicalKeyboardKey.arrowRight) {
        setState(() {
          if (isShift && event.logicalKey == LogicalKeyboardKey.tab) {
            _switcherIndex = (_switcherIndex - 1 + _switcherApps.length) % _switcherApps.length;
          } else {
            _switcherIndex = (_switcherIndex + 1) % _switcherApps.length;
          }
        });
        return true;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        setState(() {
          _switcherIndex = (_switcherIndex - 1 + _switcherApps.length) % _switcherApps.length;
        });
        return true;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.space) {
        _commitSwitcher();
        return true;
      }
    }

    // Leave Tab and Alt/Ctrl+arrow shortcuts alone while a terminal has focus
    // (word jumps, tmux, vim) or a dialog is on top.
    final yieldsKeys = TerminalFocusMarker.isFocusInside() || (ModalRoute.of(context)?.isCurrent == false);

    // 2. Trigger App Switcher HUD (Cmd+Tab, Alt+Tab, Ctrl+Tab)
    if (!yieldsKeys && event.logicalKey == LogicalKeyboardKey.tab && (isMeta || isAlt || isCtrl)) {
      final openWindows = widget.windows.stacked.reversed.toList();
      if (openWindows.isEmpty) return false;

      setState(() {
        _switcherOpen = true;
        _switcherApps = openWindows.map((w) => w.section).toList();
        if (isShift) {
          _switcherIndex = (_switcherApps.length - 1) % _switcherApps.length;
        } else {
          _switcherIndex = _switcherApps.length > 1 ? 1 : 0;
        }
      });
      return true;
    }

    // 3. Window Snapping via Keyboard
    // Cmd+Alt on macOS, Ctrl+Alt elsewhere. Plain Alt+arrow is never taken.
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final isSnapModifier = isAlt && (isMac ? isMeta : isCtrl);
    final front = widget.windows.front;

    // 3a. Cmd/Ctrl+N opens a new window instance of the focused multi-instance app
    // (or Browser if none / singleton is focused).
    final isPrimaryMod = isMac ? (isMeta && !isCtrl) : (isCtrl && !isMeta);
    if (!yieldsKeys && isPrimaryMod && !isAlt && !isShift && event.logicalKey == LogicalKeyboardKey.keyN) {
      final target = (front != null && supportsMultipleWindows(front)) ? front : AxSection.browser;
      widget.windows.newWindow(target);
      widget.onFocus(target);
      return true;
    }

    if (!yieldsKeys && front != null && isSnapModifier) {
      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        widget.windows.snapWindow(front, isShift ? DeskSnap.thirdLeft : DeskSnap.left);
        widget.onFocus(front);
        return true;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
        widget.windows.snapWindow(front, isShift ? DeskSnap.thirdRight : DeskSnap.right);
        widget.onFocus(front);
        return true;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        widget.windows.snapWindow(front, DeskSnap.maximize);
        widget.onFocus(front);
        return true;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        widget.windows.restoreOrMinimize(front);
        final nextFront = widget.windows.front;
        if (nextFront != null) widget.onFocus(nextFront);
        return true;
      }
    }

    // 4. Fullscreen toggle shortcut (F11 or Cmd+Ctrl+F). Not while typing in
    // a terminal: a stray key must not resize the window, and terminal
    // programs (htop, mc) use the F-keys themselves.
    final isFullscreenKey =
        event.logicalKey == LogicalKeyboardKey.f11 || ((isMeta && isCtrl) && event.logicalKey == LogicalKeyboardKey.keyF);
    if (isFullscreenKey && !TerminalFocusMarker.isFocusInside()) {
      if (mounted) {
        context.read<AppState>().toggleFullScreen();
      }
      return true;
    }

    return false;
  }

  void _commitSwitcher() {
    if (!_switcherOpen) return;
    setState(() => _switcherOpen = false);
    if (_switcherApps.isNotEmpty && _switcherIndex < _switcherApps.length) {
      final target = _switcherApps[_switcherIndex];
      _open(target);
    }
  }

  void _open(AxSection s) {
    widget.windows.open(s);
    widget.onFocus(s);
  }

  Future<void> _desktopMenu(BuildContext context, Offset at) async {
    final prefs = context.read<DesktopPrefs>();
    final choice = await showDeskMenu(context, at, [
      const DeskMenuItem('wallpaper', 'Change wallpaper…', Icons.wallpaper_outlined),
      const DeskMenuItem('dock', 'Customize dock…', Icons.dock_outlined),
      DeskMenuItem(
        'widget',
        prefs.showWidget ? 'Hide health widget' : 'Show health widget',
        prefs.showWidget ? Icons.visibility_off_outlined : Icons.monitor_heart_outlined,
      ),
      const DeskMenuItem('tidy', 'Tidy up windows', Icons.grid_view_outlined),
      const DeskMenuItem('apps', 'App Launcher', Icons.widgets_rounded),
    ]);
    if (!context.mounted) return;
    switch (choice) {
      case 'wallpaper' || 'dock':
        await showDesktopCustomize(context);
      case 'widget':
        prefs.showWidget = !prefs.showWidget;
      case 'tidy':
        widget.windows.tidy();
      case 'apps':
        widget.windows.toggleLauncher(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<DesktopPrefs>();
    widget.windows.snapEnabled = prefs.snapToEdges;
    final reserve = prefs.reserve;
    final ax = context.ax;
    final picture = _wallpaperPicture(context, prefs);
    return Column(
      children: [
        _TopBar(
          windows: widget.windows,
          onOpen: _open,
          onSimpleLayout: widget.onSimpleLayout,
          onCustomize: () => showDesktopCustomize(context),
        ),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: DeskWallpaperView(wallpaper: prefs.wallpaper, image: picture),
              ),
              // The bare desktop: right-click (or long-press) for its menu.
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey('desk-surface'),
                  behavior: HitTestBehavior.opaque,
                  onSecondaryTapUp: (d) => _desktopMenu(context, d.globalPosition),
                  onLongPressStart: (d) => _desktopMenu(context, d.globalPosition),
                ),
              ),
              if (prefs.showWidget)
                Positioned(
                  top: ax.space.md,
                  right: reserve.right + ax.space.md,
                  width: kDeskWidgetWidth,
                  child: _HealthWidget(onOpen: () => _open(AxSection.activity), onHide: () => prefs.showWidget = false),
                ),
              Positioned.fill(
                left: reserve.left,
                right: reserve.right,
                bottom: reserve.bottom,
                child: LayoutBuilder(
                  builder: (context, box) {
                    widget.windows.fitTo(box.biggest);
                    final frontId = widget.windows.frontWindow?.id;
                    final ghost = widget.windows.snapPreview;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            child: _EmptyDesk(hasWindows: widget.windows.visible.isNotEmpty, hasPicture: picture != null),
                          ),
                        ),
                        for (final w in widget.windows.stacked)
                          w.minimized
                              // Minimized windows stay mounted (offstage) so a
                              // terminal session or half-typed form survives.
                              ? Offstage(
                                  key: ValueKey('win-${w.id}'),
                                  child: TickerMode(
                                    enabled: false,
                                    child: SizedBox(width: w.rect.width, height: w.rect.height, child: _contentForWindow(w)),
                                  ),
                                )
                              : AnimatedPositioned(
                                  key: ValueKey('win-${w.id}'),
                                  duration: w.isDragging ? Duration.zero : const Duration(milliseconds: 200),
                                  curve: Curves.easeOutCubic,
                                  left: w.rect.left,
                                  top: w.rect.top,
                                  width: w.rect.width,
                                  height: w.rect.height,
                                  child: _Window(
                                    window: w,
                                    focused: w.id == frontId,
                                    windows: widget.windows,
                                    onFocus: widget.onFocus,
                                    child: _contentForWindow(w),
                                  ),
                                ),
                        for (final splitter in widget.windows.dockSplitters)
                          Positioned.fromRect(
                            rect: splitter.hitRect,
                            child: _DockSplitterHandle(
                              splitter: splitter,
                              onDrag: (delta) => widget.windows.resizeSplit(splitter.node, delta, splitter.parentBounds),
                            ),
                          ),
                        if (ghost != null)
                          AnimatedPositioned(
                            key: const ValueKey('snap-preview'),
                            duration: const Duration(milliseconds: 140),
                            curve: Curves.easeOutCubic,
                            left: ghost.left,
                            top: ghost.top,
                            width: ghost.width,
                            height: ghost.height,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: ax.colors.accent.withValues(alpha: 0.14),
                                  border: Border.all(color: ax.colors.accent.withValues(alpha: 0.72), width: 1.5),
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [BoxShadow(color: ax.colors.accent.withValues(alpha: 0.18), blurRadius: 18, spreadRadius: 1)],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              Positioned.fill(
                child: _DockHost(prefs: prefs, windows: widget.windows, onOpen: _open),
              ),
              if (widget.windows.launcherOpen)
                Positioned.fill(
                  child: _Launcher(windows: widget.windows, onClose: () => widget.windows.toggleLauncher(false), onOpen: _open),
                ),
              if (_switcherOpen && _switcherApps.isNotEmpty)
                Positioned.fill(
                  child: _AppSwitcherHud(
                    apps: _switcherApps,
                    selectedIndex: _switcherIndex,
                    onSelect: (s) => _commitSwitcherTarget(s),
                    onDismiss: () => setState(() => _switcherOpen = false),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// The picture to lay over the wallpaper, or null. Points the wallpaper
  /// service at the pref whenever the path, the server or the connection
  /// changes; without a service (or a picture) the built-in wallpaper shows.
  ImageProvider? _wallpaperPicture(BuildContext context, DesktopPrefs prefs) {
    WallpaperService? service;
    String? serverKey;
    bool? reachable;
    try {
      service = Provider.of<WallpaperService>(context);
      serverKey = context.select<PrefsSyncService, String?>((s) => s.serverKey);
    } catch (_) {
      // Not provided (a bare shell): the built-in wallpaper is all there is.
    }
    try {
      reachable = context.select<ArchangeldConnection, bool?>((c) => c.reachable);
    } catch (_) {}
    if (service == null) return null;
    final path = prefs.wallpaperPath;
    final stamp = '$path|$serverKey|$reachable';
    if (stamp != _wallpaperStamp) {
      _wallpaperStamp = stamp;
      final target = service;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(target.show(path, serverKey: serverKey));
      });
    }
    return path != null && service.path == path ? service.image : null;
  }

  void _commitSwitcherTarget(AxSection s) {
    setState(() => _switcherOpen = false);
    _open(s);
  }
}

/// Floating keyboard application switcher (Cmd+Tab / Alt+Tab / Ctrl+Tab HUD).
class _AppSwitcherHud extends StatelessWidget {
  const _AppSwitcherHud({required this.apps, required this.selectedIndex, required this.onSelect, required this.onDismiss});

  final List<AxSection> apps;
  final int selectedIndex;
  final ValueChanged<AxSection> onSelect;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final selectedApp = (selectedIndex >= 0 && selectedIndex < apps.length) ? apps[selectedIndex] : null;

    return Semantics(
      container: true,
      label: 'Application Switcher',
      child: GestureDetector(
        key: const ValueKey('app-switcher-scrim'),
        behavior: HitTestBehavior.opaque,
        onTap: onDismiss,
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.38),
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Container(
                constraints: const BoxConstraints(maxWidth: 680),
                margin: const EdgeInsets.symmetric(horizontal: 24),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.60), blurRadius: 44, offset: const Offset(0, 18)),
                    BoxShadow(color: c.accent.withValues(alpha: 0.16), blurRadius: 24, spreadRadius: 1),
                  ],
                ),
                child: AxGlass(
                  strong: true,
                  blur: true,
                  shadow: false,
                  radius: 24,
                  borderColor: c.accent.withValues(alpha: 0.35),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (int i = 0; i < apps.length; i++) ...[
                                if (i > 0) const SizedBox(width: 14),
                                _AppSwitcherTile(section: apps[i], isSelected: i == selectedIndex, onTap: () => onSelect(apps[i])),
                              ],
                            ],
                          ),
                        ),
                        if (selectedApp != null) ...[
                          const SizedBox(height: 18),
                          Text(
                            axSectionLabels[selectedApp] ?? '',
                            style: ax.typo.title.copyWith(color: c.text, fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: 0.3),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AppSwitcherTile extends StatelessWidget {
  const _AppSwitcherTile({required this.section, required this.isSelected, required this.onTap});

  final AxSection section;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final label = axSectionLabels[section] ?? '';
    final icon = axSectionIcons[section] ?? Icons.apps;

    return Semantics(
      button: true,
      label: label,
      selected: isSelected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            width: 70,
            height: 70,
            decoration: BoxDecoration(
              color: isSelected ? c.accent.withValues(alpha: 0.20) : c.surfaceAlt.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isSelected ? c.accent.withValues(alpha: 0.90) : c.glassBorder.withValues(alpha: 0.5),
                width: isSelected ? 1.8 : 1,
              ),
              boxShadow: isSelected
                  ? [BoxShadow(color: c.accent.withValues(alpha: 0.32), blurRadius: 16, offset: const Offset(0, 4))]
                  : null,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: isSelected ? 36 : 33, color: isSelected ? c.accent : c.textMuted),
          ),
        ),
      ),
    );
  }
}

/// Paints a [DeskWallpaper]. [DeskWallpaper.halo] is transparent: the
/// theme's own backdrop shows through.
///
/// With an [image] (a picture from the person's server) it covers the scene;
/// a picture that cannot be decoded just leaves the scene showing.
class DeskWallpaperView extends StatelessWidget {
  const DeskWallpaperView({super.key, required this.wallpaper, this.image});
  final DeskWallpaper wallpaper;
  final ImageProvider? image;

  @override
  Widget build(BuildContext context) {
    final base = wallpaper.base;
    final second = wallpaper.secondGlow;
    final picture = image;
    if (base == null && picture == null) return const SizedBox.expand();
    return IgnorePointer(
      child: DecoratedBox(
        key: ValueKey('wallpaper-${wallpaper.name}'),
        decoration: BoxDecoration(color: base),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (base != null) ...[
              if (second != null) DecoratedBox(decoration: BoxDecoration(gradient: second)),
              DecoratedBox(decoration: BoxDecoration(gradient: wallpaper.gradient)),
            ],
            if (picture != null)
              Image(
                key: const ValueKey('wallpaper-picture'),
                image: picture,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );
  }
}

/// A small glass card on the desktop: how the server is doing at a glance.
class _HealthWidget extends StatelessWidget {
  const _HealthWidget({required this.onOpen, required this.onHide});
  final VoidCallback onOpen;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final mon = context.watch<MonitoringService>();
    final m = mon.metrics;
    final health = evaluateHealth(connected: mon.isConnected, metrics: m);
    final (IconData icon, Color tone) = switch (health.level) {
      HealthLevel.healthy => (Icons.verified_user_outlined, c.success),
      HealthLevel.warning => (Icons.warning_amber_rounded, c.warning),
      HealthLevel.checking => (Icons.hourglass_empty_rounded, c.info),
      HealthLevel.unreachable => (Icons.cloud_off_outlined, c.danger),
    };
    Future<void> menu(Offset at) async {
      final choice = await showDeskMenu(context, at, const [
        DeskMenuItem('open', 'Open Activity', Icons.show_chart),
        DeskMenuItem('hide', 'Hide widget', Icons.visibility_off_outlined),
      ]);
      if (choice == 'open') onOpen();
      if (choice == 'hide') onHide();
    }

    return Semantics(
      container: true,
      label: 'Server health: ${health.pill}',
      child: GestureDetector(
        key: const ValueKey('health-widget'),
        onTap: onOpen,
        onSecondaryTapUp: (d) => menu(d.globalPosition),
        onLongPressStart: (d) => menu(d.globalPosition),
        child: AxGlass(
          blur: true,
          shadow: true,
          radius: ax.radii.lg,
          padding: EdgeInsets.all(ax.space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: tone),
                  SizedBox(width: ax.space.sm),
                  Expanded(
                    child: Text(health.pill, style: ax.typo.label.copyWith(color: c.text)),
                  ),
                  Text('Server', style: ax.typo.caption.copyWith(color: c.textSubtle)),
                ],
              ),
              SizedBox(height: ax.space.sm),
              if (m == null)
                Text(health.detail, style: ax.typo.caption.copyWith(color: c.textMuted))
              else ...[
                _WidgetMeter(label: 'CPU', percent: m.cpu.usagePercent),
                _WidgetMeter(label: 'Memory', percent: m.memory.usagePercent),
                _WidgetMeter(label: 'Disk', percent: worstDiskPercent(m.disk)),
                if (mon.cpuHistory.length >= 2) ...[SizedBox(height: ax.space.sm), _MiniSparkline(values: mon.cpuHistory, color: tone)],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniSparkline extends StatelessWidget {
  const _MiniSparkline({required this.values, required this.color});

  final List<double> values;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (values.length < 2) return const SizedBox.shrink();
    return SizedBox(
      height: 28,
      child: LineChart(
        LineChartData(
          minY: 0,
          maxY: 100,
          minX: 0,
          maxX: (values.length - 1).toDouble(),
          titlesData: const FlTitlesData(show: false),
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: [for (int i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i])],
              isCurved: true,
              curveSmoothness: 0.3,
              preventCurveOverShooting: true,
              color: color,
              barWidth: 1.8,
              isStrokeCapRound: true,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [color.withValues(alpha: 0.25), color.withValues(alpha: 0.02)],
                ),
              ),
            ),
          ],
        ),
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
      ),
    );
  }
}

class _WidgetMeter extends StatelessWidget {
  const _WidgetMeter({required this.label, required this.percent});
  final String label;
  final double percent;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final tone = switch (usageStatus(percent)) {
      AxStatus.error => c.danger,
      AxStatus.warning => c.warning,
      _ => c.accent,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: Text(label, style: ax.typo.caption.copyWith(color: c.textMuted)),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (percent / 100).clamp(0, 1).toDouble(),
                minHeight: 5,
                color: tone,
                backgroundColor: c.text.withValues(alpha: 0.08),
              ),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(
              '${percent.round()}%',
              textAlign: TextAlign.right,
              style: ax.typo.mono.copyWith(color: c.text, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
    );
  }
}

/// One entry of a desktop context menu.
class DeskMenuItem {
  const DeskMenuItem(this.id, this.label, this.icon, {this.isDivider = false, this.trailing, this.danger = false});

  const DeskMenuItem.divider() : id = '', label = '', icon = Icons.circle, isDivider = true, trailing = null, danger = false;

  final String id;
  final String label;
  final IconData icon;
  final bool isDivider;
  final String? trailing;
  final bool danger;
}

/// A small right-click / long-press menu at [at] (global position).
Future<String?> showDeskMenu(BuildContext context, Offset at, List<DeskMenuItem> items) {
  final ax = context.ax;
  final c = ax.colors;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final local = overlay.globalToLocal(at);
  return showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(local & const Size(1, 1), Offset.zero & overlay.size),
    color: c.glassStrong,
    elevation: 8,
    constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ax.radii.md),
      side: BorderSide(color: c.glassBorder),
    ),
    items: [
      for (final i in items)
        if (i.isDivider)
          const PopupMenuDivider(height: 10)
        else
          PopupMenuItem<String>(
            value: i.id,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            height: 38,
            child: Row(
              children: [
                Icon(i.icon, size: 18, color: i.danger ? c.danger : c.textMuted),
                SizedBox(width: ax.space.sm + 2),
                Expanded(
                  child: Text(
                    i.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ax.typo.body.copyWith(color: i.danger ? c.danger : c.text, fontSize: 13.5),
                  ),
                ),
                if (i.trailing != null) ...[
                  SizedBox(width: ax.space.sm),
                  Text(i.trailing!, style: ax.typo.mono.copyWith(color: c.textSubtle, fontSize: 11)),
                ],
              ],
            ),
          ),
    ],
  );
}

class _EmptyDesk extends StatelessWidget {
  const _EmptyDesk({required this.hasWindows, this.hasPicture = false});

  final bool hasWindows;

  /// A picture from the server is the wallpaper: pictures are mostly busy
  /// and dark enough for the light wordmark.
  final bool hasPicture;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final prefs = context.watch<DesktopPrefs>();
    final showWordmark = prefs.showWallpaperWordmark;

    if (!showWordmark) {
      return const SizedBox.shrink();
    }

    final isDarkWallpaper = hasPicture
        ? true
        : prefs.wallpaper == DeskWallpaper.halo
        ? Theme.of(context).brightness == Brightness.dark
        : prefs.wallpaper != DeskWallpaper.mist;

    final textColor = isDarkWallpaper ? const Color(0xFFF4F5FB) : const Color(0xFF121420);

    return Center(
      child: AxWordmark(size: 32, color: textColor, osColor: c.accent),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.windows, required this.onOpen, required this.onSimpleLayout, required this.onCustomize});

  final DesktopWindows windows;
  final void Function(AxSection) onOpen;
  final VoidCallback onSimpleLayout;
  final VoidCallback onCustomize;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return AxGlass(
      strong: true,
      blur: true,
      radius: 0,
      borderColor: Colors.transparent,
      child: SafeArea(
        bottom: false,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => WindowService.startDragging(),
          child: SizedBox(
            height: kDeskTopBarHeight,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: ax.space.md),
              child: Row(
                children: [
                  _ArchangelSystemMenu(windows: windows, onOpen: onOpen, onSimpleLayout: onSimpleLayout, onCustomize: onCustomize),
                  SizedBox(width: ax.space.md),
                  const Expanded(child: StatusStrip(showServerName: false, compact: true)),
                  SizedBox(width: ax.space.sm),
                  const _Clock(),
                  if (showWindowControls(fullScreen: context.select<AppState, bool>((s) => s.fullScreen))) ...[
                    SizedBox(width: ax.space.sm),
                    const _WindowControls(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ).withBottomLine(c.border);
  }
}

/// Windowed mode on Windows and Linux has no native title bar (it is hidden),
/// so the top bar carries minimize / maximize / close. macOS keeps its own
/// traffic lights, and fullscreen needs none.
@visibleForTesting
bool showWindowControls({required bool fullScreen}) {
  if (fullScreen) return false;
  return defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux;
}

class _WindowControls extends StatefulWidget {
  const _WindowControls();

  @override
  State<_WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<_WindowControls> {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    WindowService.isMaximized().then((v) {
      if (mounted) setState(() => _maximized = v);
    });
  }

  Future<void> _toggleMaximize() async {
    final was = await WindowService.isMaximized();
    if (was) {
      await WindowService.unmaximize();
    } else {
      await WindowService.maximize();
    }
    if (mounted) setState(() => _maximized = !was);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ax.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AxIconButton(
          key: const ValueKey('window-minimize'),
          icon: Icons.minimize_rounded,
          tooltip: 'Minimize',
          onPressed: WindowService.minimize,
        ),
        AxIconButton(
          key: const ValueKey('window-maximize'),
          icon: _maximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
          tooltip: _maximized ? 'Restore' : 'Maximize',
          onPressed: _toggleMaximize,
        ),
        AxIconButton(
          key: const ValueKey('window-close'),
          icon: Icons.close_rounded,
          tooltip: 'Close',
          color: c.danger,
          onPressed: WindowService.requestClose,
        ),
      ],
    );
  }
}

class _ArchangelSystemMenu extends StatefulWidget {
  const _ArchangelSystemMenu({required this.windows, required this.onOpen, required this.onSimpleLayout, required this.onCustomize});

  final DesktopWindows windows;
  final void Function(AxSection) onOpen;
  final VoidCallback onSimpleLayout;
  final VoidCallback onCustomize;

  @override
  State<_ArchangelSystemMenu> createState() => _ArchangelSystemMenuState();
}

class _ArchangelSystemMenuState extends State<_ArchangelSystemMenu> {
  bool _menuOpen = false;

  Future<void> _openMenu() async {
    if (_menuOpen) return;
    setState(() => _menuOpen = true);

    final box = context.findRenderObject() as RenderBox?;
    if (box == null) {
      if (mounted) setState(() => _menuOpen = false);
      return;
    }

    final pos = box.localToGlobal(Offset(0, box.size.height + 4));
    final registry = context.read<ServerRegistry>();
    final activeServer = registry.active?.name;
    final isPaired = context.read<ArchangeldConnection>().isPaired;

    final isMac = Platform.isMacOS;
    final isFullScreen = context.read<AppState>().fullScreen;
    final choice = await showDeskMenu(context, pos, [
      const DeskMenuItem('about', 'About Archangel OS', Icons.auto_awesome_rounded),
      const DeskMenuItem('settings', 'System Settings…', Icons.settings_outlined),
      const DeskMenuItem.divider(),
      const DeskMenuItem('launcher', 'App Launcher', Icons.apps_rounded),
      const DeskMenuItem('customize', 'Customize Desktop…', Icons.tune_rounded),
      const DeskMenuItem('tidy', 'Tidy Windows', Icons.grid_view_outlined),
      DeskMenuItem(
        'fullscreen',
        isFullScreen ? 'Exit Full Screen' : 'Enter Full Screen',
        Icons.fullscreen_rounded,
        trailing: isMac ? '⌃⌘F' : 'F11',
      ),
      const DeskMenuItem.divider(),
      const DeskMenuItem('simple', 'Switch to Simple Layout', Icons.view_sidebar_outlined),
      const DeskMenuItem.divider(),
      DeskMenuItem('switch_server', 'Switch Server…', Icons.dns_outlined, trailing: activeServer),
      if (isPaired) const DeskMenuItem('restart_server', 'Restart Server…', Icons.restart_alt_rounded),
      const DeskMenuItem.divider(),
      const DeskMenuItem('restart_app', 'Reload interface…', Icons.refresh_rounded),
      const DeskMenuItem('lock_screen', 'Lock Screen', Icons.lock_outline_rounded),
      DeskMenuItem('quit_app', 'Quit Archangel OS', Icons.power_settings_new_rounded, danger: true, trailing: isMac ? '⌘Q' : null),
    ]);

    if (mounted) {
      setState(() => _menuOpen = false);
    }
    if (!mounted || choice == null) return;

    switch (choice) {
      case 'about':
      case 'settings':
        widget.onOpen(AxSection.settings);
      case 'launcher':
        widget.windows.toggleLauncher(true);
      case 'customize':
        widget.onCustomize();
      case 'tidy':
        widget.windows.tidy();
      case 'fullscreen':
        context.read<AppState>().toggleFullScreen();
      case 'simple':
        widget.onSimpleLayout();
      case 'switch_server':
        showServerSheet(context);
      case 'restart_server':
        _confirmRestart(context);
      case 'restart_app':
        _confirmRestartApp(context);
      case 'lock_screen':
        context.read<AppState>().lock();
      case 'quit_app':
        _confirmQuitApp(context);
    }
  }

  Future<void> _confirmRestart(BuildContext context) async {
    final monitoring = context.read<MonitoringService>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await showConfirmDialog(
      context,
      title: 'Restart your server?',
      message: 'Your apps stop for about a minute, then start again. Archangel reconnects automatically.',
      confirmLabel: 'Restart',
    );
    if (!ok) return;
    final result = await monitoring.rebootHost();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(result.success ? 'Restarting. Your server will be back in about a minute.' : "Couldn't restart: ${result.message}"),
      ),
    );
  }

  Future<void> _confirmRestartApp(BuildContext context) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Reload the interface?',
      message: 'This reloads the app and resets running desktop windows.',
      confirmLabel: 'Reload',
    );
    if (!ok) return;
    _restartApp();
  }

  /// Re-runs the app in the same isolate, so statics survive. Clear the ones
  /// that point into the old widget tree first.
  void _restartApp() {
    HotkeyService.resetCallbacks();
    WindowService.onCloseRequested = null;
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      runApp(const ArchangelApp());
    }
  }

  Future<void> _confirmQuitApp(BuildContext context) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Quit Archangel OS?',
      message: 'Are you sure you want to exit the application?',
      confirmLabel: 'Quit',
      danger: true,
    );
    if (!ok) return;
    await _quitApp();
  }

  Future<void> _quitApp() async {
    try {
      await SystemNavigator.pop();
    } catch (_) {}
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      await WindowService.destroy();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Semantics(
      button: true,
      label: 'Archangel OS menu',
      child: Tooltip(
        message: 'Archangel OS menu',
        child: Material(
          color: _menuOpen ? c.surfaceHigh : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ax.radii.sm),
            side: BorderSide(color: _menuOpen ? c.border : Colors.transparent),
          ),
          child: InkWell(
            key: const ValueKey('archangel-os-menu'),
            onTap: _openMenu,
            borderRadius: BorderRadius.circular(ax.radii.sm),
            hoverColor: c.surfaceHigh.withValues(alpha: 0.5),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 30),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: ax.space.xs + 2, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AxWordmark(size: 14.5),
                    SizedBox(width: 2),
                    Icon(
                      _menuOpen ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded,
                      size: 16,
                      color: _menuOpen ? c.accent : c.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension on Widget {
  Widget withBottomLine(Color color) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: color)),
    ),
    child: this,
  );
}

class _Clock extends StatefulWidget {
  const _Clock();

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final tod = TimeOfDay.now();
    return Text(
      MaterialLocalizations.of(context).formatTimeOfDay(tod, alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context)),
      style: ax.typo.mono.copyWith(color: ax.colors.textMuted, fontSize: 12.5),
    );
  }
}

class _Window extends StatelessWidget {
  const _Window({required this.window, required this.focused, required this.windows, required this.onFocus, required this.child});

  final DeskWindow window;
  final bool focused;
  final DesktopWindows windows;
  final void Function(AxSection) onFocus;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final s = window.section;
    final id = window.id;
    final label = axSectionLabels[s]!;
    void focus() {
      if (windows.focusId(id)) onFocus(s);
    }

    final trafficLights = _TrafficLights(
      label: label,
      focused: focused,
      maximized: window.maximized,
      onClose: () => windows.closeId(id),
      onMinimize: () => windows.minimizeId(id),
      onMaximize: () => windows.toggleMaximizeId(id),
    );
    void onDragStart(DragStartDetails _) {
      focus();
      windows.startMoveId(id);
    }

    void onDragUpdate(DragUpdateDetails d) =>
        windows.moveId(id, d.delta, pointer: window.rect.topLeft + d.localPosition, altPressed: HardwareKeyboard.instance.isAltPressed);
    void onDragEnd() => windows.endMoveId(id);
    void onDoubleTap() => windows.toggleMaximizeId(id);

    final chrome = DesktopWindowChrome(
      trafficLights: trafficLights,
      onDragStart: onDragStart,
      onDragUpdate: onDragUpdate,
      onDragEnd: onDragEnd,
      onDoubleTap: onDoubleTap,
    );

    return Listener(
      onPointerDown: (_) => focus(),
      child: Semantics(
        container: true,
        label: '$label window',
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: focused ? 0.38 : 0.16),
                blurRadius: focused ? 32 : 14,
                offset: Offset(0, focused ? 12 : 5),
              ),
              if (focused) BoxShadow(color: c.accent.withValues(alpha: 0.18), blurRadius: 16, spreadRadius: 1),
            ],
          ),
          child: AxGlass(
            strong: true,
            blur: true,
            shadow: false,
            radius: 16,
            borderColor: focused ? c.accent.withValues(alpha: 0.50) : c.glassBorder.withValues(alpha: 0.60),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                children: [
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 140),
                    opacity: focused ? 1.0 : 0.90,
                    child: DesktopWindowScope(inWindow: true, chrome: chrome, child: child),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onPanStart: (_) => windows.startResizeId(id),
                      onPanUpdate: (d) => windows.resizeId(id, d.delta),
                      onPanEnd: (_) => windows.endResizeId(id),
                      onPanCancel: () => windows.endResizeId(id),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeDownRight,
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: Icon(Icons.south_east, size: 12, color: c.textSubtle.withValues(alpha: 0.6)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockSplitterHandle extends StatefulWidget {
  const _DockSplitterHandle({required this.splitter, required this.onDrag});

  final DockSplitter splitter;
  final ValueChanged<Offset> onDrag;

  @override
  State<_DockSplitterHandle> createState() => _DockSplitterHandleState();
}

class _DockSplitterHandleState extends State<_DockSplitterHandle> {
  bool _hovered = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final c = context.ax.colors;
    final active = _hovered || _dragging;
    final isHorizontal = widget.splitter.axis == Axis.horizontal;
    return MouseRegion(
      cursor: isHorizontal ? SystemMouseCursors.resizeColumn : SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => setState(() => _dragging = true),
        onPanUpdate: (d) => widget.onDrag(d.delta),
        onPanEnd: (_) => setState(() => _dragging = false),
        onPanCancel: () => setState(() => _dragging = false),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: isHorizontal ? (active ? 3 : 0) : (active ? 44 : 0),
            height: isHorizontal ? (active ? 44 : 0) : (active ? 3 : 0),
            decoration: BoxDecoration(
              color: active ? c.accent.withValues(alpha: _dragging ? 0.9 : 0.6) : Colors.transparent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrafficLights extends StatefulWidget {
  const _TrafficLights({
    required this.label,
    required this.focused,
    required this.maximized,
    required this.onClose,
    required this.onMinimize,
    required this.onMaximize,
  });

  final String label;
  final bool focused;
  final bool maximized;
  final VoidCallback onClose;
  final VoidCallback onMinimize;
  final VoidCallback onMaximize;

  @override
  State<_TrafficLights> createState() => _TrafficLightsState();
}

class _TrafficLightsState extends State<_TrafficLights> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.ax.colors;
    final active = widget.focused || _hover;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _TrafficDot(
            color: active ? const Color(0xFFFF5F57) : c.glassBorder,
            icon: Icons.close_rounded,
            showIcon: _hover,
            tooltip: 'Close ${widget.label}',
            onTap: widget.onClose,
          ),
          const SizedBox(width: 8),
          _TrafficDot(
            color: active ? const Color(0xFFFEBC2E) : c.glassBorder,
            icon: Icons.remove_rounded,
            showIcon: _hover,
            tooltip: 'Minimise ${widget.label}',
            onTap: widget.onMinimize,
          ),
          const SizedBox(width: 8),
          _TrafficDot(
            color: active ? const Color(0xFF28C840) : c.glassBorder,
            icon: widget.maximized ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded,
            showIcon: _hover,
            tooltip: widget.maximized ? 'Restore ${widget.label}' : 'Maximise ${widget.label}',
            onTap: widget.onMaximize,
          ),
        ],
      ),
    );
  }
}

class _TrafficDot extends StatelessWidget {
  const _TrafficDot({required this.color, required this.icon, required this.showIcon, required this.tooltip, required this.onTap});

  final Color color;
  final IconData icon;
  final bool showIcon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 12,
                height: 12,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black.withValues(alpha: 0.16), width: 0.5),
                ),
                child: showIcon ? Icon(icon, size: 8, color: Colors.black.withValues(alpha: 0.72)) : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Places the dock on its edge and, when it hides itself, slides it away
/// until the pointer reaches that edge (or the edge is tapped).
class _DockHost extends StatefulWidget {
  const _DockHost({required this.prefs, required this.windows, required this.onOpen});
  final DesktopPrefs prefs;
  final DesktopWindows windows;
  final void Function(AxSection) onOpen;

  @override
  State<_DockHost> createState() => _DockHostState();
}

class _DockHostState extends State<_DockHost> {
  bool _shown = false;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _show() {
    _hide?.cancel();
    if (!_shown) setState(() => _shown = true);
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _shown = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.prefs;
    final pos = prefs.dockPosition;
    final hidden = prefs.autoHide && !_shown && !widget.windows.launcherOpen;
    final align = switch (pos) {
      DockPosition.bottom => Alignment.bottomCenter,
      DockPosition.left => Alignment.centerLeft,
      DockPosition.right => Alignment.centerRight,
    };
    final away = switch (pos) {
      DockPosition.bottom => const Offset(0, 1.4),
      DockPosition.left => const Offset(-1.4, 0),
      DockPosition.right => const Offset(1.4, 0),
    };
    final dock = MouseRegion(
      onEnter: (_) => prefs.autoHide ? _show() : null,
      onExit: (_) => prefs.autoHide ? _scheduleHide() : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: _Dock(prefs: prefs, windows: widget.windows, onOpen: widget.onOpen),
      ),
    );
    return Stack(
      children: [
        if (prefs.autoHide)
          Positioned(
            left: pos == DockPosition.right ? null : 0,
            right: pos == DockPosition.left ? null : 0,
            top: pos == DockPosition.bottom ? null : 0,
            bottom: 0,
            width: pos == DockPosition.bottom ? null : kDockHotZone,
            height: pos == DockPosition.bottom ? kDockHotZone : null,
            child: MouseRegion(
              key: const ValueKey('dock-hot-zone'),
              opaque: false,
              onEnter: (_) => _show(),
              child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _show),
            ),
          ),
        Align(
          alignment: align,
          child: AnimatedSlide(
            offset: hidden ? away : Offset.zero,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(
              opacity: hidden ? 0 : 1,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(ignoring: hidden, child: dock),
            ),
          ),
        ),
      ],
    );
  }
}

class _Dock extends StatelessWidget {
  const _Dock({required this.prefs, required this.windows, required this.onOpen});
  final DesktopPrefs prefs;
  final DesktopWindows windows;
  final void Function(AxSection) onOpen;

  Future<void> _iconMenu(BuildContext context, AxSection s, Offset at) async {
    final label = axSectionLabels[s]!;
    final open = windows.isOpen(s);
    final pinned = prefs.isPinned(s);
    final choice = await showDeskMenu(context, at, [
      DeskMenuItem('open', open ? 'Show $label' : 'Open $label', axSectionIcons[s]!),
      if (supportsMultipleWindows(s)) const DeskMenuItem('new_window', 'New window', Icons.open_in_new_rounded),
      if (open) const DeskMenuItem('close', 'Close window', Icons.close),
      DeskMenuItem('pin', pinned ? 'Remove from dock' : 'Keep in dock', pinned ? Icons.push_pin_outlined : Icons.push_pin),
      const DeskMenuItem('customize', 'Customize dock…', Icons.dock_outlined),
    ]);
    if (!context.mounted) return;
    switch (choice) {
      case 'open':
        onOpen(s);
      case 'new_window':
        windows.newWindow(s);
      case 'close':
        windows.close(s);
      case 'pin':
        prefs.togglePin(s);
      case 'customize':
        await showDesktopCustomize(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ax.colors;
    final vertical = prefs.dockPosition != DockPosition.bottom;
    final size = prefs.dockSize;
    final pinned = prefs.pinned;
    // Open windows that aren't kept in the dock appear after a divider.
    final running = [
      for (final s in AxSection.values)
        if (windows.isOpen(s) && !pinned.contains(s)) s,
    ];
    Widget divider() => Container(
      width: vertical ? 28 : 1,
      height: vertical ? 1 : 28,
      margin: EdgeInsets.symmetric(horizontal: vertical ? 0 : 6, vertical: vertical ? 6 : 0),
      color: c.border,
    );
    Widget button(AxSection s) => _DockButton(
      key: ValueKey('dock-${s.name}'),
      icon: axSectionIcons[s]!,
      label: axSectionLabels[s]!,
      size: size,
      vertical: vertical,
      tooltipBelow: false,
      open: windows.isOpen(s),
      onTap: () => onOpen(s),
      onMenu: (at) => _iconMenu(context, s, at),
    );
    return Semantics(
      container: true,
      label: 'Dock',
      child: AxGlass(
        strong: true,
        blur: true,
        shadow: true,
        radius: size.button / 2 + 4,
        padding: EdgeInsets.symmetric(horizontal: vertical ? 8 : 10, vertical: vertical ? 10 : 8),
        child: Flex(
          direction: vertical ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          children: [
            _DockButton(
              icon: Icons.widgets_rounded,
              label: 'App Launcher',
              size: size,
              vertical: vertical,
              highlighted: true,
              onTap: () => windows.toggleLauncher(),
            ),
            divider(),
            for (final s in pinned) button(s),
            if (running.isNotEmpty) ...[divider(), for (final s in running) button(s)],
          ],
        ),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.size,
    this.vertical = false,
    this.tooltipBelow = false,
    this.onMenu,
    this.open = false,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final DockSize size;
  final bool vertical;
  final bool tooltipBelow;
  final void Function(Offset globalPosition)? onMenu;
  final bool open;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final radius = BorderRadius.circular(size.button * 0.3);
    final dot = Container(
      width: 4,
      height: 4,
      decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
    );
    return Semantics(
      button: true,
      label: open ? '$label, open' : label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: label,
        preferBelow: tooltipBelow,
        child: GestureDetector(
          onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
          onLongPressStart: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
          child: Padding(
            padding: vertical ? const EdgeInsets.symmetric(vertical: 2) : const EdgeInsets.symmetric(horizontal: 2),
            child: Material(
              color: highlighted ? c.accent : Colors.transparent,
              borderRadius: radius,
              child: InkWell(
                onTap: onTap,
                borderRadius: radius,
                child: SizedBox(
                  width: size.button,
                  height: size.button,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(icon, size: size.icon, color: highlighted ? c.onAccent : c.text),
                      if (open) vertical ? Positioned(left: 3, child: dot) : Positioned(bottom: 3, child: dot),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Launcher extends StatefulWidget {
  const _Launcher({required this.windows, required this.onClose, required this.onOpen});

  final DesktopWindows windows;
  final VoidCallback onClose;
  final void Function(AxSection) onOpen;

  @override
  State<_Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<_Launcher> {
  final TextEditingController _searchController = TextEditingController();
  String _q = '';
  int _selectedIndex = 0;

  static const _blurbs = <AxSection, String>{
    AxSection.home: 'System health & overview',
    AxSection.apps: 'Docker & server apps',
    AxSection.files: 'Browse, preview & upload',
    AxSection.terminal: 'Interactive SSH shell',
    AxSection.browser: 'Open web pages',
    AxSection.activity: 'Live CPU, RAM & network',
    AxSection.services: 'Background daemons',
    AxSection.settings: 'Servers, devices & theme',
  };

  static const _groups = <(String, List<AxSection>)>[
    ('Workspace', [AxSection.home, AxSection.files, AxSection.terminal, AxSection.browser]),
    ('Server & Cloud', [AxSection.apps, AxSection.activity, AxSection.services]),
    ('System', [AxSection.settings]),
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<AxSection> _filteredItems() {
    final q = _q.trim().toLowerCase();
    if (q.isEmpty) {
      return [for (final g in _groups) ...g.$2];
    }
    return AxSection.values.where((s) => axSectionLabels[s]!.toLowerCase().contains(q) || _blurbs[s]!.toLowerCase().contains(q)).toList();
  }

  (Color, Color) _iconColors(AxSection s, AxPalette c) {
    return switch (s) {
      AxSection.home || AxSection.files || AxSection.browser => (c.accent, c.accentWash),
      AxSection.apps || AxSection.services => (c.info, c.infoWash),
      AxSection.terminal => (c.success, c.successWash),
      AxSection.activity => (c.warning, c.warningWash),
      AxSection.settings => (c.textMuted, c.surfaceHigh),
    };
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final items = _filteredItems();
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (items.isEmpty) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown || event.logicalKey == LogicalKeyboardKey.arrowRight) {
      setState(() => _selectedIndex = (_selectedIndex + 1) % items.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp || event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      setState(() => _selectedIndex = (_selectedIndex - 1 + items.length) % items.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      final idx = _selectedIndex.clamp(0, items.length - 1);
      widget.onOpen(items[idx]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final q = _q.trim().toLowerCase();
    final items = _filteredItems();
    final safeIndex = items.isEmpty ? 0 : _selectedIndex.clamp(0, items.length - 1);

    return Focus(
      onKeyEvent: _handleKey,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: widget.onClose,
              child: ColoredBox(color: c.scrim.withValues(alpha: 0.42)),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 660, maxHeight: 560),
              child: Padding(
                padding: EdgeInsets.all(ax.space.xl),
                child: AxGlass(
                  strong: true,
                  blur: true,
                  shadow: true,
                  radius: ax.radii.xl,
                  padding: EdgeInsets.zero,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(ax.radii.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Search Header
                        Padding(
                          padding: EdgeInsets.fromLTRB(ax.space.lg, ax.space.lg, ax.space.lg, ax.space.md),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _searchController,
                                  autofocus: true,
                                  onChanged: (v) => setState(() {
                                    _q = v;
                                    _selectedIndex = 0;
                                  }),
                                  onSubmitted: (_) {
                                    if (items.isNotEmpty) widget.onOpen(items[safeIndex]);
                                  },
                                  decoration: InputDecoration(
                                    isDense: true,
                                    prefixIcon: Icon(Icons.search_rounded, size: 20, color: c.accent),
                                    hintText: 'Search workspaces, tools & server apps…',
                                    suffixIcon: _q.isNotEmpty
                                        ? IconButton(
                                            icon: const Icon(Icons.clear_rounded, size: 16),
                                            onPressed: () => setState(() {
                                              _q = '';
                                              _searchController.clear();
                                              _selectedIndex = 0;
                                            }),
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                              SizedBox(width: ax.space.sm),
                              _KeycapBadge(label: 'ESC', onTap: widget.onClose),
                            ],
                          ),
                        ),
                        Divider(height: 1, color: c.border),

                        // Categorized or filtered grid
                        Flexible(
                          child: items.isEmpty
                              ? Padding(
                                  padding: EdgeInsets.all(ax.space.xl),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.search_off_rounded, size: 32, color: c.textSubtle),
                                      SizedBox(height: ax.space.sm),
                                      Text('Nothing matches "$_q".', style: ax.typo.body.copyWith(color: c.textMuted)),
                                    ],
                                  ),
                                )
                              : LayoutBuilder(
                                  builder: (context, box) {
                                    final cols = box.maxWidth >= 460 ? 2 : 1;
                                    final tileWidth = (box.maxWidth - ax.space.lg * 2 - ax.space.sm * (cols - 1)) / cols;
                                    return SingleChildScrollView(
                                      padding: EdgeInsets.all(ax.space.lg),
                                      child: q.isNotEmpty
                                          ? Wrap(
                                              spacing: ax.space.sm,
                                              runSpacing: ax.space.sm,
                                              children: [
                                                for (var i = 0; i < items.length; i++)
                                                  _buildTile(items[i], tileWidth, highlighted: i == safeIndex),
                                              ],
                                            )
                                          : Column(
                                              crossAxisAlignment: CrossAxisAlignment.stretch,
                                              children: [
                                                for (var gi = 0; gi < _groups.length; gi++) ...[
                                                  if (gi > 0) SizedBox(height: ax.space.md),
                                                  Padding(
                                                    padding: EdgeInsets.only(left: 2, bottom: ax.space.xs + 2),
                                                    child: Text(
                                                      _groups[gi].$1.toUpperCase(),
                                                      style: ax.typo.caption.copyWith(
                                                        color: c.textSubtle,
                                                        fontWeight: FontWeight.w700,
                                                        letterSpacing: 0.8,
                                                      ),
                                                    ),
                                                  ),
                                                  Wrap(
                                                    spacing: ax.space.sm,
                                                    runSpacing: ax.space.sm,
                                                    children: [
                                                      for (final s in _groups[gi].$2)
                                                        _buildTile(s, tileWidth, highlighted: items.indexOf(s) == safeIndex),
                                                    ],
                                                  ),
                                                ],
                                              ],
                                            ),
                                    );
                                  },
                                ),
                        ),

                        // Footer hints
                        Container(
                          padding: EdgeInsets.symmetric(horizontal: ax.space.lg, vertical: ax.space.sm),
                          decoration: BoxDecoration(
                            color: c.surfaceAlt.withValues(alpha: 0.7),
                            border: Border(top: BorderSide(color: c.border)),
                          ),
                          child: Row(
                            children: [
                              Text('↑↓ Navigate  ·  ↵ Open  ·  Esc Close', style: ax.typo.caption.copyWith(color: c.textSubtle)),
                              const Spacer(),
                              Text(
                                '${items.length} ${items.length == 1 ? 'item' : 'items'}',
                                style: ax.typo.caption.copyWith(color: c.textMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTile(AxSection s, double width, {required bool highlighted}) {
    final win = widget.windows.windowFor(s);
    final (fg, bg) = _iconColors(s, context.ax.colors);
    return SizedBox(
      width: width,
      child: _LauncherTile(
        section: s,
        blurb: _blurbs[s]!,
        fgColor: fg,
        bgColor: bg,
        highlighted: highlighted,
        isOpen: win != null,
        isMinimized: win?.minimized ?? false,
        onTap: () => widget.onOpen(s),
      ),
    );
  }
}

class _LauncherTile extends StatefulWidget {
  const _LauncherTile({
    required this.section,
    required this.blurb,
    required this.fgColor,
    required this.bgColor,
    required this.highlighted,
    required this.isOpen,
    required this.isMinimized,
    required this.onTap,
  });

  final AxSection section;
  final String blurb;
  final Color fgColor;
  final Color bgColor;
  final bool highlighted;
  final bool isOpen;
  final bool isMinimized;
  final VoidCallback onTap;

  @override
  State<_LauncherTile> createState() => _LauncherTileState();
}

class _LauncherTileState extends State<_LauncherTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final label = axSectionLabels[widget.section]!;
    final active = _hovered || widget.highlighted;

    return Semantics(
      button: true,
      label: 'Open $label',
      excludeSemantics: true,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.sm + 2),
            decoration: BoxDecoration(
              color: active ? c.accentWash : c.surfaceAlt.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(ax.radii.md),
              border: Border.all(color: active ? c.accent.withValues(alpha: 0.55) : c.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: widget.bgColor, borderRadius: BorderRadius.circular(ax.radii.md)),
                  child: Icon(axSectionIcons[widget.section], color: widget.fgColor, size: 20),
                ),
                SizedBox(width: ax.space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ax.typo.label.copyWith(color: c.text, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.blurb,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ax.typo.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                if (widget.isOpen) ...[
                  SizedBox(width: ax.space.xs),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: widget.isMinimized ? c.surfaceHigh : c.accentWash,
                      borderRadius: BorderRadius.circular(ax.radii.pill),
                    ),
                    child: Text(
                      widget.isMinimized ? 'Minimized' : 'Open',
                      style: ax.typo.caption.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: widget.isMinimized ? c.textMuted : c.accent,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KeycapBadge extends StatelessWidget {
  const _KeycapBadge({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ax.radii.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: c.surfaceAlt,
          borderRadius: BorderRadius.circular(ax.radii.sm),
          border: Border.all(color: c.border),
        ),
        child: Text(label, style: ax.typo.mono.copyWith(fontSize: 11, color: c.textMuted)),
      ),
    );
  }
}
