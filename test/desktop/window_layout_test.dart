import 'package:agentos_desktop/desktop/window_manager/models/window_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fitWindowVertically', () {
    test(
      'starts below the top bar and keeps the same distance at the bottom',
      () {
        final frame = fitWindowVertically(
          position: const Offset(300, 120),
          size: const Size(960, 640),
          minSize: const Size(800, 600),
          screenHeight: 900,
          topInset: 32,
          bottomInset: 32,
        );

        expect(frame.position.dy, 32);
        expect(frame.size.height, 900 - 32 - 32);
        // The window ends exactly as far above the bottom edge as the menu bar is tall.
        expect(frame.position.dy + frame.size.height, 900 - 32);
      },
    );

    test('does not touch the width or the horizontal position', () {
      final frame = fitWindowVertically(
        position: const Offset(321.5, 10),
        size: const Size(977, 500),
        minSize: const Size(800, 600),
        screenHeight: 1000,
        topInset: 32,
        bottomInset: 32,
      );

      expect(frame.position.dx, 321.5);
      expect(frame.size.width, 977);
    });

    test('also shrinks a window that is taller than the desktop allows', () {
      final frame = fitWindowVertically(
        position: const Offset(0, 0),
        size: const Size(960, 1400),
        minSize: const Size(800, 600),
        screenHeight: 800,
        topInset: 32,
        bottomInset: 32,
      );

      expect(frame.size.height, 736);
    });

    test('never goes below the minimum height of the window', () {
      final frame = fitWindowVertically(
        position: const Offset(0, 0),
        size: const Size(960, 640),
        minSize: const Size(800, 600),
        screenHeight: 620,
        topInset: 32,
        bottomInset: 32,
      );

      expect(frame.size.height, 600);
      expect(frame.position.dy, 32);
    });
  });
}
