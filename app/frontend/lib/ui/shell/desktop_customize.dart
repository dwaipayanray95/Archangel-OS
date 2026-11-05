import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../services/wallpaper_service.dart';
import '../components/ax_button.dart';
import '../theme.dart';
import 'desktop_prefs.dart';
import 'desktop_wallpaper_picker.dart';
import 'destinations.dart';

/// "Customize the desktop": wallpaper (built in, or a picture from the
/// person's server), where the dock sits, how big it is,
/// whether it hides itself, the health widget and which apps the dock keeps.
Future<void> showDesktopCustomize(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const DesktopCustomizeDialog());
}

class DesktopCustomizeDialog extends StatelessWidget {
  const DesktopCustomizeDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final prefs = context.watch<DesktopPrefs>();
    WallpaperService? wallpapers;
    try {
      wallpapers = Provider.of<WallpaperService>(context);
    } catch (_) {
      wallpapers = null;
    }
    Widget heading(String t) => Padding(
      padding: EdgeInsets.only(top: ax.space.lg, bottom: ax.space.sm),
      child: Text(t, style: ax.typo.label.copyWith(color: c.text)),
    );
    final order = [
      ...prefs.pinned,
      for (final s in AxSection.values)
        if (!prefs.isPinned(s)) s,
    ];
    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ax.radii.xl),
        side: BorderSide(color: c.glassBorder),
      ),
      insetPadding: EdgeInsets.all(ax.space.lg),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(ax.space.xl, ax.space.xl, ax.space.xl, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Customize the desktop', style: ax.typo.headline.copyWith(color: c.text)),
                  SizedBox(height: ax.space.xs),
                  Text(
                    'Make it yours. Your server keeps it in step across your devices when it can.',
                    style: ax.typo.body.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: ax.space.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    heading('Wallpaper'),
                    Wrap(
                      spacing: ax.space.sm,
                      runSpacing: ax.space.sm,
                      children: [
                        for (final w in DeskWallpaper.values)
                          DeskWallpaperSwatch(
                            wallpaper: w,
                            selected: prefs.wallpaperPath == null && prefs.wallpaper == w,
                            onTap: () {
                              prefs.wallpaper = w;
                              prefs.wallpaperPath = null;
                            },
                          ),
                      ],
                    ),
                    if (wallpapers != null) _ServerWallpaper(prefs: prefs, wallpapers: wallpapers),
                    heading('Dock position'),
                    // Icons go when the dialog is too narrow for them.
                    LayoutBuilder(
                      builder: (context, box) {
                        final icons = box.maxWidth >= 330;
                        return SegmentedButton<DockPosition>(
                          key: const ValueKey('dock-position'),
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: DockPosition.left,
                              label: const Text('Left'),
                              icon: icons ? const Icon(Icons.align_horizontal_left) : null,
                            ),
                            ButtonSegment(
                              value: DockPosition.bottom,
                              label: const Text('Bottom'),
                              icon: icons ? const Icon(Icons.align_vertical_bottom) : null,
                            ),
                            ButtonSegment(
                              value: DockPosition.right,
                              label: const Text('Right'),
                              icon: icons ? const Icon(Icons.align_horizontal_right) : null,
                            ),
                          ],
                          selected: {prefs.dockPosition},
                          onSelectionChanged: (v) => prefs.dockPosition = v.first,
                        );
                      },
                    ),
                    heading('Dock size'),
                    SegmentedButton<DockSize>(
                      key: const ValueKey('dock-size'),
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: DockSize.small, label: Text('Small')),
                        ButtonSegment(value: DockSize.medium, label: Text('Medium')),
                        ButtonSegment(value: DockSize.large, label: Text('Large')),
                      ],
                      selected: {prefs.dockSize},
                      onSelectionChanged: (v) => prefs.dockSize = v.first,
                    ),
                    SizedBox(height: ax.space.md),
                    SwitchListTile(
                      key: const ValueKey('dock-autohide'),
                      contentPadding: EdgeInsets.zero,
                      title: Text('Hide the dock automatically', style: ax.typo.body.copyWith(color: c.text)),
                      subtitle: Text('It slides back when you point at its edge.', style: ax.typo.caption.copyWith(color: c.textMuted)),
                      value: prefs.autoHide,
                      onChanged: (v) => prefs.autoHide = v,
                    ),
                    SwitchListTile(
                      key: const ValueKey('show-widget'),
                      contentPadding: EdgeInsets.zero,
                      title: Text('Show the health widget', style: ax.typo.body.copyWith(color: c.text)),
                      subtitle: Text(
                        'CPU, memory and disk at a glance, on the desktop.',
                        style: ax.typo.caption.copyWith(color: c.textMuted),
                      ),
                      value: prefs.showWidget,
                      onChanged: (v) => prefs.showWidget = v,
                    ),
                    SwitchListTile(
                      key: const ValueKey('show-wallpaper-wordmark'),
                      contentPadding: EdgeInsets.zero,
                      title: Text('Show wordmark on wallpaper', style: ax.typo.body.copyWith(color: c.text)),
                      subtitle: Text(
                        'Display the Archangel OS wordmark on the desktop.',
                        style: ax.typo.caption.copyWith(color: c.textMuted),
                      ),
                      value: prefs.showWallpaperWordmark,
                      onChanged: (v) => prefs.showWallpaperWordmark = v,
                    ),
                    heading('In the dock'),
                    for (final s in order)
                      _PinRow(
                        section: s,
                        pinned: prefs.isPinned(s),
                        canUp: prefs.isPinned(s) && prefs.pinned.first != s,
                        canDown: prefs.isPinned(s) && prefs.pinned.last != s,
                        onToggle: () => prefs.togglePin(s),
                        onMove: (by) => prefs.movePin(s, by),
                      ),
                    SizedBox(height: ax.space.md),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(ax.space.xl, ax.space.sm, ax.space.xl, ax.space.xl),
              // A Wrap, not a Row: on a narrow screen the buttons stack.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: ax.space.sm,
                runSpacing: ax.space.sm,
                children: [
                  AxButton.ghost(label: 'Reset to default', onPressed: prefs.reset),
                  AxButton(label: 'Done', onPressed: () => Navigator.of(context).pop()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "A picture from your server": the choice, and in plain words why it is not
/// showing when it is not.
class _ServerWallpaper extends StatelessWidget {
  const _ServerWallpaper({required this.prefs, required this.wallpapers});

  final DesktopPrefs prefs;
  final WallpaperService wallpapers;

  Future<void> _choose(BuildContext context) async {
    final path = await showWallpaperPicker(context);
    if (path != null) prefs.wallpaperPath = path;
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final path = prefs.wallpaperPath;
    final mine = path != null && wallpapers.path == path;
    final fileName = path?.substring(path.lastIndexOf('/') + 1);
    final message = mine ? wallpapers.message : null;
    final showing = mine && wallpapers.status == WallpaperStatus.ready;
    return Padding(
      padding: EdgeInsets.only(top: ax.space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (path == null)
            Text('Or use a picture from your server.', style: ax.typo.caption.copyWith(color: c.textMuted))
          else
            Row(
              children: [
                Icon(showing ? Icons.check_circle : Icons.cloud_outlined, size: 16, color: showing ? c.accent : c.textMuted),
                SizedBox(width: ax.space.sm),
                Expanded(
                  child: Text(
                    fileName!,
                    key: const ValueKey('wallpaper-server-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ax.typo.body.copyWith(color: c.text),
                  ),
                ),
              ],
            ),
          if (message != null)
            Padding(
              padding: EdgeInsets.only(top: ax.space.xs),
              child: Text(
                message,
                key: const ValueKey('wallpaper-server-message'),
                style: ax.typo.caption.copyWith(
                  color: wallpapers.usingSavedCopy || wallpapers.status == WallpaperStatus.loading ? c.textMuted : c.warning,
                ),
              ),
            ),
          SizedBox(height: ax.space.sm),
          Wrap(
            spacing: ax.space.sm,
            runSpacing: ax.space.sm,
            children: [
              AxButton.secondary(
                key: const ValueKey('wallpaper-server-pick'),
                label: path == null ? 'Choose from your server…' : 'Choose another…',
                icon: Icons.cloud_outlined,
                onPressed: () => _choose(context),
              ),
              if (path != null)
                AxButton.ghost(
                  key: const ValueKey('wallpaper-server-remove'),
                  label: 'Use a built-in one',
                  onPressed: () => prefs.wallpaperPath = null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class DeskWallpaperSwatch extends StatelessWidget {
  const DeskWallpaperSwatch({super.key, required this.wallpaper, required this.selected, required this.onTap});
  final DeskWallpaper wallpaper;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final second = wallpaper.secondGlow;
    final preview = wallpaper.base == null
        // Halo: the theme's own glows.
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: c.bg,
              gradient: RadialGradient(center: const Alignment(-0.8, -0.8), radius: 1.3, colors: [c.orbA, c.orbA.withValues(alpha: 0)]),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(center: const Alignment(0.9, 0.9), radius: 1.2, colors: [c.orbB, c.orbB.withValues(alpha: 0)]),
              ),
            ),
          )
        : DecoratedBox(
            decoration: BoxDecoration(color: wallpaper.base),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (second != null) DecoratedBox(decoration: BoxDecoration(gradient: second)),
                DecoratedBox(decoration: BoxDecoration(gradient: wallpaper.gradient)),
              ],
            ),
          );
    return Semantics(
      button: true,
      selected: selected,
      label: '${wallpaper.label} wallpaper',
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: wallpaper.label,
        child: InkWell(
          key: ValueKey('wall-${wallpaper.name}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(ax.radii.md),
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 92,
                height: 58,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(ax.radii.md),
                  border: Border.all(color: selected ? c.accent : c.border, width: selected ? 2 : 1),
                ),
                child: ClipRRect(borderRadius: BorderRadius.circular(ax.radii.md - 3), child: preview),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (selected) ...[Icon(Icons.check_circle, size: 13, color: c.accent), const SizedBox(width: 3)],
                  Text(wallpaper.label, style: ax.typo.caption.copyWith(color: selected ? c.text : c.textMuted)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PinRow extends StatelessWidget {
  const _PinRow({
    required this.section,
    required this.pinned,
    required this.canUp,
    required this.canDown,
    required this.onToggle,
    required this.onMove,
  });

  final AxSection section;
  final bool pinned;
  final bool canUp;
  final bool canDown;
  final VoidCallback onToggle;
  final void Function(int by) onMove;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final label = axSectionLabels[section]!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(axSectionIcons[section], size: 20, color: pinned ? c.accent : c.textSubtle),
          SizedBox(width: ax.space.md),
          Expanded(
            child: Text(label, style: ax.typo.body.copyWith(color: pinned ? c.text : c.textMuted)),
          ),
          IconButton(tooltip: 'Move $label up', icon: const Icon(Icons.keyboard_arrow_up), onPressed: canUp ? () => onMove(-1) : null),
          IconButton(tooltip: 'Move $label down', icon: const Icon(Icons.keyboard_arrow_down), onPressed: canDown ? () => onMove(1) : null),
          Switch(key: ValueKey('pin-${section.name}'), value: pinned, onChanged: (_) => onToggle()),
        ],
      ),
    );
  }
}
