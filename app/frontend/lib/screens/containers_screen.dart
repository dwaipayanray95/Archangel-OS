import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../models/container_model.dart';
import '../services/archangeld_connection.dart';
import '../services/containers_service.dart';
import '../ui/screens/apps/app_actions.dart';
import '../ui/screens/apps/app_specs.dart' show publishedPorts;
import '../ui/screens/apps/log_view.dart';
import '../ui/screens/apps/run_app_page.dart';
import '../ui/ui.dart';

/// Apps: the Docker containers on the server, in plain words.
class ContainersScreen extends StatefulWidget {
  const ContainersScreen({super.key});

  @override
  State<ContainersScreen> createState() => _ContainersScreenState();
}

class _ContainersScreenState extends State<ContainersScreen> {
  String? _selectedId;
  ContainersService? _svc;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _svc = context.read<ContainersService>();
      _svc!.init(context.read<ArchangeldConnection>());
    });
  }

  @override
  void dispose() {
    if (_selectedId != null) _svc?.stopLogStream();
    super.dispose();
  }

  void _openDetail(DockerContainerItem c) {
    final svc = context.read<ContainersService>();
    _svc = svc;
    setState(() => _selectedId = c.id);
    svc.startLogStream(c.id.isNotEmpty ? c.id : c.name);
  }

  void _closeDetail() {
    setState(() => _selectedId = null);
    _svc?.stopLogStream();
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<ContainersService>();
    final host = context.watch<ArchangeldConnection>().host;
    final overview = svc.overview;
    final containers = overview?.containers ?? const <DockerContainerItem>[];
    final running = overview?.runningCount ?? containers.where((c) => c.running).length;
    final stopped = overview?.stoppedCount ?? (containers.length - running);
    final dockerUp = overview?.dockerAvailable ?? true;
    final connected = overview != null && dockerUp && overview.engineVersion != 'disconnected';

    DockerContainerItem? selectedApp;
    if (_selectedId != null) {
      for (final item in containers) {
        if (item.id == _selectedId) {
          selectedApp = item;
          break;
        }
      }
    }

    final Widget body;
    if (overview == null) {
      body = LoadingState(message: 'Loading your apps...', onRetry: () => svc.fetchContainers());
    } else if (overview.engineVersion == 'disconnected') {
      body = ErrorState(
        title: 'Not connected to your server',
        message: 'Turn on the secure connection to see and manage your apps.',
        onRetry: () => svc.fetchContainers(),
      );
    } else if (!dockerUp) {
      body = svc.error != null && overview.engineVersion == 'unreachable'
          ? ErrorState(title: 'Could not reach your server', message: svc.error!, onRetry: () => svc.fetchContainers())
          : EmptyState(
              icon: Icons.sailing_outlined,
              title: 'Docker isn’t running',
              message:
                  'Apps run on Docker, which is switched off on this server right now. '
                  'You can start it in Services.',
              actionLabel: 'Go to Services',
              onAction: () => context.read<AppState>().go(AxSection.services),
            );
    } else if (containers.isEmpty) {
      body = EmptyState(
        icon: Icons.apps_rounded,
        title: 'No apps yet',
        message: 'Run your first app, for example a website, a notes tool or a password manager.',
        actionLabel: 'Run an app',
        onAction: () => RunAppPage.open(context, svc),
      );
    } else if (selectedApp != null) {
      body = _IntegratedAppInspector(
        app: selectedApp,
        index: containers.indexOf(selectedApp),
        host: host,
        service: svc,
        onClose: _closeDetail,
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (svc.error != null)
            Padding(
              padding: EdgeInsets.only(bottom: context.ax.space.lg),
              child: _Banner(message: 'Could not refresh: ${svc.error}'),
            ),
          _AppList(apps: containers, overview: overview, host: host, service: svc, onOpen: _openDetail),
        ],
      );
    }

    final scrollBody = connected && containers.isNotEmpty && selectedApp == null;
    return AxPage(
      title: 'Apps',
      subtitle: connected ? appCountsSummary(running, stopped) : null,
      scrollable: scrollBody,
      actions: [
        if (connected) ...[
          AxIconButton(icon: Icons.refresh_rounded, tooltip: 'Refresh apps', onPressed: () => svc.fetchContainers()),
          AxButton(label: 'Run an app', icon: Icons.add_rounded, onPressed: () => RunAppPage.open(context, svc)),
        ],
      ],
      child: body,
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Container(
      padding: EdgeInsets.all(ax.space.md),
      decoration: BoxDecoration(
        color: c.warningWash,
        borderRadius: BorderRadius.circular(ax.radii.md),
        border: Border.all(color: c.warning),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: c.warning),
          SizedBox(width: ax.space.sm),
          Expanded(
            child: Text(message, style: ax.typo.body.copyWith(color: c.text)),
          ),
        ],
      ),
    );
  }
}

