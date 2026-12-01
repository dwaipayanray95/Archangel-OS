import 'package:flutter/material.dart';

import '../../../services/browser_service.dart';
import '../../ui.dart';
import 'browser_tabs.dart';
import 'browser_url.dart';

const String kBrowserCapTooltip = "That's as many tabs as Archangel OS keeps open.";

/// Row height for the chrome: 44, or the platform's touch target if larger.
double browserRowHeight(BuildContext context) => axMinTarget(context) < 44 ? 44 : axMinTarget(context);

/// A site's icon, or a globe when there is none.
class BrowserFavicon extends StatelessWidget {
  const BrowserFavicon({super.key, this.url, this.size = 16});

  final Uri? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.ax.colors;
    final globe = Icon(Icons.public, size: size, color: c.textMuted);
    final u = url;
    if (u == null || (u.scheme != 'https' && u.scheme != 'http')) return globe;
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Image.network(u.toString(), width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => globe),
      ),
    );
  }
}

/// Shows the address with the host emphasised and the rest muted, until it
/// is edited.
class _OmniboxController extends TextEditingController {
  bool emphasise = true;

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    if (!emphasise || text.isEmpty || value.composing.isValid) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final c = context.ax.colors;
    final parts = splitUrlForDisplay(text);
    return TextSpan(
      style: style,
      children: [
        TextSpan(
          text: parts.prefix,
          style: TextStyle(color: c.textMuted),
        ),
        TextSpan(
          text: parts.host,
          style: TextStyle(color: c.text),
        ),
        TextSpan(
          text: parts.rest,
          style: TextStyle(color: c.textMuted),
        ),
      ],
    );
  }
}

/// The address field: a mono pill holding the page's address, security indicator,
/// clear button, and live bookmark/history suggestions while typing.
class BrowserOmnibox extends StatefulWidget {
  const BrowserOmnibox({super.key, required this.tab, this.trailing, this.service, this.focusNode});

  final BrowserTab tab;

  /// Inside the pill, on its right (the bookmark star on wide).
  final Widget? trailing;

  /// Used for live bookmark & history suggestions while typing.
  final BrowserService? service;

  /// Optional external focus node (e.g. for Cmd+L or new-tab search jump).
  final FocusNode? focusNode;

  @override
  State<BrowserOmnibox> createState() => _BrowserOmniboxState();
}

class _OmniboxSuggestion {
  const _OmniboxSuggestion({required this.url, required this.title, required this.isBookmark});

  final String url;
  final String title;
  final bool isBookmark;

  String get host => Uri.tryParse(url)?.host ?? url;
}

class _BrowserOmniboxState extends State<BrowserOmnibox> {
  final _controller = _OmniboxController();
  final _layerLink = LayerLink();
  FocusNode? _ownedFocus;
  OverlayEntry? _overlay;
  double _pillWidth = 0;

  FocusNode get _focus => widget.focusNode ?? (_ownedFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    widget.tab.addListener(_sync);
    _focus.addListener(_onFocus);
    _controller.addListener(_onTextChanged);
    _controller.text = widget.tab.address;
  }

