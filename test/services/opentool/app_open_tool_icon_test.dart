import 'dart:io';

import 'package:agentos_desktop/services/opentool/app_open_tool_icon.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'reads an icon from an App bundle outside the installed app registry',
    () async {
      final directory = await Directory.systemTemp.createTemp('app-icon-test-');
      addTearDown(() => directory.delete(recursive: true));
      final bundle = path.join(directory.path, 'Example.app');
      final resources = Directory(path.join(bundle, 'Contents', 'Resources'));
      await resources.create(recursive: true);
      await File('test/fixtures/opentool/example.icns')
          .copy(path.join(resources.path, 'ExampleIcon.icns'));
      await File(path.join(bundle, 'Contents', 'Info.plist')).writeAsString('''
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.example.icon-test</string>
<key>CFBundleIconFile</key><string>ExampleIcon</string>
</dict></plist>
''');
      const channel = MethodChannel('dev.agentos.desktop/app_lookup');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            call.arguments == 'com.example.icon-test' ? bundle : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const record = AppOpenToolRecord(
        bundleId: 'com.example.icon-test',
        name: 'Example',
        version: '1.0.0',
        trusted: true,
        enabledMethods: {},
        functions: [],
      );

      final bytes = await loadAppOpenToolIcon(record);
      expect(bytes, isNotNull);
      expect(bytes!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    },
    skip: !Platform.isMacOS,
  );

  test('returns no icon for a missing App', () async {
    const record = AppOpenToolRecord(
      bundleId: 'com.example.missing-icon',
      name: 'Missing',
      version: '1.0.0',
      trusted: true,
      enabledMethods: {},
      functions: [],
    );
    expect(await loadAppOpenToolIcon(record), isNull);
  });
}
