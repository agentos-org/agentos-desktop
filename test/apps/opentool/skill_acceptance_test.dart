import 'dart:io';
import 'dart:typed_data';

import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/services/opentool/opentool_daemon_facade.dart';
import 'package:agentos_desktop/services/opentool/npx_launcher.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_client.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_install_store.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Automated coverage for docs/hub_skill_+_desktop_skill.md D-6.
void main() {
  setUp(() => Get.testMode = true);

  test('does not run npx when installArgv is missing', () async {
    final npx = _CountingNpxLauncher();
    final client = _FixedSkillClient(
      detail: OpenToolHubSkill(
        namespace: 'opentool',
        name: 'demo',
        title: 'Demo',
        description: OpenToolHubSkillDescription(),
        skillName: 'demo',
        versions: [
          OpenToolHubSkillRelease(
            version: '1.0.0',
            sha256: 'abc',
            source: OpenToolHubSkillSource(),
            downloadUrl: '/download',
            installCommand: 'npx skills add',
            installArgv: const [],
          ),
        ],
      ),
    );
    final controller = _AcceptanceController(
      skillClient: client,
      npxLauncher: npx,
    );

    final ok = await controller.installSkill('opentool', 'demo', '1.0.0');

    expect(ok, isFalse);
    expect(npx.runs, 0);
    expect(client.downloadCalls, 0);
  });

  test('does not run npx when sha256 verification fails', () async {
    final archive = Uint8List.fromList([9, 8, 7]);
    final npx = _CountingNpxLauncher();
    final client = _FixedSkillClient(
      detail: _skillDetailWithArgv(sha256: 'expected-not-matching'),
      downloadBytes: archive,
    );
    final controller = _AcceptanceController(
      skillClient: client,
      npxLauncher: npx,
    );

    final ok = await controller.installSkill(
      'opentool',
      'hub-release-check',
      '1.0.0',
    );

    expect(ok, isFalse);
    expect(client.downloadCalls, 1);
    expect(npx.runs, 0);
  });

  test('restores installed UI state after app controller init', () async {
    final tempDir = await Directory.systemTemp.createTemp('skill-acceptance');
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
      sha256: 'persisted',
    );

    final controller = _AcceptanceController();
    await controller.reloadInstalledHubSkills();

    expect(
      controller.isHubSkillInstalled(
        namespace: 'opentool',
        name: 'hub-release-check',
        version: '1.0.0',
        sha256: 'persisted',
      ),
      isTrue,
    );
    expect(
      controller.isHubSkillInstalled(
        namespace: 'opentool',
        name: 'hub-release-check',
        version: '1.0.0',
        sha256: 'other',
      ),
      isFalse,
    );
  });

  test('tab index keeps Skill, MCP, App Tools, then Settings', () {
    expect(OpenToolTabIndex.hub, 2);
    expect(OpenToolTabIndex.skills, 3);
    expect(OpenToolTabIndex.mcp, 4);
    expect(OpenToolTabIndex.appTools, 5);
    expect(OpenToolTabIndex.settings, 6);
  });
}

OpenToolHubSkill _skillDetailWithArgv({required String sha256}) =>
    OpenToolHubSkill(
      namespace: 'opentool',
      name: 'hub-release-check',
      title: 'Hub Release Check',
      description: OpenToolHubSkillDescription(),
      skillName: 'hub-release-check',
      versions: [
        OpenToolHubSkillRelease(
          version: '1.0.0',
          sha256: sha256,
          source: OpenToolHubSkillSource(),
          downloadUrl:
              '/v1/skills/opentool/hub-release-check/versions/1.0.0/download',
          installArgv: const [
            'npx',
            'skills@1.7.6',
            'add',
            'https://hub.example/download',
            '--agent',
            'cursor',
            '--skill',
            'hub-release-check',
            '--copy',
            '--yes',
          ],
        ),
      ],
    );

class _AcceptanceController extends OpenToolController {
  _AcceptanceController({super.skillClient, super.npxLauncher})
    : super(facade: _NoopFacade());

  @override
  Uri? get hubOrigin => Uri.parse('https://hub.example');

  @override
  void onInit() {}
}

class _NoopFacade extends OpenToolDaemonFacade {
  @override
  Future<void> cancelPull() async {}
}

class _CountingNpxLauncher extends NpxLauncher {
  _CountingNpxLauncher() : super(timeout: const Duration(seconds: 1));

  var runs = 0;

  @override
  Future<int> runSkillInstallArgv(List<String> installArgv) async {
    runs++;
    return 0;
  }

  @override
  Future<String> resolveNpxExecutable() async => 'npx';
}

class _FixedSkillClient extends OpenToolHubSkillClient {
  _FixedSkillClient({required this.detail, this.downloadBytes})
    : super(origin: Uri.parse('https://hub.example'));

  final OpenToolHubSkill detail;
  final Uint8List? downloadBytes;
  var downloadCalls = 0;

  @override
  Future<OpenToolHubSkill> getSkill(String namespace, String name) async =>
      detail;

  @override
  Future<Uint8List> downloadSkill(String downloadUrl) async {
    downloadCalls++;
    return downloadBytes ?? Uint8List.fromList([1, 2, 3]);
  }
}
