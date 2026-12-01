import 'package:flutter/material.dart';

import '../../../services/browser_service.dart';
import '../../ui.dart';
import 'browser_tabs.dart';
import 'web_view_host.dart';

/// A calm, centred message with actions, scrolling if the window is tiny.
class BrowserStateFrame extends StatelessWidget {
  const BrowserStateFrame({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.message,
    this.badgeBg,
    this.badgeBorder,
    this.maxWidth = 460,
    this.children = const [],
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? message;
  final Color? badgeBg;
  final Color? badgeBorder;
  final double maxWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Padding(
                padding: EdgeInsets.all(ax.space.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: badgeBg ?? c.glass,
                        borderRadius: BorderRadius.circular(ax.radii.lg),
                        border: Border.all(color: badgeBorder ?? c.glassBorder),
                        boxShadow: [BoxShadow(color: iconColor.withValues(alpha: 0.14), blurRadius: 24, spreadRadius: 2)],
                      ),
                      child: Icon(icon, size: 30, color: iconColor),
                    ),
                    SizedBox(height: ax.space.lg),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: ax.typo.title.copyWith(color: c.text),
                      ),
                    ),
                    if (message != null) ...[
                      SizedBox(height: ax.space.sm),
                      Text(
                        message!,
                        textAlign: TextAlign.center,
                        style: ax.typo.body.copyWith(color: c.textMuted),
                      ),
                    ],
                    for (final w in children) ...[SizedBox(height: ax.space.lg), w],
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

/// A new tab with nothing loaded.
class BrowserNewTabView extends StatelessWidget {
  const BrowserNewTabView({
    super.key,
    required this.mostVisited,
    required this.onOpen,
    this.bookmarks = const [],
    this.onFocusOmnibox,
    this.onOpenBookmarks,
  });

  final List<BrowserVisit> mostVisited;
  final ValueChanged<Uri> onOpen;
  final List<BrowserBookmark> bookmarks;
  final VoidCallback? onFocusOmnibox;
  final VoidCallback? onOpenBookmarks;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return BrowserStateFrame(
      icon: Icons.public,
      iconColor: c.accent,
      badgeBg: c.accentWash,
      badgeBorder: c.accent.withValues(alpha: 0.25),
      title: 'Where to?',
      message: 'Type an address, or search.',
      maxWidth: 560,
      children: [
        if (onFocusOmnibox != null) _QuickJumpPill(onTap: onFocusOmnibox!),
        if (mostVisited.isNotEmpty)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('FREQUENT SITES', style: ax.typo.label.copyWith(color: c.textMuted, letterSpacing: 0.8, fontSize: 11)),
              SizedBox(height: ax.space.sm),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: ax.space.sm,
                runSpacing: ax.space.sm,
                children: [
                  for (final v in mostVisited)
                    _SiteChip(key: ValueKey('site-${v.host}'), host: v.host, onTap: () => onOpen(_siteRoot(v.url))),
                ],
              ),
            ],
          ),
        if (bookmarks.isNotEmpty)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('BOOKMARKS', style: ax.typo.label.copyWith(color: c.textMuted, letterSpacing: 0.8, fontSize: 11)),
                  if (onOpenBookmarks != null) ...[
                    SizedBox(width: ax.space.sm),
                    InkWell(
                      onTap: onOpenBookmarks,
                      borderRadius: BorderRadius.circular(ax.radii.pill),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: ax.space.xs, vertical: 2),
                        child: Text('View all', style: ax.typo.caption.copyWith(color: c.accent)),
                      ),
                    ),
                  ],
                ],
              ),
              SizedBox(height: ax.space.sm),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: ax.space.sm,
                runSpacing: ax.space.sm,
                children: [
                  for (final b in bookmarks.take(6))
                    _BookmarkChip(
                      bookmark: b,
                      onTap: () {
                        final uri = Uri.tryParse(b.url);
                        if (uri != null) onOpen(uri);
                      },
                    ),
                ],
              ),
            ],
          ),
        AxPill(
          key: const ValueKey('browser-routing-notice'),
          label: browserRoutingNotice,
          icon: Icons.info_outline,
          fg: c.info,
          bg: c.infoWash,
          wrap: true,
        ),
      ],
    );
  }
}

