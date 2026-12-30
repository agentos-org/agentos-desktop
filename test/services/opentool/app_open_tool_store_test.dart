import 'dart:io';

import 'package:agentos_api/agentos_api.dart' show AppOpenToolFunction;
import 'package:agentos_desktop/services/opentool/app_open_tool_models.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_store.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show HiveStorage;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('app identity and function grants survive storage restart', () async {
    final directory = await Directory.systemTemp.createTemp(
      'app-open-tool-store-',
    );
    try {
      await HiveStorage.init(directory.path);
      final store = HiveAppOpenToolStore();
      const record = AppOpenToolRecord(
        bundleId: 'com.example.vitul',
        name: 'Vitul',
        version: '1.0',
        trusted: true,
        enabledMethods: {'read'},
        functions: [
          AppOpenToolFunction(name: 'read', description: 'Read data'),
        ],
      );
      await store.write({record.bundleId: record});
      await HiveStorage.close();
      await HiveStorage.init(directory.path);
      final restored = store.read()[record.bundleId]!;
      expect(restored.trusted, isTrue);
      expect(restored.enabledMethods, {'read'});
      expect(restored.functions.single.name, 'read');
    } finally {
      await HiveStorage.close();
      await directory.delete(recursive: true);
    }
  });
}
