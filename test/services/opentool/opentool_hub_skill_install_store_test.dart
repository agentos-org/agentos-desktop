import 'dart:io';

import 'package:agentos_desktop/services/opentool/opentool_hub_skill_install_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('persists installed skill sha256 records', () async {
    final tempDir = await Directory.systemTemp.createTemp('skill-install');
    addTearDown(() async {
      OpenToolHubSkillInstallStore.settingsPathOverride = null;
      await tempDir.delete(recursive: true);
    });
    OpenToolHubSkillInstallStore.settingsPathOverride =
        '${tempDir.path}${Platform.pathSeparator}opentool_settings.json';

    await OpenToolHubSkillInstallStore.saveRecord(
      namespace: 'opentool',
      name: 'hub-release-check',
      version: '1.0.0',
      sha256: 'abc123',
    );

    final loaded = await OpenToolHubSkillInstallStore.load();
    expect(loaded['opentool/hub-release-check/1.0.0'], 'abc123');
  });
}