/// Which apps the list shows.
enum _Filter { all, running, stopped }

/// Wide-screen layout mode.
enum _AppsViewMode { grid, list }

String _formatTotalMemory(int totalMb) {
  if (totalMb <= 0) return '0 MB';
  if (totalMb >= 1024) return '${(totalMb / 1024).toStringAsFixed(1)} GB';
  return '$totalMb MB';
}

/// Summary KPI strip + filterable grid/list of Server Apps.
class _AppList extends StatefulWidget {
  const _AppList({required this.apps, required this.overview, required this.host, required this.service, required this.onOpen});

  final List<DockerContainerItem> apps;
  final DockerOverviewModel overview;
  final String? host;
  final ContainersService service;
  final void Function(DockerContainerItem) onOpen;

  @override
  State<_AppList> createState() => _AppListState();
}

class _AppListState extends State<_AppList> {
  _Filter _filter = _Filter.all;
  _AppsViewMode _viewMode = _AppsViewMode.grid;
  final _searchCtrl = TextEditingController();
  bool _searchOpen = false;
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final running = widget.apps.where((a) => a.running).length;
    final stopped = widget.apps.length - running;
    final totalCpu = widget.apps.where((a) => a.running).fold<double>(0, (s, a) => s + a.cpu);
    final totalMemMb = widget.apps.where((a) => a.running).fold<int>(0, (s, a) => s + a.memMb);

