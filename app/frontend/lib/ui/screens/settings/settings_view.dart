import 'package:flutter/material.dart';

import '../../ui.dart';
import 'about_section.dart';
import 'devices_admin_sections.dart';
import 'other_sections.dart';
import 'servers_section.dart';

/// The Settings sections, in the order they are listed.
enum SettingsSectionId {
  about('About', Icons.auto_awesome_rounded),
  servers('Servers', Icons.dns_outlined),
  devices('Devices', Icons.devices_outlined),
  admin('Admin mode', Icons.key_outlined),
  security('Security', Icons.shield_outlined),
  appearance('Appearance', Icons.light_mode_outlined),
  system('System', Icons.tune_rounded);

  const SettingsSectionId(this.label, this.icon);
  final String label;
  final IconData icon;

  /// Devices and Admin mode only exist once a server is paired.
  bool get needsPairing => this == devices || this == admin;

  Widget get content => switch (this) {
    about => const ArchangelOsSection(),
    servers => const ServersSection(),
    devices => const DevicesSection(),
    admin => const AdminModeSection(),
    security => const SecuritySection(),
    appearance => const AppearanceSection(),
    system => const SystemSection(),
  };
}

/// Below this width Settings shows the list and one section at a time.
const double kSettingsWideMinWidth = 720;

/// Settings laid out for the width it is given: a section list beside the
/// chosen section when wide, or the list and then one section when narrow.
class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.paired, required this.version});

  final bool paired;
  final String version;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  SettingsSectionId _selected = SettingsSectionId.about;

  /// Narrow only: whether the chosen section is open (instead of the list).
  bool _opened = false;

  List<SettingsSectionId> get _visible => [
    for (final s in SettingsSectionId.values)
      if (!s.needsPairing || widget.paired) s,
  ];

  List<SettingsSectionId> get _serverSettings => [
    for (final s in [SettingsSectionId.servers, SettingsSectionId.devices, SettingsSectionId.admin, SettingsSectionId.security])
      if (!s.needsPairing || widget.paired) s,
  ];

  List<SettingsSectionId> get _systemSettings => const [SettingsSectionId.appearance, SettingsSectionId.system];

  SettingsSectionId get _current => _visible.contains(_selected) ? _selected : SettingsSectionId.about;

  @override
  Widget build(BuildContext context) {
    final inWindow = DesktopWindowScope.of(context);
    final body = LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth >= kSettingsWideMinWidth ? _wide(context, boundedHeight: constraints.hasBoundedHeight) : _narrow(context),
    );
    if (!inWindow) return body;
    return ColoredBox(color: context.ax.colors.surface, child: body);
  }

  Widget _buildNavGroups(BuildContext context, {required bool chevron}) {
    final ax = context.ax;
    void pick(SettingsSectionId s) {
      setState(() {
        _selected = s;
        if (chevron) _opened = true;
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SidebarGroupHeader('General'),
        AxCard(
          padding: EdgeInsets.all(ax.space.xs + 2),
          child: _NavRow(
            key: const ValueKey('settings-nav-about'),
            section: SettingsSectionId.about,
            selected: !chevron && _current == SettingsSectionId.about,
            chevron: chevron,
            onTap: () => pick(SettingsSectionId.about),
          ),
        ),
        SizedBox(height: ax.space.md),
        const _SidebarGroupHeader('Server & Security'),
        AxCard(
          padding: EdgeInsets.all(ax.space.xs + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final s in _serverSettings)
                _NavRow(
                  key: ValueKey('settings-nav-${s.name}'),
                  section: s,
                  selected: !chevron && s == _current,
                  chevron: chevron,
                  onTap: () => pick(s),
                ),
            ],
          ),
        ),
        SizedBox(height: ax.space.md),
        const _SidebarGroupHeader('Preferences'),
        AxCard(
          padding: EdgeInsets.all(ax.space.xs + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final s in _systemSettings)
                _NavRow(
                  key: ValueKey('settings-nav-${s.name}'),
                  section: s,
                  selected: !chevron && s == _current,
                  chevron: chevron,
                  onTap: () => pick(s),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _wide(BuildContext context, {required bool boundedHeight}) {
    final ax = context.ax;
    final windowChrome = DesktopWindowScope.chromeOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final pad = AxPage.paddingFor(width);
    final nav = _buildNavGroups(context, chevron: false);
    final content = AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: KeyedSubtree(key: ValueKey(_current), child: _current.content),
    );

    if (boundedHeight) {
      final body = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 232,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(vertical: windowChrome != null ? ax.space.sm : pad),
                    child: nav,
                  ),
                ),
                SizedBox(width: ax.space.lg),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(vertical: windowChrome != null ? ax.space.sm : pad),
                    child: content,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (windowChrome == null) return body;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopWindowDragBar(chrome: windowChrome, title: 'Settings', subtitle: _current.label),
          Expanded(child: body),
        ],
      );
    }

    final scrollBody = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(pad, windowChrome != null ? ax.space.sm : pad, pad, pad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 232, child: nav),
              SizedBox(width: ax.space.lg),
              Expanded(child: content),
            ],
          ),
        ),
      ),
    );
    if (windowChrome == null) return scrollBody;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesktopWindowDragBar(chrome: windowChrome, title: 'Settings', subtitle: _current.label),
        Expanded(child: scrollBody),
      ],
    );
  }

  Widget _narrow(BuildContext context) {
    final ax = context.ax;
    final windowChrome = DesktopWindowScope.chromeOf(context);
    if (!_opened) {
      final width = MediaQuery.sizeOf(context).width;
      final pad = AxPage.paddingFor(width);
      final list = SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(pad, windowChrome != null ? ax.space.sm : pad, pad, pad),
        child: Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1100), child: _buildNavGroups(context, chevron: true)),
        ),
      );
      if (windowChrome == null) return list;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopWindowDragBar(chrome: windowChrome, title: 'Settings'),
          Expanded(child: list),
        ],
      );
    }
    final section = _current;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _opened = false);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (windowChrome != null)
            DesktopWindowDragBar(
              chrome: windowChrome,
              title: section.label,
              trailing: [AxButton.ghost(label: 'All settings', icon: Icons.chevron_left, onPressed: () => setState(() => _opened = false))],
            )
          else
            Padding(
              padding: EdgeInsets.only(left: ax.space.sm, top: ax.space.sm),
              child: Align(
                alignment: Alignment.centerLeft,
                child: AxButton.ghost(label: 'All settings', icon: Icons.chevron_left, onPressed: () => setState(() => _opened = false)),
              ),
            ),
          Expanded(
            child: windowChrome != null
                ? SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(ax.space.md, ax.space.xs, ax.space.md, ax.space.md),
                    child: section.content,
                  )
                : AxPage(title: section.label, child: section.content),
          ),
        ],
      ),
    );
  }
}

