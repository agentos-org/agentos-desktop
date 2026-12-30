import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:agentos_desktop/services/apps_catalog/apps_catalog_api_client.dart';
import 'package:agentos_desktop/services/apps_catalog/shared/installed_catalog_metadata.dart';

void main() {
  test('appJsonFromStoreDetail persists supportedPlatforms and slice languages', () {
    final detail = <String, dynamic>{
      'id': '42',
      'name': 'Demo',
      'supportedPlatforms': ['macOS', 'Windows', 'AgentOS'],
      'platforms': [
        {
          'platform': 'MAC',
          'displayName': 'macOS',
          'supportedLanguages': 'English, 中文',
          'lastApprovedAt': '2026-11-27T11:37:03.37',
        },
      ],
      'updatedAt': '2026-12-07T17:22:17.994',
    };

    final json = AppsCatalogApiClient.appJsonFromStoreDetail(
      detail,
      platformKey: 'darwin-arm64',
      platformBinaryRelative: 'darwin-arm64/Demo.app',
    );

    expect(json['supportedLanguages'], 'English, 中文');
    expect(json['supportedPlatforms'], ['macOS', 'Windows', 'AgentOS']);
    expect(json['updatedAt'], '2026-11-27T11:37:03.37');
  });

  test('InstalledCatalogMetadata offline detail uses stored platforms and languages', () async {
    final root = await Directory.systemTemp.createTemp('cat_meta_test_');
    addTearDown(() => root.deleteSync(recursive: true));

    final appJson = <String, dynamic>{
      'id': 'demo',
      'name': 'Demo',
      'supportedLanguages': 'English, 中文',
      'supportedPlatforms': ['macOS', 'Windows'],
    };
    await File(p.join(root.path, 'app.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert(appJson),
    );

    final meta = await InstalledCatalogMetadata.readFromAppDirectory(root.path);
    final detail = meta.toDetailData(id: 'demo');

    expect(meta.supportedLanguages, 'English, 中文');
    expect(meta.supportedPlatforms, ['macOS', 'Windows']);
    expect(detail.supportedLanguages, 'English, 中文');
    expect(detail.supportedPlatformLabels, ['macOS', 'Windows']);
  });
}