    final q = _query.trim().toLowerCase();
    final shown = widget.apps.where((a) {
      final matchesStatus = switch (_filter) {
        _Filter.all => true,
        _Filter.running => a.running,
        _Filter.stopped => !a.running,
      };
      if (!matchesStatus) return false;
      if (q.isEmpty) return true;
      return a.name.toLowerCase().contains(q) ||
          a.image.toLowerCase().contains(q) ||
          a.ports.toLowerCase().contains(q) ||
          a.stack.toLowerCase().contains(q);
    }).toList();

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _OverviewStrip(
              running: running,
              total: widget.apps.length,
              totalCpu: totalCpu,
              totalMemory: _formatTotalMemory(totalMemMb),
              engineVersion: widget.overview.engineVersion,
              imagesSize: widget.overview.totalImagesSize,
              wide: wide,
            ),
            SizedBox(height: ax.space.md),
            _AppToolbar(
              wide: wide,
              total: widget.apps.length,
              running: running,
              stopped: stopped,
              filter: _filter,
              viewMode: _viewMode,
              searchOpen: _searchOpen,
              searchController: _searchCtrl,
              query: _query,
              onFilterChanged: (f) => setState(() => _filter = f),
              onViewModeChanged: (m) => setState(() => _viewMode = m),
              onToggleSearch: () => setState(() {
                _searchOpen = !_searchOpen;
                if (!_searchOpen) {
                  _searchCtrl.clear();
                  _query = '';
                }
              }),
              onSearchChanged: (v) => setState(() => _query = v),
              onClearSearch: () {
                _searchCtrl.clear();
                setState(() {
                  _query = '';
                  _searchOpen = false;
                });
              },
            ),
            SizedBox(height: ax.space.md),
            if (shown.isEmpty)
              AxCard(
                child: Row(
                  children: [
                    Icon(Icons.search_off_rounded, color: c.textMuted),
                    SizedBox(width: ax.space.md),
                    Expanded(
                      child: Text(
                        q.isNotEmpty ? 'No apps match "$_query".' : 'No apps here.',
                        style: ax.typo.body.copyWith(color: c.textMuted),
                      ),
                    ),
                    if (q.isNotEmpty || _filter != _Filter.all)
                      AxButton.ghost(
                        label: 'Reset',
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {
                            _query = '';
                            _filter = _Filter.all;
                          });
                        },
                      ),
                  ],
                ),
              )
            else if (!wide)
              AxCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (i, a) in shown.indexed) ...[
                      if (i > 0) Divider(height: 1, color: c.border),
                      _NarrowRow(
                        app: a,
                        index: widget.apps.indexOf(a),
                        host: widget.host,
                        service: widget.service,
                        onOpen: () => widget.onOpen(a),
                      ),
                    ],
                  ],
                ),
              )
            else if (_viewMode == _AppsViewMode.grid)
              _AppGrid(
                apps: shown,
                allApps: widget.apps,
                maxWidth: box.maxWidth,
                host: widget.host,
                service: widget.service,
                onOpen: widget.onOpen,
              )
            else
              AxCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    const _WideTableHeader(),
                    Divider(height: 1, color: c.border),
                    for (final (i, a) in shown.indexed) ...[
                      if (i > 0) Divider(height: 1, color: c.border),
                      _WideRow(
                        app: a,
                        index: widget.apps.indexOf(a),
                        host: widget.host,
                        service: widget.service,
                        onOpen: () => widget.onOpen(a),
                      ),
                    ],
                  ],
                ),
              ),
            SizedBox(height: ax.space.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline_rounded, size: 16, color: c.textMuted),
                SizedBox(width: ax.space.sm),
                Expanded(
                  child: Text(
                    'Private apps open only on your own devices, through the private connection. Public ones can be reached by anyone with the address.',
                    style: ax.typo.caption.copyWith(color: c.textMuted, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _OverviewStrip extends StatelessWidget {
  const _OverviewStrip({
    required this.running,
    required this.total,
    required this.totalCpu,
    required this.totalMemory,
    required this.engineVersion,
    required this.imagesSize,
    required this.wide,
  });

  final int running;
  final int total;
  final double totalCpu;
  final String totalMemory;
  final String engineVersion;
  final String imagesSize;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final tiles = [
      _KpiTile(
        icon: Icons.play_circle_outline_rounded,
        iconColor: running > 0 ? c.success : c.textMuted,
        label: 'Active',
        value: '$running / $total',
      ),
      _KpiTile(icon: Icons.speed_rounded, iconColor: c.info, label: 'CPU Load', value: '${totalCpu.toStringAsFixed(1)}%'),
      _KpiTile(icon: Icons.memory_rounded, iconColor: c.accent, label: 'Memory', value: totalMemory),
      _KpiTile(
        icon: Icons.layers_outlined,
        iconColor: c.textMuted,
        label: 'Engine · Images',
        value: '${engineVersion == 'offline' ? 'Docker' : 'v$engineVersion'} · $imagesSize',
      ),
    ];

    if (wide) {
      return Row(
        children: [
          for (final (i, t) in tiles.indexed) ...[if (i > 0) SizedBox(width: ax.space.sm), Expanded(child: t)],
        ],
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (i, t) in tiles.indexed) ...[if (i > 0) SizedBox(width: ax.space.sm), SizedBox(width: 148, child: t)],
        ],
      ),
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({required this.icon, required this.iconColor, required this.label, required this.value});

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.sm + 2),
      decoration: BoxDecoration(
        color: c.glass,
        borderRadius: BorderRadius.circular(ax.radii.md),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: iconColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(ax.radii.sm)),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          SizedBox(width: ax.space.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: ax.typo.caption.copyWith(color: c.textMuted, fontSize: 11.5),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  value,
                  style: ax.typo.label.copyWith(color: c.text, fontSize: 13.5),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AppToolbar extends StatelessWidget {
  const _AppToolbar({
    required this.wide,
    required this.total,
    required this.running,
    required this.stopped,
    required this.filter,
    required this.viewMode,
    required this.searchOpen,
    required this.searchController,
    required this.query,
    required this.onFilterChanged,
    required this.onViewModeChanged,
    required this.onToggleSearch,
    required this.onSearchChanged,
    required this.onClearSearch,
  });

  final bool wide;
  final int total;
  final int running;
  final int stopped;
  final _Filter filter;
  final _AppsViewMode viewMode;
  final bool searchOpen;
  final TextEditingController searchController;
  final String query;
  final ValueChanged<_Filter> onFilterChanged;
  final ValueChanged<_AppsViewMode> onViewModeChanged;
  final VoidCallback onToggleSearch;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;

    final chips = Wrap(
      spacing: ax.space.sm,
      runSpacing: ax.space.sm,
      children: [
        _FilterChip(label: 'All · $total', selected: filter == _Filter.all, onTap: () => onFilterChanged(_Filter.all)),
        _FilterChip(label: 'Running · $running', selected: filter == _Filter.running, onTap: () => onFilterChanged(_Filter.running)),
        _FilterChip(label: 'Stopped · $stopped', selected: filter == _Filter.stopped, onTap: () => onFilterChanged(_Filter.stopped)),
      ],
    );

    final searchBox = SizedBox(
      height: 38,
      child: TextField(
        key: const ValueKey('apps-search'),
        controller: searchController,
        onChanged: onSearchChanged,
        style: ax.typo.body.copyWith(color: c.text, fontSize: 13.5),
        decoration: InputDecoration(
          hintText: 'Filter by name, image, or port...',
          hintStyle: ax.typo.caption.copyWith(color: c.textSubtle, fontSize: 13),
          prefixIcon: Icon(Icons.search_rounded, size: 18, color: c.textMuted),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  icon: Icon(Icons.close_rounded, size: 16, color: c.textMuted),
                  tooltip: 'Clear filter',
                  onPressed: onClearSearch,
                ),
          filled: true,
          fillColor: c.glass,
          contentPadding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: 0),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(ax.radii.pill),
            borderSide: BorderSide(color: c.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(ax.radii.pill),
            borderSide: BorderSide(color: c.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(ax.radii.pill),
            borderSide: BorderSide(color: c.accent),
          ),
        ),
      ),
    );

    final viewToggle = Container(
      decoration: BoxDecoration(
        color: c.glass,
        borderRadius: BorderRadius.circular(ax.radii.md),
        border: Border.all(color: c.border),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ViewToggleBtn(
            key: const ValueKey('apps-view-grid'),
            icon: Icons.grid_view_rounded,
            tooltip: 'Card view',
            selected: viewMode == _AppsViewMode.grid,
            onTap: () => onViewModeChanged(_AppsViewMode.grid),
          ),
          _ViewToggleBtn(
            key: const ValueKey('apps-view-list'),
            icon: Icons.view_list_rounded,
            tooltip: 'List view',
            selected: viewMode == _AppsViewMode.list,
            onTap: () => onViewModeChanged(_AppsViewMode.list),
          ),
        ],
      ),
    );

    final searchToggle = AxIconButton(
      key: const ValueKey('apps-search-toggle'),
      icon: searchOpen ? Icons.search_off_rounded : Icons.search_rounded,
      tooltip: searchOpen ? 'Close filter' : 'Filter apps',
      onPressed: onToggleSearch,
    );

    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: chips),
              searchToggle,
            ],
          ),
          if (searchOpen) ...[SizedBox(height: ax.space.sm), searchBox],
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: chips),
        if (searchOpen) ...[SizedBox(width: ax.space.md), SizedBox(width: 240, child: searchBox)] else searchToggle,
        SizedBox(width: ax.space.sm),
        viewToggle,
      ],
    );
  }
}

