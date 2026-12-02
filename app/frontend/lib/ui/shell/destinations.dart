import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../screens/browser_screen.dart';
import '../../screens/containers_screen.dart';
import '../../screens/devops_screen.dart';
import '../../screens/files_screen.dart';
import '../../screens/monitoring_screen.dart';
import '../../screens/overview_screen.dart';
import '../../screens/settings_screen.dart';
import '../../screens/terminal_screen.dart';
import '../../services/files_service.dart';

const axSectionIcons = <AxSection, IconData>{
  AxSection.home: Icons.home_outlined,
  AxSection.apps: Icons.view_in_ar_outlined,
  AxSection.files: Icons.folder_outlined,
  AxSection.terminal: Icons.terminal_rounded,
  AxSection.browser: Icons.public_outlined,
  AxSection.activity: Icons.show_chart_rounded,
  AxSection.services: Icons.layers_outlined,
  AxSection.settings: Icons.settings_outlined,
};

const axSectionSelectedIcons = <AxSection, IconData>{
  AxSection.home: Icons.home_rounded,
  AxSection.apps: Icons.view_in_ar_rounded,
  AxSection.files: Icons.folder_rounded,
  AxSection.terminal: Icons.terminal_rounded,
  AxSection.browser: Icons.public,
  AxSection.activity: Icons.show_chart_rounded,
  AxSection.services: Icons.layers_rounded,
  AxSection.settings: Icons.settings_rounded,
};

/// The screen hosted by each destination. For now these are the existing
/// screens; the Phase 2 screen rewrites replace them one by one.
Widget buildDestination(AxSection section) => switch (section) {
  AxSection.home => const OverviewScreen(),
  AxSection.apps => const ContainersScreen(),
  AxSection.files => const FilesScreen(),
  AxSection.terminal => const TerminalScreen(),
  AxSection.browser => const BrowserScreen(),
  AxSection.activity => const MonitoringScreen(),
  AxSection.services => const DevopsScreen(),
  AxSection.settings => const SettingsScreen(),
};

/// Builds a fresh, isolated widget tree for an extra multi-instance window
/// (e.g. a second Browser, Files, or Terminal window). Disposes its own
/// scoped providers automatically when the window closes.
Widget buildIsolatedDestination(AxSection section) => switch (section) {
  AxSection.files => ChangeNotifierProvider<FilesService>(create: (_) => FilesService(), child: const FilesScreen()),
  _ => buildDestination(section),
};
