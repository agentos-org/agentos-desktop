import 'dart:convert';
import 'dart:io';

import 'package:agentos_desktop/services/apps_catalog/shared/apps_catalog_v2_platform.dart';
import 'package:agentos_desktop/services/apps_catalog/shared/catalog_screenshot_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

void main() {
  test('resolveCatalogScreenshotAssetKeys uses desktop platform screenshots', () {
    final keys = resolveCatalogScreenshotAssetKeys({
      'previewAssetKeys': ['/files/preview.png'],
      'platforms': [
        {
          'platform': 'MAC',
          'screenshotAssetKeys': ['/files/mac.png'],
        },
        {
          'platform': 'WINDOWS',
          'screenshotAssetKeys': ['/files/win.png'],
        },
      ],
    });
    expect(keys, contains('/files/mac.png'));
  });

  test('writeCatalogScreenshots updates app.json localScreenshots', () async {
    final root = await Directory.systemTemp.createTemp('catalog-shot-desktop-');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/screenshot').create();
    await File('${root.path}/screenshot/stale.png').writeAsBytes([9]);
    await File('${root.path}/app.json').writeAsString(
      jsonEncode({'localScreenshots': ['screenshot/stale.png']}),
    );

    final paths = await writeCatalogScreenshots(
      logger: Logger('test'),
      appDirectory: root.path,
      storeDetail: {
        'platforms': [
          {
            'platform': AppsCatalogV2Platform.currentStorePlatform,
            'screenshotAssetKeys': <String>[],
          },
        ],
      },
    );

    expect(paths, isEmpty);
    final appJson =
        jsonDecode(await File('${root.path}/app.json').readAsString())
            as Map<String, dynamic>;
    expect(appJson.containsKey('localScreenshots'), isFalse);
    expect(await File('${root.path}/screenshot/stale.png').exists(), isFalse);
  });
}