class _SidebarGroupHeader extends StatelessWidget {
  const _SidebarGroupHeader(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    return Padding(
      padding: EdgeInsets.only(left: ax.space.sm, bottom: ax.space.xs + 2),
      child: Text(
        label.toUpperCase(),
        style: ax.typo.caption.copyWith(color: ax.colors.textSubtle, fontWeight: FontWeight.w700, letterSpacing: 0.8, fontSize: 10.5),
      ),
    );
  }
}

/// One row of the section list: icon and label, with a chevron when narrow.
class _NavRow extends StatefulWidget {
  const _NavRow({super.key, required this.section, required this.selected, required this.onTap, this.chevron = false});

  final SettingsSectionId section;
  final bool selected;
  final bool chevron;
  final VoidCallback onTap;

  @override
  State<_NavRow> createState() => _NavRowState();
}

class _NavRowState extends State<_NavRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final selected = widget.selected;
    final fg = selected ? c.accent : c.text;
    final height = widget.chevron ? (axMinTarget(context) + 8) : 42.0;
    final radius = BorderRadius.circular(10);
    return Semantics(
      button: true,
      selected: selected,
      label: widget.section.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: selected ? c.accentWash : (_hovered ? c.surfaceHigh.withValues(alpha: 0.6) : Colors.transparent),
          borderRadius: radius,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: radius,
            child: SizedBox(
              height: height,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: ax.space.sm + 4),
                child: Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 3,
                      height: selected ? 18 : 0,
                      margin: EdgeInsets.only(right: selected ? ax.space.sm : 0),
                      decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(2)),
                    ),
                    Icon(widget.section.icon, size: 19, color: selected ? c.accent : c.textMuted),
                    SizedBox(width: ax.space.sm + 4),
                    Expanded(
                      child: Text(
                        widget.section.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ax.typo.label.copyWith(color: fg, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                      ),
                    ),
                    if (widget.chevron) Icon(Icons.chevron_right, size: 20, color: c.textMuted),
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