class _QuickJumpPill extends StatefulWidget {
  const _QuickJumpPill({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_QuickJumpPill> createState() => _QuickJumpPillState();
}

class _QuickJumpPillState extends State<_QuickJumpPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final shape = BorderRadius.circular(ax.radii.pill);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        key: const ValueKey('browser-newtab-jump'),
        onTap: widget.onTap,
        borderRadius: shape,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          constraints: const BoxConstraints(maxWidth: 380, minHeight: 44),
          padding: EdgeInsets.symmetric(horizontal: ax.space.lg, vertical: ax.space.sm),
          decoration: BoxDecoration(
            color: _hover ? c.glassStrong : c.glass,
            borderRadius: shape,
            border: Border.all(color: _hover ? c.accent.withValues(alpha: 0.45) : c.glassBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_rounded, size: 17, color: c.textMuted),
              SizedBox(width: ax.space.sm),
              Flexible(
                child: Text(
                  'Jump to address or search…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ax.typo.body.copyWith(color: c.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Told once, in the new-tab state: browsing goes out over this device's own
/// connection, not the user's server. Calm information, not a warning - the
/// server-routed browsing it mentions is on the backlog, not broken.
const browserRoutingNotice =
    "Pages open on this device, using this device's own internet connection. Routing your browsing through your own server is coming.";

Uri _siteRoot(String url) {
  final u = Uri.parse(url);
  return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null, path: '/');
}

class _SiteChip extends StatefulWidget {
  const _SiteChip({super.key, required this.host, required this.onTap});

  final String host;
  final VoidCallback onTap;

  @override
  State<_SiteChip> createState() => _SiteChipState();
}

class _SiteChipState extends State<_SiteChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final shape = BorderRadius.circular(ax.radii.pill);
    final initial = widget.host.isNotEmpty ? widget.host[0].toUpperCase() : '?';
    return Semantics(
      button: true,
      label: 'Open ${widget.host}',
      excludeSemantics: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: _hover ? c.glassStrong : c.glass,
          shape: RoundedRectangleBorder(
            borderRadius: shape,
            side: BorderSide(color: _hover ? c.accent.withValues(alpha: 0.4) : c.glassBorder),
          ),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: shape,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: axMinTarget(context), maxWidth: 220),
              child: Padding(
                padding: EdgeInsets.only(left: ax.space.sm, right: ax.space.lg),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: c.accentWash, shape: BoxShape.circle),
                      child: Text(initial, style: ax.typo.label.copyWith(color: c.accent, fontSize: 11)),
                    ),
                    SizedBox(width: ax.space.sm),
                    Flexible(
                      child: Text(
                        widget.host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ax.typo.mono.copyWith(color: c.text),
                      ),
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

class _BookmarkChip extends StatelessWidget {
  const _BookmarkChip({required this.bookmark, required this.onTap});

  final BrowserBookmark bookmark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final shape = BorderRadius.circular(ax.radii.pill);
    final label = bookmark.title.trim().isNotEmpty ? bookmark.title.trim() : bookmark.host;
    return Material(
      color: c.glass,
      shape: RoundedRectangleBorder(
        borderRadius: shape,
        side: BorderSide(color: c.glassBorder),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: shape,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: axMinTarget(context), maxWidth: 220),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: ax.space.md),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, size: 15, color: c.accent),
                SizedBox(width: ax.space.xs),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ax.typo.caption.copyWith(color: c.text),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String browserErrorMessage(AxWebError? error) => switch (error?.kind) {
  AxWebErrorKind.notFound => "That address doesn't exist.",
  AxWebErrorKind.timeout => 'The connection timed out.',
  AxWebErrorKind.certificate => "That site's security certificate isn't valid.",
  _ => 'Something went wrong loading that page.',
};

/// The page tab's overlay for blocked, error and offline states.
class BrowserTabStateView extends StatelessWidget {
  const BrowserTabStateView({super.key, required this.tab});

  final BrowserTab tab;

  @override
  Widget build(BuildContext context) {
    final c = context.ax.colors;
    final host = tab.controller.currentUrl?.host ?? '';
    switch (tab.view) {
      case BrowserTabView.blocked:
        return BrowserStateFrame(
          icon: Icons.lock_outline,
          iconColor: c.warning,
          badgeBg: c.warningWash,
          badgeBorder: c.warning.withValues(alpha: 0.35),
          title: "Archangel OS won't open that kind of link",
          message: 'It only opens web pages — addresses starting with http or https.',
          children: [AxButton(label: 'Back', icon: Icons.arrow_back, onPressed: tab.dismissBlocked)],
        );
      case BrowserTabView.offline:
        return BrowserStateFrame(
          icon: Icons.wifi_off_rounded,
          iconColor: c.danger,
          badgeBg: c.dangerWash,
          badgeBorder: c.danger.withValues(alpha: 0.35),
          title: "You're not connected to the internet",
          message: 'Check your connection, then try again.',
          children: [AxButton(label: 'Try again', icon: Icons.refresh, onPressed: tab.retry)],
        );
      case BrowserTabView.error:
        return BrowserStateFrame(
          icon: Icons.cloud_off_rounded,
          iconColor: c.danger,
          badgeBg: c.dangerWash,
          badgeBorder: c.danger.withValues(alpha: 0.35),
          title: "Couldn't open this page",
          message: browserErrorMessage(tab.error),
          children: [
            if (host.isNotEmpty) AxPill(label: host, icon: Icons.public, fg: c.textMuted, bg: c.glass, dense: true),
            AxButton(label: 'Try again', icon: Icons.refresh, onPressed: tab.retry),
            if (tab.controller.canGoBack) AxButton.secondary(label: 'Go back', icon: Icons.arrow_back, onPressed: tab.goBack),
          ],
        );
      case BrowserTabView.newTab:
      case BrowserTabView.page:
        return const SizedBox.shrink();
    }
  }
}
