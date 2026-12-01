import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/browser_service.dart';
import '../../ui.dart';
import 'browser_chrome.dart';
import 'browser_lists.dart';
import 'browser_states.dart';
import 'browser_tab_strip.dart';
import 'browser_tabs.dart';
import 'web_view_host.dart';

/// At or above this width the browser shows the tab strip and one chrome row.
const double kBrowserWideMinWidth = 720;

enum _BrowserPane { page, tabs, history, bookmarks }

/// The browser: tabs, chrome and the page area. It only knows
/// [AxWebController]; the real web view is installed in `main.dart`.
class BrowserWorkspace extends StatefulWidget {
  const BrowserWorkspace({super.key, required this.service, this.controllerFactory});

  final BrowserService service;

  /// Makes each tab's controller; defaults to [AxWebControllers.create].
  final AxWebControllerFactory? controllerFactory;

  @override
  State<BrowserWorkspace> createState() => _BrowserWorkspaceState();
}

class _BrowserWorkspaceState extends State<BrowserWorkspace> {
  late final BrowserTabs _tabs;
  final _omniboxFocus = FocusNode();
  _BrowserPane _pane = _BrowserPane.page;

  @override
  void initState() {
    super.initState();
    _tabs = BrowserTabs(service: widget.service, factory: widget.controllerFactory);
  }

