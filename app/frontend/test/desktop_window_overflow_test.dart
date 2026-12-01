import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:archangel/data/app_state.dart';
import 'package:archangel/ui/ui.dart';

import 'test_utils.dart';

void main() {
  group('Desktop mode windows do not overflow', () {
    // 1000x700 used to overflow the Terminal window's empty state by 52px.
    for (final size in const [Size(1000, 700), Size(1200, 760), Size(900, 600), Size(800, 600), Size(640, 480), Size(340, 260)]) {
      testWidgets('default windows at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        await pumpAppShell(tester, layout: AxLayout.desktop, size: size);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('state views adapt to the box they are given', () {
    Future<void> pumpIn(WidgetTester tester, Size box, Widget child) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark, AxAccent.values.first),
          home: Scaffold(
            body: Center(
              child: SizedBox.fromSize(size: box, child: child),
            ),
          ),
        ),
      );
    }

    for (final box in const [Size(372, 194), Size(340, 200), Size(340, 120), Size(260, 150), Size(600, 500)]) {
      testWidgets('EmptyState and ErrorState in ${box.width.toInt()}x${box.height.toInt()}', (tester) async {
        await pumpIn(
          tester,
          box,
          const EmptyState(
            icon: Icons.terminal,
            title: 'Connect to your server first',
            message: 'The terminal opens a real shell on your server, so this device needs to be paired with it.',
            actionLabel: 'Pair with your server',
            onAction: _noop,
          ),
        );
        expect(tester.takeException(), isNull);
        await pumpIn(tester, box, ErrorState(message: 'Could not reach your server.', onRetry: _noop, helpText: 'Check your connection.'));
        expect(tester.takeException(), isNull);
      });
    }
  });
}

void _noop() {}