class _ViewToggleBtn extends StatelessWidget {
  const _ViewToggleBtn({super.key, required this.icon, required this.tooltip, required this.selected, required this.onTap});
  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ax.radii.sm),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: selected ? c.accentWash : Colors.transparent, borderRadius: BorderRadius.circular(ax.radii.sm)),
          child: Icon(icon, size: 17, color: selected ? c.accent : c.textMuted),
        ),
      ),
    );
  }
}

class _AppGrid extends StatelessWidget {
  const _AppGrid({
    required this.apps,
    required this.allApps,
    required this.maxWidth,
    required this.host,
    required this.service,
    required this.onOpen,
  });

  final List<DockerContainerItem> apps;
  final List<DockerContainerItem> allApps;
  final double maxWidth;
  final String? host;
  final ContainersService service;
  final void Function(DockerContainerItem) onOpen;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final cols = maxWidth >= 1120 ? 3 : 2;
    final gap = ax.space.md;
    final cardWidth = (maxWidth - gap * (cols - 1)) / cols;
    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final app in apps)
          SizedBox(
            width: cardWidth,
            child: _AppGridCard(app: app, index: allApps.indexOf(app), host: host, service: service, onOpen: () => onOpen(app)),
          ),
      ],
    );
  }
}

class _AppGridCard extends StatefulWidget {
  const _AppGridCard({required this.app, required this.index, required this.host, required this.service, required this.onOpen});

