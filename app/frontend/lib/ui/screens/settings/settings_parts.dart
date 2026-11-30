import 'package:flutter/material.dart';

import '../../ui.dart';

/// A Settings card: an optional header (title and small actions), then rows
/// separated by hairlines, then an optional footnote. Rows are [AxListTile]s
/// with `controls`, or one of the plain message widgets below.
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    this.title,
    this.intro,
    this.actions = const [],
    required this.children,
    this.footnote,
    this.danger = false,
  });

  final String? title;

  /// One plain line under the title saying what this card is for.
  final String? intro;
  final List<Widget> actions;
  final List<Widget> children;

  /// Caption under the rows.
  final String? footnote;

  /// Draws the edge of the card in the danger colour.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final divider = Divider(height: 1, thickness: 1, color: c.border);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      final afterLabel = i > 0 && children[i - 1] is SettingsGroupLabel;
      if ((i > 0 || title != null) && !afterLabel) rows.add(divider);
      rows.add(children[i]);
    }
    return AxCard(
      padding: EdgeInsets.zero,
      borderColor: danger ? c.danger.withValues(alpha: 0.65) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Container(
              padding: EdgeInsets.symmetric(horizontal: ax.space.lg, vertical: ax.space.md),
              decoration: danger
                  ? BoxDecoration(
                      color: c.dangerWash.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.vertical(top: Radius.circular(ax.radii.lg)),
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: ax.space.md,
                    runSpacing: ax.space.sm,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(title!, style: ax.typo.title.copyWith(color: danger ? c.danger : c.text)),
                      ),
                      if (actions.isNotEmpty)
                        Wrap(
                          spacing: ax.space.sm,
                          runSpacing: ax.space.sm,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: actions,
                        ),
                    ],
                  ),
                  if (intro != null) ...[SizedBox(height: ax.space.xs), Text(intro!, style: ax.typo.caption.copyWith(color: c.textMuted))],
                ],
              ),
            ),
          ...rows,
          if (footnote != null) ...[
            divider,
            Padding(
              padding: EdgeInsets.all(ax.space.lg),
              child: Text(footnote!, style: ax.typo.caption.copyWith(color: c.textMuted)),
            ),
          ],
        ],
      ),
    );
  }
}

/// A small sub-heading that splits a long card into groups.
class SettingsGroupLabel extends StatelessWidget {
  const SettingsGroupLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    return Padding(
      padding: EdgeInsets.fromLTRB(ax.space.lg, ax.space.md, ax.space.lg, ax.space.xs),
      child: Semantics(
        header: true,
        child: Text(
          text.toUpperCase(),
          style: ax.typo.caption.copyWith(color: ax.colors.textSubtle, fontWeight: FontWeight.w700, letterSpacing: 0.7, fontSize: 11),
        ),
      ),
    );
  }
}

/// Cards of one Settings section, one under the other.
class SettingsStack extends StatelessWidget {
  const SettingsStack({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final gap = SizedBox(height: context.ax.space.lg);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) gap, children[i]],
      ],
    );
  }
}

/// A line of muted text inside a [SettingsCard] (an empty state).
class SettingsMessage extends StatelessWidget {
  const SettingsMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    return Padding(
      padding: EdgeInsets.all(ax.space.lg),
      child: Text(text, style: ax.typo.body.copyWith(color: ax.colors.textMuted)),
    );
  }
}

/// An error line (and optional retry) inside a [SettingsCard].
class SettingsError extends StatelessWidget {
  const SettingsError(this.text, {super.key, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Padding(
      padding: EdgeInsets.all(ax.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline, size: 18, color: c.danger),
              SizedBox(width: ax.space.sm),
              Expanded(
                child: Text(text, style: ax.typo.body.copyWith(color: c.danger)),
              ),
            ],
          ),
          if (onRetry != null) ...[SizedBox(height: ax.space.sm), AxButton.secondary(label: 'Retry', small: true, onPressed: onRetry)],
        ],
      ),
    );
  }
}

/// A small spinner inside a [SettingsCard] while something loads.
class SettingsLoading extends StatelessWidget {
  const SettingsLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.all(context.ax.space.lg),
      child: const Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      ),
    );
  }
}

void showSnack(ScaffoldMessengerState? messenger, String message) {
  messenger?.showSnackBar(SnackBar(content: Text(message)));
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String formatSettingsDate(DateTime d) {
  final l = d.toLocal();
  return '${_months[l.month - 1]} ${l.day}, ${l.year}';
}