  @override
  void didUpdateWidget(covariant BrowserOmnibox old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownedFocus)?.removeListener(_onFocus);
      _focus.addListener(_onFocus);
    }
    if (old.tab != widget.tab) {
      old.tab.removeListener(_sync);
      widget.tab.addListener(_sync);
      _sync();
    }
  }

  @override
  void dispose() {
    _removeOverlay();
    widget.tab.removeListener(_sync);
    _focus.removeListener(_onFocus);
    _ownedFocus?.dispose();
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    super.dispose();
  }

  void _sync() {
    if (_focus.hasFocus) return;
    final address = widget.tab.address;
    if (_controller.text != address) _controller.text = address;
  }

  void _onTextChanged() {
    if (!_focus.hasFocus) return;
    setState(() {});
    _refreshOverlay();
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _controller.emphasise = false;
      _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
      // The tap that focused the field also places the caret; select again after it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focus.hasFocus) {
          _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
          _refreshOverlay();
        }
      });
    } else {
      _removeOverlay();
      _controller.emphasise = true;
      _controller.text = widget.tab.address;
    }
    setState(() {});
  }

  void _submit(String value) {
    _removeOverlay();
    _focus.unfocus();
    widget.tab.submit(value);
  }

  void _pickSuggestion(_OmniboxSuggestion item) {
    _removeOverlay();
    _focus.unfocus();
    final uri = Uri.tryParse(item.url);
    if (uri != null) {
      widget.tab.open(uri);
    } else {
      widget.tab.submit(item.url);
    }
  }

  List<_OmniboxSuggestion> _suggestions() {
    final svc = widget.service;
    if (svc == null) return const [];
    final raw = _controller.text.trim().toLowerCase();
    final isCurrentAddress = raw.isNotEmpty && raw == widget.tab.address.trim().toLowerCase();
    final q = isCurrentAddress ? '' : raw;
    final seen = <String>{};
    final out = <_OmniboxSuggestion>[];

    for (final b in svc.bookmarks) {
      if (q.isNotEmpty && !b.title.toLowerCase().contains(q) && !b.url.toLowerCase().contains(q)) continue;
      final key = canonicalPageUrl(b.url);
      if (seen.add(key)) {
        out.add(_OmniboxSuggestion(url: b.url, title: b.title.isEmpty ? b.host : b.title, isBookmark: true));
      }
      if (out.length >= 6) return out;
    }
    for (final v in svc.history) {
      if (q.isNotEmpty && !v.title.toLowerCase().contains(q) && !v.url.toLowerCase().contains(q)) continue;
      final key = canonicalPageUrl(v.url);
      if (seen.add(key)) {
        out.add(_OmniboxSuggestion(url: v.url, title: v.title.isEmpty ? v.host : v.title, isBookmark: false));
      }
      if (out.length >= 6) return out;
    }
    return out;
  }

  void _refreshOverlay() {
    if (!mounted || !_focus.hasFocus) {
      _removeOverlay();
      return;
    }
    final items = _suggestions();
    if (items.isEmpty || _pillWidth <= 0) {
      _removeOverlay();
      return;
    }
    if (_overlay == null) {
      final state = Overlay.maybeOf(context);
      if (state == null) return;
      _overlay = OverlayEntry(builder: (ctx) => _buildOverlay(ctx));
      state.insert(_overlay!);
    } else {
      _overlay!.markNeedsBuild();
    }
  }

  void _removeOverlay() {
    _overlay?.remove();
    _overlay = null;
  }

  Widget _buildOverlay(BuildContext ctx) {
    final items = _suggestions();
    if (items.isEmpty) return const SizedBox.shrink();
    final ax = context.ax;
    final c = ax.colors;
    return Positioned(
      width: _pillWidth,
      child: CompositedTransformFollower(
        link: _layerLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.topLeft,
        offset: const Offset(0, 6),
        child: TextFieldTapRegion(
          child: Material(
            color: Colors.transparent,
            child: AxGlass(
              strong: true,
              radius: ax.radii.md,
              padding: EdgeInsets.symmetric(vertical: ax.space.xs),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in items)
                    InkWell(
                      onTap: () => _pickSuggestion(item),
                      borderRadius: BorderRadius.circular(ax.radii.sm),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.sm),
                        child: Row(
                          children: [
                            Icon(
                              item.isBookmark ? Icons.star_rounded : Icons.history_rounded,
                              size: 16,
                              color: item.isBookmark ? c.accent : c.textMuted,
                            ),
                            SizedBox(width: ax.space.sm),
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ax.typo.body.copyWith(color: c.text, fontSize: 13),
                              ),
                            ),
                            SizedBox(width: ax.space.md),
                            Flexible(
                              flex: 0,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 180),
                                child: Text(
                                  item.host,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: ax.typo.mono.copyWith(color: c.textMuted, fontSize: 12),
                                ),
                              ),
                            ),
                          ],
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

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final url = widget.tab.controller.currentUrl;
    final view = widget.tab.view;
    final insecure = isInsecureUri(url) && view == BrowserTabView.page;
    final secure = url != null && url.scheme.toLowerCase() == 'https' && view == BrowserTabView.page;
    final blocked = view == BrowserTabView.blocked;

    Widget leadingIcon;
    if (insecure) {
      leadingIcon = Flexible(
        flex: 0,
        child: AxPill(label: 'Not secure', icon: Icons.warning_amber_rounded, fg: c.warning, bg: c.warningWash, dense: true),
      );
    } else if (blocked) {
      leadingIcon = Icon(Icons.gpp_maybe_outlined, size: 16, color: c.warning);
    } else if (secure) {
      leadingIcon = Tooltip(
        message: 'Secure connection (HTTPS)',
        child: Icon(Icons.lock_outline_rounded, size: 15, color: c.success),
      );
    } else {
      leadingIcon = Icon(Icons.search_rounded, size: 16, color: c.textMuted);
    }

    return LayoutBuilder(
      builder: (context, box) {
        _pillWidth = box.maxWidth;
        return CompositedTransformTarget(
          link: _layerLink,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            constraints: BoxConstraints(minHeight: browserRowHeight(context)),
            decoration: BoxDecoration(
              color: c.glassStrong,
              borderRadius: BorderRadius.circular(ax.radii.pill),
              border: Border.all(color: _focus.hasFocus ? c.accent : c.outline, width: _focus.hasFocus ? 1.75 : 1),
              boxShadow: _focus.hasFocus ? [BoxShadow(color: c.accent.withValues(alpha: 0.16), blurRadius: 12, spreadRadius: 1)] : null,
            ),
            padding: EdgeInsets.only(left: ax.space.md, right: widget.trailing == null ? ax.space.sm : 0),
            child: Row(
              children: [
                leadingIcon,
                SizedBox(width: ax.space.sm),
                Expanded(
                  child: TextField(
                    key: const ValueKey('browser-omnibox'),
                    controller: _controller,
                    focusNode: _focus,
                    style: ax.typo.mono.copyWith(color: c.text),
                    textInputAction: TextInputAction.go,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    maxLines: 1,
                    onSubmitted: _submit,
                    cursorColor: c.accent,
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.symmetric(vertical: ax.space.sm),
                      hintText: 'Search, or type an address',
                      hintStyle: ax.typo.mono.copyWith(color: c.textSubtle),
                    ),
                  ),
                ),
                if (_focus.hasFocus && _controller.text.isNotEmpty)
                  Tooltip(
                    message: 'Clear address',
                    child: InkResponse(
                      onTap: () {
                        _controller.clear();
                        _focus.requestFocus();
                      },
                      radius: 14,
                      child: Padding(
                        padding: EdgeInsets.all(ax.space.xs),
                        child: Icon(Icons.close_rounded, size: 15, color: c.textMuted),
                      ),
                    ),
                  ),
                if (widget.trailing != null) widget.trailing!,
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Back and forward.
List<Widget> browserNavButtons(BrowserTab tab) => [
  AxIconButton(icon: Icons.arrow_back, tooltip: 'Back', onPressed: tab.controller.canGoBack ? tab.goBack : null),
  AxIconButton(icon: Icons.arrow_forward, tooltip: 'Forward', onPressed: tab.controller.canGoForward ? tab.controller.goForward : null),
];

/// Reload, or Stop while the page is loading.
Widget browserReloadButton(BrowserTab tab) {
  final loading = tab.controller.isLoading;
  return AxIconButton(
    icon: loading ? Icons.close : Icons.refresh,
    tooltip: loading ? 'Stop' : 'Reload',
    onPressed: loading ? tab.controller.stop : (tab.controller.currentUrl == null ? null : tab.reload),
  );
}

/// The bookmark star.
Widget browserBookmarkButton({required bool bookmarked, required VoidCallback? onPressed}) => AxIconButton(
  icon: bookmarked ? Icons.star_rounded : Icons.star_border_rounded,
  tooltip: bookmarked ? 'Remove bookmark' : 'Add bookmark',
  onPressed: onPressed,
  selected: bookmarked,
);

enum BrowserMenuChoice { history, bookmarks, copyLink, newTab }

/// The overflow menu: History, Bookmarks, Copy link, New tab.
class BrowserOverflowMenu extends StatelessWidget {
  const BrowserOverflowMenu({super.key, required this.onChoose, this.canCopyLink = false, this.canNewTab = true});

  final ValueChanged<BrowserMenuChoice> onChoose;
  final bool canCopyLink;
  final bool canNewTab;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final target = axMinTarget(context);
    return PopupMenuButton<BrowserMenuChoice>(
      tooltip: 'More options',
      icon: const Icon(Icons.more_horiz),
      iconColor: c.textMuted,
      constraints: const BoxConstraints(minWidth: 190),
      style: IconButton.styleFrom(minimumSize: Size(target, target), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ax.radii.md),
        side: BorderSide(color: c.glassBorder),
      ),
      onSelected: onChoose,
      itemBuilder: (_) => [
        PopupMenuItem(
          value: BrowserMenuChoice.history,
          child: Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: c.textMuted),
              SizedBox(width: ax.space.sm),
              const Text('History'),
            ],
          ),
        ),
        PopupMenuItem(
          value: BrowserMenuChoice.bookmarks,
          child: Row(
            children: [
              Icon(Icons.bookmarks_outlined, size: 18, color: c.textMuted),
              SizedBox(width: ax.space.sm),
              const Text('Bookmarks'),
            ],
          ),
        ),
        if (canCopyLink)
          PopupMenuItem(
            value: BrowserMenuChoice.copyLink,
            child: Row(
              children: [
                Icon(Icons.link_rounded, size: 18, color: c.textMuted),
                SizedBox(width: ax.space.sm),
                const Text('Copy link'),
              ],
            ),
          ),
        if (canNewTab)
          PopupMenuItem(
            value: BrowserMenuChoice.newTab,
            child: Row(
              children: [
                Icon(Icons.add_rounded, size: 18, color: c.textMuted),
                SizedBox(width: ax.space.sm),
                const Text('Open new tab'),
              ],
            ),
          ),
      ],
    );
  }
}

/// The 2px accent line under the chrome while a page loads. It is simply
/// absent when nothing is loading.
class BrowserProgressLine extends StatelessWidget {
  const BrowserProgressLine({super.key, required this.tab});

  final BrowserTab tab;

  @override
  Widget build(BuildContext context) {
    final c = context.ax.colors;
    final controller = tab.controller;
    return SizedBox(
      height: 2,
      child: controller.isLoading
          ? Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                key: const ValueKey('browser-progress'),
                widthFactor: controller.progress.clamp(0.03, 1.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.accent,
                    boxShadow: [BoxShadow(color: c.accent.withValues(alpha: 0.45), blurRadius: 6)],
                  ),
                  child: const SizedBox(height: 2),
                ),
              ),
            )
          : null,
    );
  }
}

