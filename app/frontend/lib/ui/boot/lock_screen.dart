import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/archangeld_connection.dart';
import '../../services/server_registry.dart';
import '../../services/sound_effects.dart';
import '../../services/wireguard_controller.dart';
import '../components/ax_button.dart';
import '../components/ax_glass.dart';
import '../components/ax_wordmark.dart';
import '../components/status_badge.dart';
import '../shell/connection_state.dart';
import '../shell/server_switcher.dart' show openAddServer;
import '../theme.dart';

const _kMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _kWeekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// Post-boot lockscreen that showcases the user's paired servers while
/// establishing the WireGuard tunnel and VPS connection in the background.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.onUnlocked, this.autoConnect = true});

  final VoidCallback onUnlocked;

  /// Automatically brings up the active server's WireGuard tunnel and polls
  /// `/api/v1/health` on mount.
  final bool autoConnect;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> with SingleTickerProviderStateMixin {
  Timer? _clockTimer;
  Timer? _pollTimer;
  DateTime _now = DateTime.now();
  bool _connecting = false;
  bool _switching = false;
  String? _switchError;
  ConnectionPhase? _lastPhase;

  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))
    ..repeat(reverse: true);

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    if (widget.autoConnect) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _beginBackgroundConnect());
      _pollTimer = Timer.periodic(const Duration(seconds: 6), (_) {
        if (!mounted || _switching) return;
        context.read<ArchangeldConnection>().checkReachable(timeout: const Duration(seconds: 4));
      });
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _pollTimer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _beginBackgroundConnect() async {
    if (!mounted || _connecting) return;
    final wg = context.read<WireGuardController>();
    final backend = context.read<ArchangeldConnection>();
    if (!backend.isPaired) return;

    setState(() {
      _connecting = true;
      _switchError = null;
    });
    try {
      await backend.checkReachable(timeout: const Duration(seconds: 3));
      if (!mounted) return;
      if (backend.reachable != true && wg.isPaired && (wg.status == TunnelStatus.disconnected || wg.status == TunnelStatus.error)) {
        await wg.connect();
        if (!mounted) return;
        await backend.checkReachable(timeout: const Duration(seconds: 5));
      }
    } catch (e) {
      if (mounted) setState(() => _switchError = '$e');
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _selectServer(ServerProfile profile) async {
    final registry = context.read<ServerRegistry>();
    if (profile.id == registry.activeId) {
      widget.onUnlocked();
      return;
    }
    if (_switching) return;
    final wg = context.read<WireGuardController>();
    final backend = context.read<ArchangeldConnection>();
    setState(() {
      _switching = true;
      _switchError = null;
    });
    try {
      await switchToServer(profile.id, registry: registry, wg: wg, backend: backend);
      if (mounted) {
        await backend.checkReachable(timeout: const Duration(seconds: 5));
      }
    } catch (e) {
      if (mounted) setState(() => _switchError = 'Could not switch to ${profile.name}: $e');
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final wg = context.watch<WireGuardController>();
    final backend = context.watch<ArchangeldConnection>();
    final registry = context.watch<ServerRegistry>();
    final active = registry.active;
    final profiles = registry.profiles;

    final phase = deriveConnectionPhase(
      paired: backend.isPaired,
      tunnel: wg.status,
      reachable: backend.reachable,
      healthFailures: backend.healthFailures,
    );
    if (_lastPhase != null && _lastPhase != ConnectionPhase.connected && phase == ConnectionPhase.connected) {
      SoundEffects.play(AxSound.connected);
    }
    _lastPhase = phase;

    final Color ambientColor = switch (phase) {
      ConnectionPhase.connected => c.success,
      ConnectionPhase.serverNotResponding => c.warning,
      ConnectionPhase.offline => c.danger,
      _ => c.accent,
    };

    final timeStr = '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';
    final dateStr = '${_kWeekdays[_now.weekday - 1]}, ${_kMonths[_now.month - 1]} ${_now.day}';

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter): widget.onUnlocked},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: c.bg,
          body: AxBackdrop(
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Subtle ambient pulse behind the center showcase
                IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, _) {
                      final alpha = 0.08 + (_pulse.value * 0.07);
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0, 0.1),
                            radius: 0.95,
                            colors: [
                              ambientColor.withValues(alpha: alpha),
                              ambientColor.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 680;
                      final short = constraints.maxHeight < 680;
                      return Column(
                        children: [
                          // Top status bar
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: wide ? ax.space.xl : ax.space.md, vertical: ax.space.md),
                            child: Row(
                              children: [
                                const Flexible(child: AxWordmark(size: 18)),
                                SizedBox(width: ax.space.sm),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: c.glassStrong,
                                    borderRadius: BorderRadius.circular(ax.radii.pill),
                                    border: Border.all(color: c.glassBorder),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.lock_outline_rounded, size: 12, color: c.textMuted),
                                      const SizedBox(width: 4),
                                      Text(
                                        'LOCKED',
                                        style: ax.typo.caption.copyWith(
                                          color: c.textMuted,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.9,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (active != null && wide) ...[
                                  const Spacer(),
                                  Flexible(
                                    child: Text(
                                      active.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.end,
                                      style: ax.typo.caption.copyWith(color: c.textMuted, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          // Center lockscreen hero + server showcase
                          Expanded(
                            child: Center(
                              child: SingleChildScrollView(
                                padding: EdgeInsets.symmetric(horizontal: wide ? ax.space.xl : ax.space.md, vertical: ax.space.sm),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 660),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        timeStr,
                                        style: TextStyle(
                                          fontFamily: kUiFontFamily,
                                          fontSize: short ? 44 : (wide ? 64 : 48),
                                          fontWeight: FontWeight.w300,
                                          letterSpacing: -1.5,
                                          height: 1.0,
                                          color: c.text,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                      SizedBox(height: ax.space.xs),
                                      Text(
                                        dateStr,
                                        style: ax.typo.body.copyWith(color: c.textMuted, fontWeight: FontWeight.w500),
                                      ),
                                      SizedBox(height: short ? ax.space.md : ax.space.lg),
                                      _BackgroundStatusPill(phase: phase, serverName: active?.name, switching: _switching),
                                      SizedBox(height: short ? ax.space.md : ax.space.lg),
                                      AxGlass(
                                        strong: true,
                                        blur: true,
                                        shadow: true,
                                        radius: ax.radii.lg,
                                        padding: EdgeInsets.all(wide ? ax.space.lg : ax.space.md),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          'YOUR SERVERS',
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: ax.typo.caption.copyWith(
                                                            color: c.textMuted,
                                                            fontWeight: FontWeight.w700,
                                                            letterSpacing: 1.1,
                                                          ),
                                                        ),
                                                      ),
                                                      SizedBox(width: ax.space.sm),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                        decoration: BoxDecoration(
                                                          color: c.surfaceHigh,
                                                          borderRadius: BorderRadius.circular(ax.radii.pill),
                                                        ),
                                                        child: Text(
                                                          '${profiles.length}',
                                                          style: ax.typo.caption.copyWith(color: c.textMuted, fontWeight: FontWeight.w700),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                SizedBox(width: ax.space.sm),
                                                AxButton.ghost(
                                                  label: wide ? 'Add server' : 'Add',
                                                  icon: Icons.add_rounded,
                                                  small: true,
                                                  onPressed: () => openAddServer(context),
                                                ),
                                              ],
                                            ),
                                            SizedBox(height: ax.space.sm),
                                            ConstrainedBox(
                                              constraints: BoxConstraints(maxHeight: short ? 210 : 280),
                                              child: profiles.isEmpty
                                                  ? Padding(
                                                      padding: EdgeInsets.symmetric(vertical: ax.space.lg),
                                                      child: Text(
                                                        'No servers paired yet. Add a server or enter the workspace.',
                                                        textAlign: TextAlign.center,
                                                        style: ax.typo.body.copyWith(color: c.textMuted),
                                                      ),
                                                    )
                                                  : ListView.separated(
                                                      shrinkWrap: true,
                                                      itemCount: profiles.length,
                                                      separatorBuilder: (_, _) => SizedBox(height: ax.space.sm),
                                                      itemBuilder: (context, index) {
                                                        final p = profiles[index];
                                                        final isActive = p.id == active?.id;
                                                        return _ServerLockCard(
                                                          key: ValueKey('lock-server-${p.id}'),
                                                          profile: p,
                                                          isActive: isActive,
                                                          phase: isActive ? phase : null,
                                                          switching: _switching,
                                                          onTap: () => _selectServer(p),
                                                        );
                                                      },
                                                    ),
                                            ),
                                            if (_switchError != null || wg.lastError != null) ...[
                                              SizedBox(height: ax.space.sm),
                                              Container(
                                                padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.sm),
                                                decoration: BoxDecoration(
                                                  color: c.dangerWash,
                                                  borderRadius: BorderRadius.circular(ax.radii.md),
                                                  border: Border.all(color: c.danger.withValues(alpha: 0.35)),
                                                ),
                                                child: Row(
                                                  children: [
                                                    Icon(Icons.info_outline_rounded, size: 16, color: c.danger),
                                                    SizedBox(width: ax.space.sm),
                                                    Expanded(
                                                      child: Text(
                                                        _switchError ?? wg.lastError!,
                                                        maxLines: 2,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: ax.typo.caption.copyWith(color: c.danger),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                            SizedBox(height: ax.space.md),
                                            Row(
                                              children: [
                                                if (phase == ConnectionPhase.offline || phase == ConnectionPhase.serverNotResponding) ...[
                                                  AxButton.secondary(
                                                    key: const ValueKey('lock-retry-btn'),
                                                    label: 'Retry',
                                                    icon: Icons.refresh_rounded,
                                                    loading: _connecting,
                                                    onPressed: _connecting ? null : _beginBackgroundConnect,
                                                  ),
                                                  SizedBox(width: ax.space.sm),
                                                ],
                                                Expanded(
                                                  child: AxButton(
                                                    key: const ValueKey('lock-unlock-btn'),
                                                    label: _unlockLabel(phase),
                                                    icon: phase == ConnectionPhase.connected
                                                        ? Icons.lock_open_rounded
                                                        : Icons.arrow_forward_rounded,
                                                    expand: true,
                                                    onPressed: widget.onUnlocked,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      SizedBox(height: ax.space.md),
                                      Text(
                                        'Press Enter to unlock · Click any server to switch & connect',
                                        textAlign: TextAlign.center,
                                        style: ax.typo.caption.copyWith(color: c.textMuted.withValues(alpha: 0.75)),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _unlockLabel(ConnectionPhase phase) => switch (phase) {
    ConnectionPhase.connected => 'Unlock & Enter Workspace',
    ConnectionPhase.starting || ConnectionPhase.reaching => 'Enter while connecting',
    ConnectionPhase.serverNotResponding || ConnectionPhase.offline => 'Enter anyway',
    ConnectionPhase.notPaired => 'Enter Workspace',
  };
}

class _BackgroundStatusPill extends StatelessWidget {
  const _BackgroundStatusPill({required this.phase, required this.serverName, required this.switching});

  final ConnectionPhase phase;
  final String? serverName;
  final bool switching;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final name = (serverName == null || serverName!.trim().isEmpty) ? 'your VPS' : serverName!.trim();

    final bool spinning = switching || connectionIsTransitional(phase);
    final (Color fg, Color bg, IconData icon, String text) = switching
        ? (c.accent, c.accentWash, Icons.sync_rounded, 'Switching to $name…')
        : switch (phase) {
            ConnectionPhase.connected => (c.success, c.successWash, Icons.verified_user_outlined, 'Connected to $name · Ready'),
            ConnectionPhase.starting => (c.accent, c.accentWash, Icons.vpn_lock_rounded, 'Establishing WireGuard tunnel…'),
            ConnectionPhase.reaching => (c.accent, c.accentWash, Icons.radar_rounded, 'Tunnel up · Reaching $name…'),
            ConnectionPhase.serverNotResponding => (
              c.warning,
              c.warningWash,
              Icons.warning_amber_rounded,
              'Tunnel up · $name is not answering',
            ),
            ConnectionPhase.offline => (c.danger, c.dangerWash, Icons.cloud_off_rounded, 'Offline · Could not reach $name'),
            ConnectionPhase.notPaired => (c.textMuted, c.surfaceHigh, Icons.dns_outlined, 'No server paired'),
          };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.xs + 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(ax.radii.pill),
        border: Border.all(color: fg.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinning)
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
          else
            Icon(icon, size: 15, color: fg),
          SizedBox(width: ax.space.sm),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ax.typo.label.copyWith(color: fg, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _ServerLockCard extends StatefulWidget {
  const _ServerLockCard({
    super.key,
    required this.profile,
    required this.isActive,
    required this.phase,
    required this.switching,
    required this.onTap,
  });

  final ServerProfile profile;
  final bool isActive;
  final ConnectionPhase? phase;
  final bool switching;
  final VoidCallback onTap;

  @override
  State<_ServerLockCard> createState() => _ServerLockCardState();
}

class _ServerLockCardState extends State<_ServerLockCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final p = widget.profile;
    final active = widget.isActive;
    final endpoint = (p.sshHost != null && p.sshHost!.trim().isNotEmpty) ? p.sshHost!.trim() : p.host;
    final initial = p.name.trim().isNotEmpty ? p.name.trim()[0].toUpperCase() : 'S';

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          gradient: active
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [c.accentWash, c.surface.withValues(alpha: 0.85)],
                )
              : null,
          color: active ? null : (_hovered ? c.surfaceHigh : c.surface.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(ax.radii.md),
          border: Border.all(
            color: active ? c.accent.withValues(alpha: 0.75) : (_hovered ? c.outline : c.glassBorder),
            width: active ? 1.5 : 1,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.switching ? null : widget.onTap,
            borderRadius: BorderRadius.circular(ax.radii.md),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.sm + 2),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: active ? c.accent.withValues(alpha: 0.18) : c.surfaceHigh,
                      borderRadius: BorderRadius.circular(ax.radii.sm + 2),
                      border: Border.all(color: active ? c.accent.withValues(alpha: 0.4) : c.glassBorder),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      initial,
                      style: ax.typo.title.copyWith(color: active ? c.accent : c.textMuted, fontWeight: FontWeight.w700),
                    ),
                  ),
                  SizedBox(width: ax.space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ax.typo.label.copyWith(color: c.text, fontWeight: FontWeight.w700),
                              ),
                            ),
                            if (active) ...[
                              SizedBox(width: ax.space.xs + 2),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: c.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(ax.radii.pill),
                                ),
                                child: Text(
                                  'ACTIVE',
                                  style: ax.typo.caption.copyWith(
                                    color: c.accent,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.7,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$endpoint · :${p.appPort}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ax.typo.caption.copyWith(color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: ax.space.sm),
                  if (active && widget.phase != null)
                    _phaseBadge(widget.phase!)
                  else
                    StatusBadge.neutral(_hovered ? 'Switch' : 'Standby', icon: _hovered ? Icons.swap_horiz_rounded : Icons.dns_outlined),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _phaseBadge(ConnectionPhase phase) => switch (phase) {
    ConnectionPhase.connected => const StatusBadge.ok('Connected'),
    ConnectionPhase.starting => const StatusBadge.accent('Tunneling…', icon: Icons.vpn_lock_rounded),
    ConnectionPhase.reaching => const StatusBadge.accent('Reaching…', icon: Icons.radar_rounded),
    ConnectionPhase.serverNotResponding => const StatusBadge.warning('No reply'),
    ConnectionPhase.offline => const StatusBadge.error('Offline'),
    ConnectionPhase.notPaired => const StatusBadge.neutral('Unpaired'),
  };
}
