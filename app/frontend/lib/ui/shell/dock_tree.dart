import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/app_state.dart';

/// Which side of a target window or desktop root a dragged window will dock to.
enum DockSide { left, right, top, bottom }

/// Minimum and maximum split ratio for a [DockSplit] node.
const double kDockMinRatio = 0.15;
const double kDockMaxRatio = 0.85;

/// Describes a pending or active window-to-window dock target.
@immutable
class DockTarget {
  const DockTarget({required this.target, required this.side});

  final AxSection target;
  final DockSide side;

  @override
  bool operator ==(Object other) => other is DockTarget && other.target == target && other.side == side;

  @override
  int get hashCode => Object.hash(target, side);
}

/// Interactive divider handle between two children of a [DockSplit].
class DockSplitter {
  const DockSplitter({required this.node, required this.axis, required this.hitRect, required this.parentBounds});

  final DockSplit node;
  final Axis axis;
  final Rect hitRect;
  final Rect parentBounds;
}

/// A node in the hierarchical window docking tree.
///
/// Either a [DockLeaf] (holding an [AxSection] or `null` for open desktop
/// space) or a [DockSplit] dividing space between two child nodes.
sealed class DockNode {
  const DockNode();

  bool contains(AxSection section);

  bool get hasAnyWindow;

  Set<AxSection> get sections;

  /// Computes screen rectangles for every docked [AxSection] within [bounds].
  void layout(Rect bounds, double gap, Map<AxSection, Rect> out);

  /// Collects interactive splitter handles for all splits within [bounds].
  void collectSplitters(Rect bounds, double gap, List<DockSplitter> out);
}

/// A leaf node in the dock tree. When [section] is `null`, it represents
/// open desktop space (e.g. when only one window is docked to a side).
class DockLeaf extends DockNode {
  DockLeaf(this.section);

  AxSection? section;

  @override
  bool contains(AxSection s) => section == s;

  @override
  bool get hasAnyWindow => section != null;

  @override
  Set<AxSection> get sections => {?section};

  @override
  void layout(Rect bounds, double gap, Map<AxSection, Rect> out) {
    if (section != null) {
      out[section!] = bounds;
    }
  }

  @override
  void collectSplitters(Rect bounds, double gap, List<DockSplitter> out) {}
}

/// A binary split dividing [bounds] along [axis] at [ratio].
class DockSplit extends DockNode {
  DockSplit({required this.axis, this.ratio = 0.5, required this.first, required this.second});

  final Axis axis;
  double ratio;
  DockNode first;
  DockNode second;

  @override
  bool contains(AxSection s) => first.contains(s) || second.contains(s);

  @override
  bool get hasAnyWindow => first.hasAnyWindow || second.hasAnyWindow;

  @override
  Set<AxSection> get sections => {...first.sections, ...second.sections};

  (Rect, Rect) childBounds(Rect bounds, double gap) {
    final r = ratio.clamp(kDockMinRatio, kDockMaxRatio);
    if (axis == Axis.horizontal) {
      final avail = math.max(0.0, bounds.width - gap);
      final w1 = avail * r;
      final w2 = avail - w1;
      return (
        Rect.fromLTWH(bounds.left, bounds.top, w1, bounds.height),
        Rect.fromLTWH(bounds.left + w1 + gap, bounds.top, w2, bounds.height),
      );
    } else {
      final avail = math.max(0.0, bounds.height - gap);
      final h1 = avail * r;
      final h2 = avail - h1;
      return (
        Rect.fromLTWH(bounds.left, bounds.top, bounds.width, h1),
        Rect.fromLTWH(bounds.left, bounds.top + h1 + gap, bounds.width, h2),
      );
    }
  }

  @override
  void layout(Rect bounds, double gap, Map<AxSection, Rect> out) {
    final (r1, r2) = childBounds(bounds, gap);
    first.layout(r1, gap, out);
    second.layout(r2, gap, out);
  }

  @override
  void collectSplitters(Rect bounds, double gap, List<DockSplitter> out) {
    final (r1, r2) = childBounds(bounds, gap);
    if (first.hasAnyWindow || second.hasAnyWindow) {
      const hitThickness = 12.0;
      final hitRect = axis == Axis.horizontal
          ? Rect.fromLTWH(r1.right + gap / 2 - hitThickness / 2, bounds.top + 8, hitThickness, math.max(0.0, bounds.height - 16))
          : Rect.fromLTWH(bounds.left + 8, r1.bottom + gap / 2 - hitThickness / 2, math.max(0.0, bounds.width - 16), hitThickness);
      out.add(DockSplitter(node: this, axis: axis, hitRect: hitRect, parentBounds: bounds));
    }
    first.collectSplitters(r1, gap, out);
    second.collectSplitters(r2, gap, out);
  }
}