  final DockerContainerItem app;
  final int index;
  final String? host;
  final ContainersService service;
  final VoidCallback onOpen;

  @override
  State<_AppGridCard> createState() => _AppGridCardState();
}

class _AppGridCardState extends State<_AppGridCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final app = widget.app;
    final open = appUriFor(app, widget.host);
    final hasStack = app.stack.isNotEmpty && app.stack != 'standalone' && app.stack != app.name;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: _hovered ? c.surfaceHigh : c.glass,
          borderRadius: BorderRadius.circular(ax.radii.lg),
          border: Border.all(color: _hovered ? c.outline : c.border),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(ax.radii.lg),
          child: InkWell(
            onTap: widget.onOpen,
            borderRadius: BorderRadius.circular(ax.radii.lg),
            child: Padding(
              padding: EdgeInsets.all(ax.space.md + 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppTile(label: app.name, index: widget.index, size: 42),
                      SizedBox(width: ax.space.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              app.name,
                              style: ax.typo.label.copyWith(color: c.text, fontSize: 15),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              app.image,
                              style: ax.typo.mono.copyWith(color: c.textMuted, fontSize: 11.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      SizedBox(width: ax.space.sm),
                      appStatusBadge(app),
                    ],
                  ),
                  SizedBox(height: ax.space.md),
                  Wrap(
                    spacing: ax.space.xs + 2,
                    runSpacing: ax.space.xs + 2,
                    children: [
                      _MetricPill(icon: Icons.lan_outlined, text: _portText(app)),
                      _MetricPill(icon: Icons.speed_rounded, text: 'CPU ${appCpuText(app)}'),
                      _MetricPill(icon: Icons.memory_rounded, text: appMemoryText(app)),
                      if (app.running && app.uptime.isNotEmpty && app.uptime != '—')
                        _MetricPill(icon: Icons.schedule_rounded, text: app.uptime),
                      if (hasStack) _MetricPill(icon: Icons.workspaces_outlined, text: app.stack),
                    ],
                  ),
                  SizedBox(height: ax.space.md),
                  Divider(height: 1, color: c.border),
                  SizedBox(height: ax.space.sm),
                  Row(
                    children: [
                      if (open != null) ...[
                        AxButton(label: 'Open', icon: Icons.open_in_new_rounded, onPressed: () => openAppInBrowser(context, open)),
                        SizedBox(width: ax.space.xs),
                      ],
                      AxIconButton(
                        icon: app.running ? Icons.stop_rounded : Icons.play_arrow_rounded,
                        tooltip: app.running ? 'Stop ${app.name}' : 'Start ${app.name}',
                        onPressed: () => runAppAction(context, widget.service, app, app.running ? 'stop' : 'start'),
                      ),
                      AxIconButton(
                        icon: Icons.restart_alt_rounded,
                        tooltip: 'Restart ${app.name}',
                        onPressed: () => runAppAction(context, widget.service, app, 'restart'),
                      ),
                      AxIconButton(icon: Icons.notes_rounded, tooltip: 'Logs for ${app.name}', onPressed: widget.onOpen),
                      const Spacer(),
                      AxIconButton(
                        icon: Icons.delete_outline_rounded,
                        tooltip: 'Remove ${app.name}',
                        color: c.danger,
                        onPressed: () => removeApp(context, widget.service, app),
                      ),
                    ],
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

class _MetricPill extends StatelessWidget {
  const _MetricPill({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: ax.space.sm, vertical: 4),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        borderRadius: BorderRadius.circular(ax.radii.sm),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: c.textMuted),
          const SizedBox(width: 5),
          Text(text, style: ax.typo.mono.copyWith(color: c.textMuted, fontSize: 11.5)),
        ],
      ),
    );
  }
}