/// Wide chrome: back, forward, reload, the address, and the menu.
class BrowserChromeWide extends StatelessWidget {
  const BrowserChromeWide({
    super.key,
    required this.tab,
    required this.bookmarked,
    required this.onBookmark,
    required this.onMenu,
    this.service,
    this.omniboxFocusNode,
    this.canNewTab = true,
  });

  final BrowserTab tab;
  final bool bookmarked;
  final VoidCallback? onBookmark;
  final ValueChanged<BrowserMenuChoice> onMenu;
  final BrowserService? service;
  final FocusNode? omniboxFocusNode;
  final bool canNewTab;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    return Row(
      children: [
        ...browserNavButtons(tab),
        browserReloadButton(tab),
        SizedBox(width: ax.space.sm),
        Expanded(
          child: BrowserOmnibox(
            key: ValueKey('omnibox-${tab.id}'),
            tab: tab,
            service: service,
            focusNode: omniboxFocusNode,
            trailing: browserBookmarkButton(bookmarked: bookmarked, onPressed: onBookmark),
          ),
        ),
        BrowserOverflowMenu(onChoose: onMenu, canCopyLink: tab.canBookmark, canNewTab: canNewTab),
      ],
    );
  }
}

/// Narrow chrome: the address and reload on one row; back, forward, the
/// star, the tab count and the menu on the next.
class BrowserChromeNarrow extends StatelessWidget {
  const BrowserChromeNarrow({
    super.key,
    required this.tab,
    required this.tabCount,
    required this.bookmarked,
    required this.onBookmark,
    required this.onMenu,
    required this.onShowTabs,
    this.service,
    this.omniboxFocusNode,
    this.canNewTab = true,
  });

