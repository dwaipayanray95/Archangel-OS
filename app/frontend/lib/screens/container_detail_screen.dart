import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../models/container_model.dart';
import '../services/archangeld_connection.dart';
import '../services/containers_service.dart';
import '../ui/screens/apps/app_actions.dart';
import '../ui/screens/apps/log_view.dart';
import '../ui/screens/apps/run_app_page.dart' show AppTile;
import '../ui/ui.dart';

/// One app: status, details, actions and its live logs. A pushed page with a
/// real back button.
class ContainerDetailScreen extends StatefulWidget {
  final DockerContainerItem container;
  const ContainerDetailScreen({super.key, required this.container});

  @override
  State<ContainerDetailScreen> createState() => _ContainerDetailScreenState();
}

class _ContainerDetailScreenState extends State<ContainerDetailScreen> {
  late DockerContainerItem _container;
  bool _busy = false;
  ContainersService? _svc;

  @override
  void initState() {
    super.initState();
    _container = widget.container;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _svc = context.read<ContainersService>();
      _svc!.startLogStream(_container.id.isNotEmpty ? _container.id : _container.name);
    });
  }

  @override
  void dispose() {
    // Saved at start time: context is unsafe to use while unmounting, and the
    // stream must stop however the page is left (back button, gesture, pop).
    _svc?.stopLogStream();
    super.dispose();
  }

  DockerContainerItem _current(ContainersService svc) {
    final list = svc.overview?.containers ?? const <DockerContainerItem>[];
    for (final item in list) {
      if (item.id == _container.id) return item;
    }
    return _container;
  }

  Future<void> _act(ContainersService svc, DockerContainerItem c, String action) async {
    setState(() => _busy = true);
    await runAppAction(context, svc, c, action);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _remove(ContainersService svc, DockerContainerItem c) async {
    final removed = await removeApp(context, svc, c);
    if (removed && mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<ContainersService>();
    final host = context.watch<ArchangeldConnection>().host;
    final ax = context.ax;
    final c = ax.colors;
    final item = _current(svc);
    final open = appUriFor(item, host);
    final shortId = item.cid.isNotEmpty ? item.cid : (item.id.length > 12 ? item.id.substring(0, 12) : item.id);
    final hasStack = item.stack.isNotEmpty && item.stack != 'standalone' && item.stack != item.name;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: c.text,
        leading: const BackButton(),
        title: Row(
          children: [
            AppTile(label: item.name, index: 0, size: 30),
            SizedBox(width: ax.space.sm + 2),
            Expanded(
              child: Text(
                item.name,
                style: ax.typo.title.copyWith(color: c.text),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final pad = AxPage.paddingFor(box.maxWidth);
          final logHeight = (box.maxHeight * 0.6).clamp(320.0, 900.0);
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, ax.space.sm, pad, pad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AxCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: ax.space.sm,
                            runSpacing: ax.space.sm,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              appStatusBadge(item),
                              Container(
                                padding: EdgeInsets.symmetric(horizontal: ax.space.sm + 2, vertical: 4),
                                decoration: BoxDecoration(
                                  color: c.surfaceAlt,
                                  borderRadius: BorderRadius.circular(ax.radii.sm),
                                  border: Border.all(color: c.border),
                                ),
                                child: Text(item.image, style: ax.typo.mono.copyWith(color: c.textMuted, fontSize: 12)),
                              ),
                              if (hasStack)
                                Container(
                                  padding: EdgeInsets.symmetric(horizontal: ax.space.sm + 2, vertical: 4),
                                  decoration: BoxDecoration(color: c.infoWash, borderRadius: BorderRadius.circular(ax.radii.sm)),
                                  child: Text(
                                    'Stack: ${item.stack}',
                                    style: ax.typo.caption.copyWith(color: c.info, fontWeight: FontWeight.w600),
                                  ),
                                ),
                            ],
                          ),
                          SizedBox(height: ax.space.lg),
                          Wrap(
                            spacing: ax.space.sm,
                            runSpacing: ax.space.sm,
                            children: [
                              _Fact(icon: Icons.speed_rounded, label: 'CPU', value: appCpuText(item)),
                              _Fact(icon: Icons.memory_rounded, label: 'Memory', value: appMemoryText(item)),
                              _Fact(icon: Icons.lan_outlined, label: 'Ports', value: item.ports),
                              _Fact(icon: Icons.schedule_rounded, label: 'Running for', value: item.uptime),
                              _Fact(icon: Icons.fingerprint_rounded, label: 'ID', value: shortId),
                            ],
                          ),
                          SizedBox(height: ax.space.lg),
                          Divider(height: 1, color: c.border),
                          SizedBox(height: ax.space.md),
                          Wrap(
                            spacing: ax.space.sm,
                            runSpacing: ax.space.sm,
                            children: [
                              if (open != null)
                                AxButton(label: 'Open', icon: Icons.open_in_new_rounded, onPressed: () => openAppInBrowser(context, open)),
                              if (item.running)
                                AxButton.secondary(
                                  label: 'Stop',
                                  icon: Icons.stop_rounded,
                                  loading: _busy,
                                  onPressed: _busy ? null : () => _act(svc, item, 'stop'),
                                )
                              else
                                AxButton(
                                  label: 'Start',
                                  icon: Icons.play_arrow_rounded,
                                  loading: _busy,
                                  onPressed: _busy ? null : () => _act(svc, item, 'start'),
                                ),
                              AxButton.secondary(
                                label: 'Restart',
                                icon: Icons.restart_alt_rounded,
                                onPressed: _busy ? null : () => _act(svc, item, 'restart'),
                              ),
                              if (item.running)
                                AxButton.secondary(
                                  label: 'Open a shell inside',
                                  icon: Icons.terminal_rounded,
                                  onPressed: () {
                                    final app = context.read<AppState>();
                                    svc.stopLogStream();
                                    Navigator.of(context).pop();
                                    app.openTerminalWithCommand('docker exec -it ${item.name} sh');
                                  },
                                ),
                              AxButton.danger(
                                label: 'Remove',
                                icon: Icons.delete_outline_rounded,
                                onPressed: _busy ? null : () => _remove(svc, item),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: ax.space.lg),
                    SizedBox(
                      height: logHeight,
                      child: AppLogView(logs: svc.liveLogs),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Container(
      constraints: const BoxConstraints(minWidth: 120),
      padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.sm + 2),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        borderRadius: BorderRadius.circular(ax.radii.md),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: c.textMuted),
          SizedBox(width: ax.space.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: ax.typo.caption.copyWith(color: c.textMuted, fontSize: 11.5)),
              const SizedBox(height: 1),
              Text(value, style: ax.typo.label.copyWith(color: c.text)),
            ],
          ),
        ],
      ),
    );
  }
}
