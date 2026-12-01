import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/browser_service.dart';
import '../../ui.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _two(int n) => n.toString().padLeft(2, '0');

String browserTimeLabel(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// "Today", "Yesterday", or "18 Oct 2026".
String browserDayLabel(DateTime day, DateTime now) {
  final d = DateTime(day.year, day.month, day.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(d).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// One row: monogram badge, title, a mono second line, and quick actions.
class _ListRow extends StatefulWidget {
  const _ListRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.url,
    required this.host,
    required this.deleteTooltip,
    required this.onOpen,
    required this.onDelete,
    this.onOpenNewTab,
  });

  final String title;
  final String subtitle;
  final String url;
  final String host;
  final String deleteTooltip;
  final VoidCallback onOpen;
  final VoidCallback onDelete;
  final VoidCallback? onOpenNewTab;

  @override
  State<_ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<_ListRow> {
  bool _hover = false;

  void _copyLink() {
    Clipboard.setData(ClipboardData(text: widget.url));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied to clipboard'), duration: Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final initial = widget.host.isNotEmpty ? widget.host[0].toUpperCase() : '?';
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        onTap: widget.onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 58,
          color: _hover ? c.glass : Colors.transparent,
          padding: EdgeInsets.only(left: ax.space.lg, right: ax.space.xs),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.accentWash,
                  borderRadius: BorderRadius.circular(ax.radii.sm),
                  border: Border.all(color: c.accent.withValues(alpha: 0.2)),
                ),
                child: Text(initial, style: ax.typo.label.copyWith(color: c.accent, fontSize: 12)),
              ),
              SizedBox(width: ax.space.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ax.typo.body.copyWith(color: c.text),
                    ),
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ax.typo.mono.copyWith(color: c.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (_hover) ...[
                AxIconButton(icon: Icons.link_rounded, tooltip: 'Copy link', onPressed: _copyLink),
                if (widget.onOpenNewTab != null)
                  AxIconButton(icon: Icons.open_in_new_rounded, tooltip: 'Open in new tab', onPressed: widget.onOpenNewTab),
              ],
              AxIconButton(icon: Icons.delete_outline, tooltip: widget.deleteTooltip, onPressed: widget.onDelete),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListFrame extends StatelessWidget {
  const _ListFrame({
    required this.title,
    required this.filterLabel,
    required this.onBack,
    required this.controller,
    required this.onFilter,
    required this.body,
    this.action,
  });

  final String title;
  final String filterLabel;
  final VoidCallback onBack;
  final TextEditingController controller;
  final ValueChanged<String> onFilter;
  final Widget body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            AxIconButton(icon: Icons.arrow_back, tooltip: 'Back to the page', onPressed: onBack),
            SizedBox(width: ax.space.sm),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: ax.typo.title.copyWith(color: c.text)),
              ),
            ),
            ?action,
          ],
        ),
        SizedBox(height: ax.space.sm),
        Container(
          decoration: BoxDecoration(
            color: c.glassStrong,
            borderRadius: BorderRadius.circular(ax.radii.pill),
            border: Border.all(color: c.glassBorder),
          ),
          padding: EdgeInsets.symmetric(horizontal: ax.space.md),
          child: Row(
            children: [
              Icon(Icons.search, size: 18, color: c.textMuted),
              SizedBox(width: ax.space.sm),
              Expanded(
                child: TextField(
                  controller: controller,
                  onChanged: onFilter,
                  style: ax.typo.body.copyWith(color: c.text),
                  decoration: InputDecoration(
                    hintText: filterLabel,
                    hintStyle: ax.typo.body.copyWith(color: c.textSubtle),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: ax.space.sm),
                  ),
                ),
              ),
              if (controller.text.isNotEmpty)
                AxIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Clear filter',
                  onPressed: () {
                    controller.clear();
                    onFilter('');
                  },
                ),
            ],
          ),
        ),
        SizedBox(height: ax.space.sm),
        Expanded(
          child: AxCard(padding: EdgeInsets.zero, child: body),
        ),
      ],
    );
  }
}

Widget _emptyBody(String title, String message) => BrowserEmptyList(title: title, message: message);