  final BrowserTab tab;
  final int tabCount;
  final bool bookmarked;
  final VoidCallback? onBookmark;
  final ValueChanged<BrowserMenuChoice> onMenu;
  final VoidCallback onShowTabs;
  final BrowserService? service;
  final FocusNode? omniboxFocusNode;
  final bool canNewTab;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: BrowserOmnibox(key: ValueKey('omnibox-${tab.id}'), tab: tab, service: service, focusNode: omniboxFocusNode),
            ),
            browserReloadButton(tab),
          ],
        ),
        SizedBox(height: ax.space.xs),
        Row(
          children: [
            ...browserNavButtons(tab),
            browserBookmarkButton(bookmarked: bookmarked, onPressed: onBookmark),
            const Spacer(),
            BrowserTabCount(count: tabCount, onTap: onShowTabs),
            BrowserOverflowMenu(onChoose: onMenu, canCopyLink: tab.canBookmark, canNewTab: canNewTab),
          ],
        ),
      ],
    );
  }
}

/// The tab-count pill ("3") that opens the tab list on narrow screens.
class BrowserTabCount extends StatelessWidget {
  const BrowserTabCount({super.key, required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Tooltip(
      message: 'Show tabs',
      child: Semantics(
        button: true,
        label: 'Show tabs, $count open',
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('browser-tab-count'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(ax.radii.pill),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: axMinTarget(context), minHeight: axMinTarget(context)),
            child: Center(
              child: Container(
                constraints: const BoxConstraints(minWidth: 32),
                height: 28,
                alignment: Alignment.center,
                padding: EdgeInsets.symmetric(horizontal: ax.space.sm),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(ax.radii.pill),
                  border: Border.all(color: c.textMuted, width: 1.5),
                ),
                child: Text('$count', style: ax.typo.label.copyWith(color: c.text)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
