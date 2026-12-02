import 'package:flutter/material.dart';

import '../theme.dart';

/// Window-level controls and drag callbacks exposed to apps that embed their
/// own header/tabs directly into the macOS-style title bar (e.g. Browser).
class DesktopWindowChrome {
  const DesktopWindowChrome({
    required this.trafficLights,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDoubleTap,
  });

  final Widget trafficLights;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDoubleTap;
}

/// Marks widgets rendered inside a floating/docked desktop window, where the
/// window title bar already displays the app name.
class DesktopWindowScope extends InheritedWidget {
  const DesktopWindowScope({super.key, required this.inWindow, this.chrome, required super.child});

  final bool inWindow;
  final DesktopWindowChrome? chrome;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DesktopWindowScope>()?.inWindow ?? false;

  static DesktopWindowChrome? chromeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DesktopWindowScope>()?.chrome;

  @override
  bool updateShouldNotify(DesktopWindowScope oldWidget) => inWindow != oldWidget.inWindow || chrome != oldWidget.chrome;
}

/// Minimal draggable header holding [chrome.trafficLights] and optional
/// [title], [subtitle], and [trailing] actions for any window.
class DesktopWindowDragBar extends StatelessWidget {
  const DesktopWindowDragBar({
    super.key,
    required this.chrome,
    this.height = 40,
    this.title,
    this.subtitle,
    this.trailing = const [],
    this.bottomBorderColor,
  });

  final DesktopWindowChrome chrome;
  final double height;
  final String? title;
  final String? subtitle;
  final List<Widget> trailing;
  final Color? bottomBorderColor;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return GestureDetector(
      onPanStart: chrome.onDragStart,
      onPanUpdate: chrome.onDragUpdate,
      onPanEnd: (_) => chrome.onDragEnd(),
      onPanCancel: chrome.onDragEnd,
      onDoubleTap: chrome.onDoubleTap,
      behavior: HitTestBehavior.translucent,
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: Container(
          height: height,
          padding: EdgeInsets.symmetric(horizontal: ax.space.md),
          decoration: bottomBorderColor != null
              ? BoxDecoration(
                  border: Border(bottom: BorderSide(color: bottomBorderColor!)),
                )
              : null,
          child: Row(
            children: [
              chrome.trafficLights,
              if (title != null) ...[
                SizedBox(width: ax.space.md),
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Semantics(
                          header: true,
                          child: Text(
                            title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ax.typo.label.copyWith(color: c.text, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: ax.space.xs + 2),
                          child: Text('·', style: ax.typo.caption.copyWith(color: c.textSubtle)),
                        ),
                        Flexible(
                          child: Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ax.typo.caption.copyWith(color: c.textMuted),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else
                const Spacer(),
              if (title != null) const Spacer(),
              if (trailing.isNotEmpty) ...[
                SizedBox(width: ax.space.sm),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < trailing.length; i++) ...[if (i > 0) SizedBox(width: ax.space.xs), trailing[i]],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Standard page frame: title (+ subtitle) with optional actions, then the
/// body. Padding and content width adapt to the available width.
class AxPage extends StatelessWidget {
  const AxPage({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const [],
    this.scrollable = true,
    this.maxContentWidth = 1100,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget child;

  /// Wrap the body in a vertical scroll view. Pass false when the body is
  /// itself a scrollable (e.g. a ListView) and should fill the page.
  final bool scrollable;
  final double maxContentWidth;

  static double paddingFor(double width) => width < 600 ? 16 : (width < 1100 ? 24 : 32);

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final windowChrome = DesktopWindowScope.chromeOf(context);
    final inWindow = DesktopWindowScope.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final pad = paddingFor(constraints.maxWidth);
        if (windowChrome != null) {
          final content = Padding(
            padding: EdgeInsets.fromLTRB(pad, ax.space.xs, pad, pad),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxContentWidth),
                child: child,
              ),
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DesktopWindowDragBar(chrome: windowChrome, title: title, subtitle: subtitle, trailing: actions),
              Expanded(child: scrollable ? SingleChildScrollView(child: content) : content),
            ],
          );
        }
        final showTitle = !inWindow;
        final hasHeader = showTitle || subtitle != null || actions.isNotEmpty;
        final header = Row(
          crossAxisAlignment: showTitle ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showTitle)
                    Semantics(
                      header: true,
                      child: Text(title, style: ax.typo.headline.copyWith(color: c.text)),
                    ),
                  if (subtitle != null)
                    Padding(
                      padding: EdgeInsets.only(top: showTitle ? ax.space.xs : 0),
                      child: Text(subtitle!, style: ax.typo.body.copyWith(color: c.textMuted)),
                    ),
                ],
              ),
            ),
            if (actions.isNotEmpty) ...[
              SizedBox(width: ax.space.md),
              Wrap(spacing: ax.space.sm, runSpacing: ax.space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
            ],
          ],
        );
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasHeader) ...[header, SizedBox(height: inWindow ? ax.space.md : ax.space.lg)],
            if (scrollable) child else Expanded(child: child),
          ],
        );
        final padded = Padding(padding: inWindow ? EdgeInsets.fromLTRB(pad, ax.space.md, pad, pad) : EdgeInsets.all(pad), child: body);
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxContentWidth),
            child: scrollable ? SingleChildScrollView(child: padded) : padded,
          ),
        );
      },
    );
  }
}
