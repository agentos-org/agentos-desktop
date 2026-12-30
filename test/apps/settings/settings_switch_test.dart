import 'package:agentos_desktop/apps/settings/widgets/settings_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('SettingsSwitch', () {
    testWidgets('渲染尺寸固定为 44 x 28（与关于页一致）', (tester) async {
      await tester.pumpWidget(
        _wrap(SettingsSwitch(value: true, onChanged: (_) {})),
      );

      final size = tester.getSize(find.byType(SettingsSwitch));
      expect(size.width, SettingsSwitch.width);
      expect(size.height, SettingsSwitch.height);
      expect(size, const Size(44, 28));
    });

    testWidgets('点击触发 onChanged', (tester) async {
      bool? changed;
      await tester.pumpWidget(
        _wrap(SettingsSwitch(value: false, onChanged: (v) => changed = v)),
      );

      await tester.tap(find.byType(Switch));
      await tester.pump();

      expect(changed, isTrue);
    });

    testWidgets('onChanged 为 null 时不可点击', (tester) async {
      await tester.pumpWidget(
        _wrap(const SettingsSwitch(value: false, onChanged: null)),
      );

      final sw = tester.widget<Switch>(find.byType(Switch));
      expect(sw.onChanged, isNull);
      expect(tester.getSize(find.byType(SettingsSwitch)), const Size(44, 28));
    });
  });
}
