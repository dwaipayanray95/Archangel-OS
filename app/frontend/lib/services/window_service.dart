import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// Platform bridge for native window operations on desktop operating systems.
/// Archangel OS is fullscreen-first by default.
class WindowService {
  static bool _initialized = false;

  /// Returns true if running on a real desktop platform (not in headless flutter test).
  static bool get isDesktop =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux) && !Platform.environment.containsKey('FLUTTER_TEST');

  /// Fallback flag for tests and non-desktop platforms.
  static bool _fallbackFullScreen = true;

  /// Optional listener for window close interception.
  static VoidCallback? onCloseRequested;

  static Window? get _window => WindowManager.instance.getCurrent();

  /// Initializes the native window manager on desktop platforms.
  /// Launches fullscreen by default as Archangel OS is fullscreen first.
  static Future<void> init({bool fullScreen = true}) async {
    _fallbackFullScreen = fullScreen;
    if (!isDesktop || _initialized) return;
    try {
      final window = _window;
      if (window == null) return;
      _initialized = true;

      window.setSize(const Size(1280, 800).toNative(), false);
      window.minimumSize = const Size(900, 600).toNative();
      window.center();
      window.backgroundColor = Colors.transparent.toNative();
      window.isVisibleInTaskbar = true;
      window.titleBarStyle = TitleBarStyle.hidden;

      if (fullScreen) {
        window.isFullScreen = true;
      }
      window.show();
      window.focus();

      window.addListener((event) {
        if (event is WindowCloseRequestedEvent) {
          event.request.cancel();
          if (onCloseRequested != null) {
            onCloseRequested!();
          } else {
            window.close();
          }
        }
      });
    } catch (e) {
      debugPrint('WindowService.init error: $e');
    }
  }

  /// Sets fullscreen state explicitly.
  static Future<void> setFullScreen(bool fullScreen) async {
    _fallbackFullScreen = fullScreen;
    if (!isDesktop) return;
    try {
      _window?.isFullScreen = fullScreen;
    } catch (_) {}
  }

  /// Toggles fullscreen on desktop platforms.
  static Future<void> toggleFullScreen() async {
    if (!isDesktop) {
      _fallbackFullScreen = !_fallbackFullScreen;
      return;
    }
    try {
      final window = _window;
      if (window == null) return;
      window.isFullScreen = !window.isFullScreen;
    } catch (_) {}
  }

  /// Checks if the window is currently in fullscreen mode.
  static Future<bool> isFullScreen() async {
    if (!isDesktop) return _fallbackFullScreen;
    try {
      return _window?.isFullScreen ?? _fallbackFullScreen;
    } catch (_) {
      return _fallbackFullScreen;
    }
  }

  /// Initiates native OS window dragging (useful for custom title bar dragging when not fullscreen).
  static Future<void> startDragging() async {
    if (!isDesktop) return;
    try {
      final window = _window;
      if (window != null && !window.isFullScreen) {
        window.startDragging();
      }
    } catch (_) {}
  }

  /// Minimizes the native OS window.
  static Future<void> minimize() async {
    if (!isDesktop) return;
    try {
      _window?.minimize();
    } catch (_) {}
  }

  /// Maximizes the native OS window.
  static Future<void> maximize() async {
    if (!isDesktop) return;
    try {
      _window?.maximize();
    } catch (_) {}
  }

  /// Restores the native OS window.
  static Future<void> unmaximize() async {
    if (!isDesktop) return;
    try {
      _window?.unmaximize();
    } catch (_) {}
  }

  /// True when the native window is maximized.
  static Future<bool> isMaximized() async {
    if (!isDesktop) return false;
    try {
      return _window?.isMaximized ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Asks to close the window: goes through the Quit confirmation when the
  /// shell is listening, otherwise quits.
  static Future<void> requestClose() async {
    final cb = onCloseRequested;
    if (cb != null) {
      cb();
    } else {
      await destroy();
    }
  }

  /// Quits and closes the native OS application completely.
  static Future<void> destroy() async {
    if (!isDesktop) {
      exit(0);
    }
    try {
      final window = _window;
      if (window != null) {
        window.close();
      } else {
        exit(0);
      }
    } catch (_) {
      exit(0);
    }
  }
}