  @override
  void dispose() {
    _omniboxFocus.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _show(_BrowserPane pane) => setState(() => _pane = pane);

  void _onMenu(BrowserMenuChoice choice) {
    switch (choice) {
      case BrowserMenuChoice.history:
        _show(_BrowserPane.history);
      case BrowserMenuChoice.bookmarks:
        _show(_BrowserPane.bookmarks);
      case BrowserMenuChoice.copyLink:
        _copyCurrentLink();
      case BrowserMenuChoice.newTab:
        _show(_BrowserPane.page);
        _tabs.newTab();
    }
  }

  void _copyCurrentLink() {
    final url = _tabs.selected.controller.currentUrl;
    if (url == null) return;
    Clipboard.setData(ClipboardData(text: url.toString()));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied to clipboard'), duration: Duration(seconds: 2)));
  }

  /// Opens [url] in the current tab and returns to the page.
  void _openHere(Uri url) {
    _show(_BrowserPane.page);
    _tabs.selected.open(url);
  }

  /// Opens [url] in a new tab (or current tab if at cap) and returns to the page.
  void _openInNewTab(Uri url) {
    _show(_BrowserPane.page);
    final tab = _tabs.newTab() ?? _tabs.selected;
    tab.open(url);
  }

  void _toggleBookmark(BrowserTab tab) {
    final url = tab.controller.currentUrl;
    if (url == null) return;
    widget.service.toggleBookmark(url.toString(), title: tab.controller.title);
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts() {
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    SingleActivator key(LogicalKeyboardKey k, {bool shift = false}) => SingleActivator(k, meta: mac, control: !mac, shift: shift);
    return {
      key(LogicalKeyboardKey.keyT): () {
        _show(_BrowserPane.page);
        _tabs.newTab();
        _omniboxFocus.requestFocus();
      },
      key(LogicalKeyboardKey.keyW): () {
        _show(_BrowserPane.page);
        _tabs.close(_tabs.selected);
      },
      key(LogicalKeyboardKey.keyL): () {
        _show(_BrowserPane.page);
        _omniboxFocus.requestFocus();
      },
      key(LogicalKeyboardKey.keyR): () {
        final tab = _tabs.selected;
        if (tab.controller.isLoading) {
          tab.controller.stop();
        } else if (tab.controller.currentUrl != null) {
          tab.reload();
        }
      },
      key(LogicalKeyboardKey.keyD): () {
        if (_tabs.selected.canBookmark) _toggleBookmark(_tabs.selected);
      },
      key(LogicalKeyboardKey.keyY): () => _show(_BrowserPane.history),
      key(LogicalKeyboardKey.keyB, shift: true): () => _show(_BrowserPane.bookmarks),
    };
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final windowChrome = DesktopWindowScope.chromeOf(context);
    return CallbackShortcuts(
      bindings: _shortcuts(),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= kBrowserWideMinWidth;
          final listPad = EdgeInsets.all(AxPage.paddingFor(box.maxWidth));
          return ListenableBuilder(
            listenable: Listenable.merge([_tabs, widget.service, ..._tabs.tabs]),
            builder: (context, _) {
              final tab = _tabs.selected;
              final url = tab.controller.currentUrl;
              final bookmarked = url != null && widget.service.isBookmarked(url.toString());
              final onBookmark = tab.canBookmark ? () => _toggleBookmark(tab) : null;

              // Only the new-tab view uses this, and working it out walks the
              // whole history - so don't do it on every progress tick.
              final mostVisited = tab.view == BrowserTabView.newTab ? widget.service.mostVisited() : const <BrowserVisit>[];
              final bookmarks = tab.view == BrowserTabView.newTab ? widget.service.bookmarks : const <BrowserBookmark>[];
              final Widget page = _PageArea(
                tabs: _tabs,
                wide: wide,
                mostVisited: mostVisited,
                bookmarks: bookmarks,
                onFocusOmnibox: () => _omniboxFocus.requestFocus(),
                onOpenBookmarks: () => _show(_BrowserPane.bookmarks),
              );

              Widget topBar() {
                if (wide && windowChrome != null) {
                  return GestureDetector(
                    onPanStart: windowChrome.onDragStart,
                    onPanUpdate: windowChrome.onDragUpdate,
                    onPanEnd: (_) => windowChrome.onDragEnd(),
                    onPanCancel: windowChrome.onDragEnd,
                    onDoubleTap: windowChrome.onDoubleTap,
                    behavior: HitTestBehavior.translucent,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.move,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(ax.space.md, ax.space.xs, ax.space.sm, 0),
                        child: Row(
                          children: [
                            windowChrome.trafficLights,
                            SizedBox(width: ax.space.md),
                            Expanded(child: BrowserTabStrip(tabs: _tabs)),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                if (wide) {
                  return Padding(
                    padding: EdgeInsets.fromLTRB(ax.space.md, ax.space.xs, ax.space.sm, 0),
                    child: BrowserTabStrip(tabs: _tabs),
                  );
                }
                return const SizedBox.shrink();
              }

              final Widget browse = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide) ...[topBar(), SizedBox(height: ax.space.xs)],
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: wide ? ax.space.md : ax.space.sm).copyWith(top: wide ? 0 : ax.space.xs),
                    child: wide
                        ? BrowserChromeWide(
                            tab: tab,
                            bookmarked: bookmarked,
                            onBookmark: onBookmark,
                            onMenu: _onMenu,
                            service: widget.service,
                            omniboxFocusNode: _omniboxFocus,
                            canNewTab: !_tabs.atCap,
                          )
                        : BrowserChromeNarrow(
                            tab: tab,
                            tabCount: _tabs.tabs.length,
                            bookmarked: bookmarked,
                            onBookmark: onBookmark,
                            onMenu: _onMenu,
                            onShowTabs: () => _show(_BrowserPane.tabs),
                            service: widget.service,
                            omniboxFocusNode: _omniboxFocus,
                            canNewTab: !_tabs.atCap,
                          ),
                  ),
                  SizedBox(height: ax.space.xs),
                  BrowserProgressLine(tab: tab),
                  Expanded(child: page),
                ],
              );

              Widget wrapPane(Widget pane) {
                final content = Padding(padding: listPad, child: pane);
                if (windowChrome == null) return content;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GestureDetector(
                      onPanStart: windowChrome.onDragStart,
                      onPanUpdate: windowChrome.onDragUpdate,
                      onPanEnd: (_) => windowChrome.onDragEnd(),
                      onPanCancel: windowChrome.onDragEnd,
                      onDoubleTap: windowChrome.onDoubleTap,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.move,
                        child: Container(
                          height: 36,
                          padding: EdgeInsets.symmetric(horizontal: ax.space.md),
                          decoration: BoxDecoration(
                            border: Border(bottom: BorderSide(color: c.glassBorder)),
                          ),
                          child: Align(alignment: Alignment.centerLeft, child: windowChrome.trafficLights),
                        ),
                      ),
                    ),
                    Expanded(child: content),
                  ],
                );
              }

              final Widget? other = switch (_pane) {
                _BrowserPane.page => null,
                _BrowserPane.tabs => wrapPane(
                  BrowserTabList(tabs: _tabs, onPick: () => _show(_BrowserPane.page), onDone: () => _show(_BrowserPane.page)),
                ),
                _BrowserPane.history => wrapPane(
                  BrowserHistoryPage(
                    service: widget.service,
                    onBack: () => _show(_BrowserPane.page),
                    onOpen: _openHere,
                    onOpenNewTab: _tabs.atCap ? null : _openInNewTab,
                  ),
                ),
                _BrowserPane.bookmarks => wrapPane(
                  BrowserBookmarksPage(
                    service: widget.service,
                    onBack: () => _show(_BrowserPane.page),
                    onOpen: _openHere,
                    onOpenNewTab: _tabs.atCap ? null : _openInNewTab,
                  ),
                ),
              };
              // Wide windows keep the pages loaded behind History and Bookmarks;
              // narrow ones let go of them (phones are short on memory).
              if (!wide) return other ?? browse;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Offstage(offstage: other != null, child: browse),
                  if (other != null) Positioned.fill(child: other),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// The page card: the selected tab's web view (wide windows keep every
/// loaded tab mounted, narrow ones only the selected), with state views on top.
class _PageArea extends StatelessWidget {
  const _PageArea({
    required this.tabs,
    required this.wide,
    required this.mostVisited,
    required this.bookmarks,
    required this.onFocusOmnibox,
    required this.onOpenBookmarks,
  });

  final BrowserTabs tabs;
  final bool wide;
  final List<BrowserVisit> mostVisited;
  final List<BrowserBookmark> bookmarks;
  final VoidCallback onFocusOmnibox;
  final VoidCallback onOpenBookmarks;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final selected = tabs.selected;
    final view = selected.view;
    final covered = view != BrowserTabView.page;

    Widget host(BrowserTab t) => KeyedSubtree(
      key: ValueKey('page-${t.id}'),
      child: Offstage(
        offstage: t == selected && covered,
        child: AxWebViewHost(controller: t.controller),
      ),
    );

    final List<Widget> hosts;
    if (wide) {
      final list = tabs.tabs;
      hosts = [
        IndexedStack(
          index: tabs.selectedIndex,
          children: [for (final t in list) t.controller.currentUrl == null ? SizedBox.shrink(key: ValueKey('empty-${t.id}')) : host(t)],
        ),
      ];
    } else {
      hosts = [if (selected.controller.currentUrl != null) host(selected)];
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.glassBorder)),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ...hosts,
          if (view == BrowserTabView.newTab)
            Positioned.fill(
              child: ColoredBox(
                color: c.surface,
                child: BrowserNewTabView(
                  mostVisited: mostVisited,
                  bookmarks: bookmarks,
                  onFocusOmnibox: onFocusOmnibox,
                  onOpenBookmarks: onOpenBookmarks,
                  onOpen: (u) => selected.open(u),
                ),
              ),
            )
          else if (covered)
            Positioned.fill(
              child: ColoredBox(
                color: c.surface,
                child: BrowserTabStateView(tab: selected),
              ),
            ),
        ],
      ),
    );
  }
}