class BrowserEmptyList extends StatelessWidget {
  const BrowserEmptyList({super.key, required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(ax.space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: ax.typo.title.copyWith(color: c.text),
            ),
            SizedBox(height: ax.space.xs),
            Text(
              message,
              textAlign: TextAlign.center,
              style: ax.typo.body.copyWith(color: c.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-screen history inside the browser: grouped by day, filterable,
/// per-row delete, and Clear history behind a confirm.
class BrowserHistoryPage extends StatefulWidget {
  const BrowserHistoryPage({super.key, required this.service, required this.onBack, required this.onOpen, this.onOpenNewTab, this.now});

  final BrowserService service;
  final VoidCallback onBack;
  final ValueChanged<Uri> onOpen;
  final ValueChanged<Uri>? onOpenNewTab;

  /// The current time; a test seam.
  final DateTime Function()? now;

  @override
  State<BrowserHistoryPage> createState() => _BrowserHistoryPageState();
}

class _BrowserHistoryPageState extends State<BrowserHistoryPage> {
  final _filter = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _clear() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Clear history?',
      message: "This removes every page Archangel OS remembers you visiting on this device. It can't be undone.",
      confirmLabel: 'Clear history',
      danger: true,
    );
    if (ok) widget.service.clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return LayoutBuilder(
      builder: (context, box) => ListenableBuilder(
        listenable: widget.service,
        builder: (context, _) {
          final narrow = box.maxWidth < 520;
          final q = _q.trim().toLowerCase();
          final all = widget.service.history;
          final shown = [
            for (final v in all)
              if (q.isEmpty || v.title.toLowerCase().contains(q) || v.url.toLowerCase().contains(q)) v,
          ];
          final now = (widget.now ?? DateTime.now)();
          final rows = <Widget>[];
          String? lastDay;
          for (final v in shown) {
            final at = v.visitedAt.toLocal();
            final day = browserDayLabel(at, now);
            if (day != lastDay) {
              lastDay = day;
              rows.add(
                Padding(
                  padding: EdgeInsets.fromLTRB(ax.space.lg, ax.space.md, ax.space.lg, ax.space.xs),
                  child: Semantics(
                    header: true,
                    child: Text(day, style: ax.typo.label.copyWith(color: c.textMuted)),
                  ),
                ),
              );
            }
            rows.add(
              _ListRow(
                key: ValueKey('history-${v.id}'),
                title: v.title,
                subtitle: '${v.host} · ${browserTimeLabel(at)}',
                url: v.url,
                host: v.host,
                deleteTooltip: 'Delete from history',
                onOpen: () => widget.onOpen(Uri.parse(v.url)),
                onDelete: () => widget.service.deleteVisit(v.id),
                onOpenNewTab: widget.onOpenNewTab == null ? null : () => widget.onOpenNewTab!(Uri.parse(v.url)),
              ),
            );
          }
          final Widget body = all.isEmpty
              ? _emptyBody('No history yet', 'Pages you visit will show up here.')
              : shown.isEmpty
              ? _emptyBody('Nothing matches "${_q.trim()}"', 'Try a shorter word.')
              : ListView(children: rows);
          return _ListFrame(
            title: 'History',
            filterLabel: 'Filter history',
            onBack: widget.onBack,
            controller: _filter,
            onFilter: (v) => setState(() => _q = v),
            body: body,
            action: narrow
                ? AxIconButton(icon: Icons.delete_sweep_outlined, tooltip: 'Clear history', onPressed: all.isEmpty ? null : _clear)
                : AxButton.secondary(label: 'Clear history', icon: Icons.delete_sweep_outlined, onPressed: all.isEmpty ? null : _clear),
          );
        },
      ),
    );
  }
}

/// Full-screen bookmarks: a plain list with a filter and delete.
class BrowserBookmarksPage extends StatefulWidget {
  const BrowserBookmarksPage({super.key, required this.service, required this.onBack, required this.onOpen, this.onOpenNewTab});

  final BrowserService service;
  final VoidCallback onBack;
  final ValueChanged<Uri> onOpen;
  final ValueChanged<Uri>? onOpenNewTab;

  @override
  State<BrowserBookmarksPage> createState() => _BrowserBookmarksPageState();
}

class _BrowserBookmarksPageState extends State<BrowserBookmarksPage> {
  final _filter = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, _) {
        final q = _q.trim().toLowerCase();
        final all = widget.service.bookmarks;
        final shown = [
          for (final b in all)
            if (q.isEmpty || b.title.toLowerCase().contains(q) || b.url.toLowerCase().contains(q)) b,
        ];
        final Widget body = all.isEmpty
            ? _emptyBody('No bookmarks yet', 'Tap the star next to the address to keep a page here.')
            : shown.isEmpty
            ? _emptyBody('Nothing matches "${_q.trim()}"', 'Try a shorter word.')
            : ListView(
                children: [
                  for (final b in shown)
                    _ListRow(
                      key: ValueKey('bookmark-${b.id}'),
                      title: b.title,
                      subtitle: b.host,
                      url: b.url,
                      host: b.host,
                      deleteTooltip: 'Delete bookmark',
                      onOpen: () => widget.onOpen(Uri.parse(b.url)),
                      onDelete: () => widget.service.deleteBookmarkById(b.id),
                      onOpenNewTab: widget.onOpenNewTab == null ? null : () => widget.onOpenNewTab!(Uri.parse(b.url)),
                    ),
                ],
              );
        return _ListFrame(
          title: 'Bookmarks',
          filterLabel: 'Filter bookmarks',
          onBack: widget.onBack,
          controller: _filter,
          onFilter: (v) => setState(() => _q = v),
          body: body,
        );
      },
    );
  }
}