class _WideTableHeader extends StatelessWidget {
  const _WideTableHeader();

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final style = ax.typo.caption.copyWith(color: ax.colors.textSubtle, fontWeight: FontWeight.w700, letterSpacing: 0.6, fontSize: 11);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: ax.space.lg, vertical: ax.space.sm + 2),
      child: Row(
        children: [
          const SizedBox(width: 38),
          SizedBox(width: ax.space.md),
          Expanded(flex: 4, child: Text('APP', style: style)),
          SizedBox(width: 130, child: Text('STATUS', style: style)),
          SizedBox(width: 110, child: Text('PORTS', style: style)),
          SizedBox(width: 70, child: Text('CPU', style: style)),
          SizedBox(width: 90, child: Text('MEMORY', style: style)),
          SizedBox(width: 80, child: Text('UPTIME', style: style)),
          const SizedBox(
            width: 210,
            child: Align(alignment: Alignment.centerRight, child: Text('ACTIONS')),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Show $label',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? c.accentWash : c.glass,
        shape: StadiumBorder(side: BorderSide(color: selected ? c.accent : c.border)),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: ax.space.md + 2),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  style: ax.typo.caption.copyWith(color: selected ? c.accent : c.text, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _portText(DockerContainerItem a) {
  final ports = publishedPorts(a.ports);
  if (ports.isEmpty) return 'No port';
  return ports.length == 1 ? 'Port ${ports.first}' : 'Ports ${ports.join(', ')}';
}

class _NarrowRow extends StatelessWidget {
  const _NarrowRow({required this.app, required this.index, required this.host, required this.service, required this.onOpen});

  final DockerContainerItem app;
  final int index;
  final String? host;
  final ContainersService service;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final open = appUriFor(app, host);
    return Semantics(
      container: true,
      label: 'App ${app.name}',
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: EdgeInsets.all(ax.space.md + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppTile(label: app.name, index: index, size: 40),
                  SizedBox(width: ax.space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          app.name,
                          style: ax.typo.label.copyWith(color: c.text),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          app.image,
                          style: ax.typo.caption.copyWith(color: c.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: ax.space.sm),
                  appStatusBadge(app),
                ],
              ),
              SizedBox(height: ax.space.sm),
              Padding(
                padding: const EdgeInsets.only(left: 52),
                child: Wrap(
                  spacing: ax.space.sm,
                  runSpacing: ax.space.xs,
                  children: [
                    _MetricPill(icon: Icons.lan_outlined, text: _portText(app)),
                    _MetricPill(icon: Icons.speed_rounded, text: 'CPU ${appCpuText(app)}'),
                    _MetricPill(icon: Icons.memory_rounded, text: appMemoryText(app)),
                  ],
                ),
              ),
              SizedBox(height: ax.space.md),
              Wrap(
                spacing: ax.space.xs,
                runSpacing: ax.space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (open != null)
                    AxButton(label: 'Open', icon: Icons.open_in_new_rounded, onPressed: () => openAppInBrowser(context, open)),
                  if (app.running)
                    AxButton.secondary(
                      label: 'Stop',
                      icon: Icons.stop_rounded,
                      onPressed: () => runAppAction(context, service, app, 'stop'),
                    )
                  else
                    AxButton.secondary(
                      label: 'Start',
                      icon: Icons.play_arrow_rounded,
                      onPressed: () => runAppAction(context, service, app, 'start'),
                    ),
                  AxIconButton(
                    icon: Icons.restart_alt_rounded,
                    tooltip: 'Restart ${app.name}',
                    onPressed: () => runAppAction(context, service, app, 'restart'),
                  ),
                  AxIconButton(icon: Icons.notes_rounded, tooltip: 'Logs for ${app.name}', onPressed: onOpen),
                  AxButton.ghost(label: 'Remove', icon: Icons.delete_outline_rounded, onPressed: () => removeApp(context, service, app)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WideRow extends StatelessWidget {
  const _WideRow({required this.app, required this.index, required this.host, required this.service, required this.onOpen});

  final DockerContainerItem app;
  final int index;
  final String? host;
  final ContainersService service;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final open = appUriFor(app, host);
    final mono = ax.typo.mono.copyWith(color: c.textMuted, fontSize: 12.5);
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: ax.space.lg, vertical: ax.space.md),
        child: Row(
          children: [
            AppTile(label: app.name, index: index, size: 38),
            SizedBox(width: ax.space.md),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app.name,
                    style: ax.typo.label.copyWith(color: c.text),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    app.image,
                    style: ax.typo.caption.copyWith(color: c.textMuted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 130,
              child: Align(alignment: Alignment.centerLeft, child: appStatusBadge(app)),
            ),
            SizedBox(
              width: 110,
              child: Text(_portText(app), style: mono, overflow: TextOverflow.ellipsis),
            ),
            SizedBox(width: 70, child: Text(appCpuText(app), style: mono)),
            SizedBox(
              width: 90,
              child: Text(appMemoryText(app), style: mono, overflow: TextOverflow.ellipsis),
            ),
            SizedBox(
              width: 80,
              child: Text(app.running ? app.uptime : '—', style: mono, overflow: TextOverflow.ellipsis),
            ),
            SizedBox(
              width: 210,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (open != null) AxButton.ghost(label: 'Open', onPressed: () => openAppInBrowser(context, open)),
                  AxIconButton(
                    icon: app.running ? Icons.stop_rounded : Icons.play_arrow_rounded,
                    tooltip: app.running ? 'Stop ${app.name}' : 'Start ${app.name}',
                    onPressed: () => runAppAction(context, service, app, app.running ? 'stop' : 'start'),
                  ),
                  AxIconButton(
                    icon: Icons.restart_alt_rounded,
                    tooltip: 'Restart ${app.name}',
                    onPressed: () => runAppAction(context, service, app, 'restart'),
                  ),
                  AxIconButton(icon: Icons.notes_rounded, tooltip: 'Logs for ${app.name}', onPressed: onOpen),
                  AxIconButton(
                    icon: Icons.delete_outline_rounded,
                    tooltip: 'Remove ${app.name}',
                    color: c.danger,
                    onPressed: () => removeApp(context, service, app),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Integrated inspector + live log panel that fills the Apps view when an app is selected.
class _IntegratedAppInspector extends StatelessWidget {
  const _IntegratedAppInspector({required this.app, required this.index, required this.host, required this.service, required this.onClose});

  final DockerContainerItem app;
  final int index;
  final String? host;
  final ContainersService service;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final open = appUriFor(app, host);
    final shortId = app.cid.isNotEmpty ? app.cid : (app.id.length > 12 ? app.id.substring(0, 12) : app.id);
    final hasStack = app.stack.isNotEmpty && app.stack != 'standalone' && app.stack != app.name;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: AxButton.ghost(
            key: const ValueKey('app-inspector-close'),
            label: 'Back to apps',
            icon: Icons.arrow_back_rounded,
            onPressed: onClose,
          ),
        ),
        SizedBox(height: ax.space.sm),
        AxCard(
          key: const ValueKey('app-integrated-inspector'),
          padding: EdgeInsets.all(ax.space.md + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppTile(label: app.name, index: index, size: 38),
                  SizedBox(width: ax.space.sm + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          app.name,
                          style: ax.typo.title.copyWith(color: c.text),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          app.image,
                          style: ax.typo.mono.copyWith(color: c.textMuted, fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (hasStack) ...[
                    SizedBox(width: ax.space.sm),
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: ax.space.sm, vertical: 4),
                      decoration: BoxDecoration(color: c.infoWash, borderRadius: BorderRadius.circular(ax.radii.sm)),
                      child: Text(
                        app.stack,
                        style: ax.typo.caption.copyWith(color: c.info, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                  SizedBox(width: ax.space.sm),
                  appStatusBadge(app),
                ],
              ),
              SizedBox(height: ax.space.md),
              Wrap(
                spacing: ax.space.sm,
                runSpacing: ax.space.sm,
                children: [
                  _MetricPill(icon: Icons.speed_rounded, text: 'CPU ${appCpuText(app)}'),
                  _MetricPill(icon: Icons.memory_rounded, text: appMemoryText(app)),
                  _MetricPill(icon: Icons.lan_outlined, text: _portText(app)),
                  _MetricPill(icon: Icons.schedule_rounded, text: app.running ? app.uptime : 'Stopped'),
                  _MetricPill(icon: Icons.fingerprint_rounded, text: shortId),
                ],
              ),
              SizedBox(height: ax.space.md),
              Divider(height: 1, color: c.border),
              SizedBox(height: ax.space.sm + 2),
              Wrap(
                spacing: ax.space.sm,
                runSpacing: ax.space.xs,
                children: [
                  if (open != null)
                    AxButton(label: 'Open', icon: Icons.open_in_new_rounded, onPressed: () => openAppInBrowser(context, open)),
                  if (app.running)
                    AxButton.secondary(
                      label: 'Stop',
                      icon: Icons.stop_rounded,
                      onPressed: () => runAppAction(context, service, app, 'stop'),
                    )
                  else
                    AxButton(label: 'Start', icon: Icons.play_arrow_rounded, onPressed: () => runAppAction(context, service, app, 'start')),
                  AxButton.secondary(
                    label: 'Restart',
                    icon: Icons.restart_alt_rounded,
                    onPressed: () => runAppAction(context, service, app, 'restart'),
                  ),
                  if (app.running)
                    AxButton.secondary(
                      label: 'Open a shell inside',
                      icon: Icons.terminal_rounded,
                      onPressed: () {
                        service.stopLogStream();
                        context.read<AppState>().openTerminalWithCommand('docker exec -it ${app.name} sh');
                      },
                    ),
                  AxButton.danger(
                    label: 'Remove',
                    icon: Icons.delete_outline_rounded,
                    onPressed: () async {
                      final removed = await removeApp(context, service, app);
                      if (removed) onClose();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: ax.space.md),
        Expanded(child: AppLogView(logs: service.liveLogs)),
      ],
    );
  }
}
