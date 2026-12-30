import 'package:agentos_desktop/apps/_framework/app_info.dart';
import 'package:agentos_desktop/desktop/window_manager/system_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _screen = Size(1600, 1000);

AppInfo _settings() => const AppInfo(
  id: 'settings',
  name: 'Settings',
  defaultSize: Size(960, 640),
  minSize: Size(800, 600),
);

void main() {
  late SystemController system;

  setUp(() async {
    system = SystemController()..registerApp(_settings());
    await system.launchApp('settings', _screen);
  });

  test(
    'stretches the window below the top bar and keeps the bottom distance',
    () {
      final before = system.getAppWindows('settings').single;
      final leftBefore = before.position.dx;
      final widthBefore = before.size.width;

      expect(system.fitAppWindowVertically('settings', _screen.height), isTrue);

      final window = system.getAppWindows('settings').single;
      expect(window.position.dy, SystemController.dockTop);
      expect(window.size.height, _screen.height - 2 * SystemController.dockTop);
      expect(
        window.position.dy + window.size.height,
        _screen.height - SystemController.dockTop,
      );
      expect(window.position.dx, leftBefore);
      expect(window.size.width, widthBefore);
      expect(window.isMaximized, isFalse);
    },
  );

  test('leaves a maximized window alone', () {
    system.toggleMaximize(system.getAppWindows('settings').single.id, _screen);
    final maximized = system.getAppWindows('settings').single;
    final position = maximized.position;
    final size = maximized.size;

    expect(system.fitAppWindowVertically('settings', _screen.height), isFalse);

    expect(maximized.position, position);
    expect(maximized.size, size);
    expect(maximized.isMaximized, isTrue);
  });

  test('does nothing for an app without a window', () {
    expect(
      system.fitAppWindowVertically('unknown_app', _screen.height),
      isFalse,
    );
  });
}