/// Removes [section] from [root], collapsing redundant splits and returning
/// `null` if no docked windows remain.
DockNode? removeFromDockTree(DockNode? root, AxSection section) {
  if (root == null) return null;
  final result = _removeNode(root, section);
  if (result == null || !result.hasAnyWindow) return null;
  return result;
}

DockNode? _removeNode(DockNode node, AxSection section) {
  switch (node) {
    case DockLeaf():
      return node.section == section ? null : node;
    case DockSplit():
      final nextFirst = _removeNode(node.first, section);
      final nextSecond = _removeNode(node.second, section);
      if (nextFirst == null && nextSecond == null) return null;
      if (nextFirst == null) return nextSecond;
      if (nextSecond == null) return nextFirst;
      node.first = nextFirst;
      node.second = nextSecond;
      return node;
  }
}

/// Returns a new or updated tree with [source] docked next to [target] on [side].
///
/// If [target] is not in [root] (e.g. [target] was floating), creates a root
/// split containing both [source] and [target].
DockNode dockIntoNode(DockNode? root, {required AxSection source, required AxSection target, required DockSide side}) {
  final cleaned = removeFromDockTree(root, source);
  if (cleaned == null || !cleaned.contains(target)) {
    return _makeSplit(DockLeaf(source), DockLeaf(target), side);
  }
  return _replaceTarget(cleaned, source: source, target: target, side: side);
}

DockNode _replaceTarget(DockNode node, {required AxSection source, required AxSection target, required DockSide side}) {
  switch (node) {
    case DockLeaf():
      if (node.section == target) {
        return _makeSplit(DockLeaf(source), DockLeaf(target), side);
      }
      return node;
    case DockSplit():
      node.first = _replaceTarget(node.first, source: source, target: target, side: side);
      node.second = _replaceTarget(node.second, source: source, target: target, side: side);
      return node;
  }
}

/// Docks [source] at the outer [side] of the entire dock tree [root].
///
/// If the opposite side of a top-level split is an empty [DockLeaf(null)],
/// [source] fills that open slot instead of nesting another split.
DockNode dockAtRoot(DockNode? root, {required AxSection source, required DockSide side}) {
  final cleaned = removeFromDockTree(root, source);
  if (cleaned == null) {
    return _makeSplit(DockLeaf(source), DockLeaf(null), side);
  }
  if (cleaned is DockSplit) {
    final wantAxis = (side == DockSide.left || side == DockSide.right) ? Axis.horizontal : Axis.vertical;
    if (cleaned.axis == wantAxis) {
      final isFirst = side == DockSide.left || side == DockSide.top;
      if (isFirst && cleaned.first is DockLeaf && (cleaned.first as DockLeaf).section == null) {
        (cleaned.first as DockLeaf).section = source;
        return cleaned;
      }
      if (!isFirst && cleaned.second is DockLeaf && (cleaned.second as DockLeaf).section == null) {
        (cleaned.second as DockLeaf).section = source;
        return cleaned;
      }
    }
  }
  return _makeSplit(DockLeaf(source), cleaned, side);
}

DockSplit _makeSplit(DockNode incoming, DockNode existing, DockSide side) {
  return switch (side) {
    DockSide.left => DockSplit(axis: Axis.horizontal, ratio: 0.5, first: incoming, second: existing),
    DockSide.right => DockSplit(axis: Axis.horizontal, ratio: 0.5, first: existing, second: incoming),
    DockSide.top => DockSplit(axis: Axis.vertical, ratio: 0.5, first: incoming, second: existing),
    DockSide.bottom => DockSplit(axis: Axis.vertical, ratio: 0.5, first: existing, second: incoming),
  };
}

/// Deep-clones [node] so preview calculations never mutate the live tree.
DockNode? cloneDockTree(DockNode? node) {
  if (node == null) return null;
  return switch (node) {
    DockLeaf(:final section) => DockLeaf(section),
    DockSplit(:final axis, :final ratio, :final first, :final second) => DockSplit(
      axis: axis,
      ratio: ratio,
      first: cloneDockTree(first)!,
      second: cloneDockTree(second)!,
    ),
  };
}
