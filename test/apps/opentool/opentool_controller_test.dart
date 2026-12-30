import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/services/opentool/opentool_daemon_facade.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_client.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_models.dart';
import 'package:agentos_desktop/services/opentool/npx_launcher.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_client.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_install_store.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:opentool_daemon/opentool_daemon_client.dart'
    show ServerArtifactDto, ServerCapabilitiesDto, ServerSourceDto, VersionDto;

void main() {
  testWidgets('shows existing servers before builtin reconcile completes', (
    tester,
  ) async {
    Get.testMode = true;
    final reconcile = Completer<bool>();
    final facade = _FakeFacade();
    final controller = Get.put(
      OpenToolController(facade: facade, builtinSync: () => reconcile.future),
    );

    await tester.pump();
    expect(facade.listServersCalls, 1);
    expect(controller.servers.map((server) => server.id), ['existing']);
    expect(reconcile.isCompleted, isFalse);

    reconcile.complete(true);
    await tester.pump();
    await tester.pump();
    expect(facade.listServersCalls, 2);

    await Get.delete<OpenToolController>();
  });

  testWidgets('refreshes tools from lifecycle events', (tester) async {
    Get.testMode = true;
    final facade = _FakeFacade(toolEventsEnabled: true);
    Get.put(OpenToolController(facade: facade, builtinSync: () async => true));

    await tester.pump();
    await tester.pump();
    expect(facade.watchToolChangesCalls, 1);
    expect(facade.listToolsCalls, 1);

    facade.toolEvents.add(null);
    await tester.pump(const Duration(milliseconds: 250));
    expect(facade.listToolsCalls, 2);

    await Get.delete<OpenToolController>();
    await facade.toolEvents.close();
  });

  test('recognizes only the exact local Hub artifact as locally available', () {
    final controller = OpenToolController();
    controller.servers.add(
      OpenToolServerDto(
        id: 'hub-file',
        alias: 'hub-file',
        registry: 'https://hub.example',
        namespace: 'litevar',
        version: '1.2.3',
        name: 'file',
        source: ServerSourceDto(
          kind: 'hub',
          registry: 'https://HUB.EXAMPLE/',
          namespace: 'litevar',
          name: 'file',
          version: '1.2.3',
        ),
        artifact: ServerArtifactDto(digest: 'sha256:local', referenceCount: 1),
      ),
    );
    const tool = OpenToolHubTool(
      registry: 'https://hub.example',
      namespace: 'litevar',
      name: 'file',
      description: '',
      versions: [
        OpenToolHubVersion(
          version: '1.2.3',
          artifacts: [
            OpenToolHubArtifact(
              platform: OpenToolHubPlatform(os: '', arch: '', abi: ''),
              digest: 'sha256:local',
            ),
          ],
        ),
      ],
    );

    expect(controller.isHubVersionLocal(tool, '1.2.3'), isTrue);
    expect(controller.isHubVersionLocal(tool, '1.2.4'), isFalse);
    expect(
      controller.isHubVersionLocal(
        const OpenToolHubTool(
          registry: 'https://hub.example',
          namespace: 'litevar',
          name: 'file',
          description: '',
          versions: [
            OpenToolHubVersion(
              version: '1.2.3',
              artifacts: [
                OpenToolHubArtifact(
                  platform: OpenToolHubPlatform(os: '', arch: '', abi: ''),
                  digest: 'sha256:different',
                ),
              ],
            ),
          ],
        ),
        '1.2.3',
      ),
      isFalse,
    );
  });

  test('blocks broken Tools and Tools backed by unavailable Servers', () {
    final controller = OpenToolController();
    controller.servers.add(
      OpenToolServerDto(
        id: 'retired-server',
        alias: 'retired-server',
        registry: '',
        namespace: 'local',
        version: '1.0.0',
        name: 'retired',
        state: 'retired',
        capabilities: ServerCapabilitiesDto(canRun: true, canRemove: true),
      ),
    );
    final unavailable = ToolDto(
      id: 'unavailable',
      alias: 'unavailable',
      host: '',
      port: 0,
      status: 'stopped',
      serverId: 'retired-server',
      contentState: 'current',
    );
    final broken = ToolDto(
      id: 'broken',
      alias: 'broken',
      host: '',
      port: 0,
      status: 'stopped',
      contentState: 'broken',
    );

    expect(controller.canStartTool(unavailable), isFalse);
    expect(controller.canStartTool(broken), isFalse);
  });

  test('selects only Servers visible under the active source filter', () {
    final controller = OpenToolController();
    controller.servers.assignAll([
      _server(id: 'hub-server', source: 'hub'),
      _server(id: 'import-server', source: 'import'),
    ]);

    controller.setServerSourceFilter('hub');
    controller.selectAllServers();
    expect(controller.selectedServerIds, {'hub-server'});
    expect(controller.allServersSelected, isTrue);

    controller.setServerSourceFilter('import');
    expect(controller.selectedServerIds, isEmpty);
    expect(controller.allServersSelected, isFalse);
    controller.selectAllServers();
    expect(controller.selectedServerIds, {'import-server'});
  });

  test('shows only builtin Servers owned by the current host', () {
    final controller = OpenToolController();
    controller.servers.assignAll([
      _server(
        id: 'desktop-builtin',
        source: 'builtin',
        builtinBundleFamily: 'agentos-desktop',
      ),
      _server(
        id: 'embedded-builtin',
        source: 'builtin',
        builtinBundleFamily: 'agentos-embedded',
      ),
      _server(
        id: 'retired-desktop-builtin',
        source: 'builtin',
        builtinBundleFamily: 'agentos-desktop',
        state: 'retired',
      ),
      _server(id: 'legacy-builtin', source: 'builtin'),
      _server(id: 'import-server', source: 'import'),
      _server(id: 'hub-server', source: 'hub'),
    ]);

    expect(
      controller.filteredServers.map((server) => server.id),
      containsAll([
        'desktop-builtin',
        'legacy-builtin',
        'import-server',
        'hub-server',
      ]),
    );
    expect(
      controller.filteredServers.map((server) => server.id),
      isNot(contains('embedded-builtin')),
    );
    expect(
      controller.filteredServers.map((server) => server.id),
      isNot(contains('retired-desktop-builtin')),
    );
    expect(controller.hostServers.length, 4);
    expect(
      controller.servers.map((server) => server.id),
      contains('embedded-builtin'),
    );
  });

  test('excludes foreign builtin Servers from source-filter selection', () {
    final controller = OpenToolController();
    controller.servers.assignAll([
      _server(
        id: 'desktop-builtin',
        source: 'builtin',
        builtinBundleFamily: 'agentos-desktop',
      ),
      _server(
        id: 'embedded-builtin',
        source: 'builtin',
        builtinBundleFamily: 'agentos-embedded',
      ),
    ]);

    controller.setServerSourceFilter('builtin');
    controller.selectAllServers();

    expect(controller.selectedServerIds, {'desktop-builtin'});
    expect(controller.allServersSelected, isTrue);
  });

  test(
    'returns import errors without showing a duplicate page banner',
    () async {
      final controller = OpenToolController(facade: _ImportFailureFacade());

      final result = await controller.importServer('/tmp/windows-server.ots');

      expect(result.success, isFalse);
      expect(result.isPlatformMismatch, isTrue);
      expect(controller.errorMessage.value, isEmpty);
    },
  );

  test('sorts running Servers first, available Servers newest first, and hides retired Servers', () {
    final controller = OpenToolController();
    controller.servers.assignAll([
      _server(
        id: 'unavailable-new',
        source: 'import',
        createdAt: DateTime.utc(2026, 4),
        canRun: false,
      ),
      _server(
        id: 'available-old',
        source: 'import',
        createdAt: DateTime.utc(2026, 1),
      ),
      _server(
        id: 'running-old',
        source: 'import',
        createdAt: DateTime.utc(2025, 1),
      ),
      _server(
        id: 'unavailable-old',
        source: 'import',
        createdAt: DateTime.utc(2026, 2),
        state: 'retired',
      ),
      _server(
        id: 'available-new',
        source: 'import',
        createdAt: DateTime.utc(2026, 3),
      ),
    ]);
    controller.tools.assignAll([
      ToolDto(
        id: 'stopped-tool',
        alias: 'stopped-tool',
        host: '127.0.0.1',
        port: 3000,
        status: 'stopped',
        serverId: 'available-old',
      ),
      ToolDto(
        id: 'running-tool',
        alias: 'running-tool',
        host: '127.0.0.1',
        port: 3001,
        status: 'running',
        serverId: 'running-old',
      ),
    ]);

    expect(controller.filteredServers.map((server) => server.id), [
      'running-old',
      'available-new',
      'available-old',
      'unavailable-new',
    ]);
  });

  test('installs a skill after zip verification and persists installed state', () async {
    Get.testMode = true;
    final tempDir = await Directory.systemTemp.createTemp('skill-install');
    addTearDown(() async {
      OpenToolHubSkillInstallStore.settingsPathOverride = null;
      await tempDir.delete(recursive: true);
    });
    OpenToolHubSkillInstallStore.settingsPathOverride =
        '${tempDir.path}${Platform.pathSeparator}opentool_settings.json';

    final archive = Uint8List.fromList([1, 2, 3, 4]);
    final digest = sha256.convert(archive).toString();
    final client = _QueuedSkillClient()
      ..skillDetails['opentool/hub-release-check'] = OpenToolHubSkill(
        namespace: 'opentool',
        name: 'hub-release-check',
        title: 'Hub Release Check',
        description: OpenToolHubSkillDescription(),
        skillName: 'hub-release-check',
        versions: [
          OpenToolHubSkillRelease(
            version: '1.0.0',
            sha256: digest,
            source: OpenToolHubSkillSource(),
            downloadUrl:
                '/v1/skills/opentool/hub-release-check/versions/1.0.0/download',
            installArgv: [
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
      )
      ..nextDownload = archive;
    final controller = _HubTestController(
      facade: _FakeFacade(),
      skillClient: client,
      npxLauncher: _FakeNpxLauncher(),
    );

    final installed = await controller.installSkill(
      'opentool',
      'hub-release-check',
      '1.0.0',
    );

    expect(installed, isTrue);
    expect(client.downloadCalls, 1);
    expect(
      controller.isHubSkillInstalled(
        namespace: 'opentool',
        name: 'hub-release-check',
        version: '1.0.0',
        sha256: digest,
      ),
      isTrue,
    );
    final reloaded = await OpenToolHubSkillInstallStore.load();
    expect(reloaded['opentool/hub-release-check/1.0.0'], digest);
  });

  test('rejects skill zip save when sha256 does not match', () async {
    Get.testMode = true;
    final client = _QueuedSkillClient();
    final controller = _HubTestController(
      facade: _FakeFacade(),
      skillClient: client,
    );
    controller.selectedSkill.value = OpenToolHubSkill(
      namespace: 'opentool',
      name: 'hub-release-check',
      title: 'Hub Release Check',
      description: const OpenToolHubSkillDescription(),
      skillName: 'hub-release-check',
      versions: const [
        OpenToolHubSkillRelease(
          version: '1.0.0',
          sha256: 'deadbeef',
          source: OpenToolHubSkillSource(),
          downloadUrl:
              '/v1/skills/opentool/hub-release-check/versions/1.0.0/download',
        ),
      ],
    );
    controller.selectedSkillVersion.value = '1.0.0';
    client.nextDownload = [0, 1, 2, 3];

    await controller.downloadActiveSkillZip();

    expect(client.downloadCalls, 1);
    expect(controller.skillError.value, isNotEmpty);
    expect(controller.isDownloadingSkillZip.value, isFalse);
  });

  test(
    'keeps the latest Skill catalog when requests finish out of order',
    () async {
      final client = _QueuedSkillClient();
      final controller = _HubTestController(
        facade: _FakeFacade(),
        skillClient: client,
      );

      controller.skillQuery.value = 'old';
      final oldRequest = controller.refreshSkills();
      controller.skillQuery.value = 'new';
      final newRequest = controller.refreshSkills();

      client.listRequests[1].complete(_skillSummaries('new'));
      await newRequest;
      client.listRequests[0].complete(_skillSummaries('old'));
      await oldRequest;

      expect(controller.skills.single.name, 'new');
      expect(controller.isLoadingSkills.value, isFalse);
    },
  );

  test(
    'keeps the latest Hub catalog when requests finish out of order',
    () async {
      final client = _QueuedHubClient();
      final controller = _HubTestController(
        facade: _FakeFacade(),
        hubClient: client,
      );

      controller.hubQuery.value = 'old';
      final oldRequest = controller.refreshHub();
      controller.hubQuery.value = 'new';
      final newRequest = controller.refreshHub();

      client.catalogRequests[1].complete(_catalog('new'));
      await newRequest;
      client.catalogRequests[0].complete(_catalog('old'));
      await oldRequest;

      expect(controller.hubTools.single.name, 'new');
      expect(controller.isLoadingHub.value, isFalse);
    },
  );

  test('filters the Hub catalog and versions for the current device', () async {
    const target = OpenToolHubPlatform(os: 'macos', arch: 'arm64', abi: '');
    final client = _QueuedHubClient();
    final controller = _HubTestController(
      facade: _FakeFacade(),
      hubClient: client,
      hubTarget: target,
    );

    final refresh = controller.refreshHub();
    expect(client.catalogTargets.single, (os: 'macos', arch: 'arm64'));
    client.catalogRequests.single.complete(_catalog('file'));
    await refresh;

    const tool = OpenToolHubTool(
      namespace: 'litevar',
      name: 'file',
      description: '',
      versions: [
        OpenToolHubVersion(
          version: '1.0.0',
          artifacts: [
            OpenToolHubArtifact(
              platform: OpenToolHubPlatform(
                os: 'macos',
                arch: 'arm64',
                abi: 'native',
              ),
              digest: 'sha256:mac',
            ),
          ],
        ),
        OpenToolHubVersion(
          version: '2.0.0',
          artifacts: [
            OpenToolHubArtifact(
              platform: OpenToolHubPlatform(
                os: 'windows',
                arch: 'x64',
                abi: 'native',
              ),
              digest: 'sha256:windows',
            ),
          ],
        ),
      ],
    );
    expect(
      controller.compatibleHubVersions(tool).map((version) => version.version),
      ['1.0.0'],
    );
  });

  test('keeps all Hub categories after applying a category filter', () async {
    final client = _QueuedHubClient();
    final controller = _HubTestController(
      facade: _FakeFacade(),
      hubClient: client,
    );

    controller.ensureHubCategories('zh-CN');
    client.categoryRequests.single.complete(const [
      OpenToolHubCategory(
        slug: 'developer-tools',
        name: '开发工具',
        description: '',
        sortOrder: 10,
      ),
      OpenToolHubCategory(
        slug: 'productivity',
        name: '效率与协作',
        description: '',
        sortOrder: 70,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    controller.setHubCategory('developer-tools');
    client.catalogRequests.single.complete(
      OpenToolHubCatalog(
        items: const [
          OpenToolHubTool(
            namespace: 'litevar',
            name: 'file',
            description: '',
            categories: ['developer-tools'],
            versions: [],
          ),
        ],
        page: 1,
        pageSize: 20,
        total: 1,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(controller.hubCategory.value, 'developer-tools');
    expect(controller.hubCategories.map((category) => category.slug), [
      'developer-tools',
      'productivity',
    ]);
    expect(controller.hubCategoryLabel('productivity'), '效率与协作');
  });

  test(
    'keeps the latest Hub detail when selections finish out of order',
    () async {
      final client = _QueuedHubClient();
      final controller = _HubTestController(
        facade: _FakeFacade(),
        hubClient: client,
      );
      const oldTool = OpenToolHubTool(
        namespace: 'litevar',
        name: 'old',
        description: '',
        versions: [],
      );
      const newTool = OpenToolHubTool(
        namespace: 'litevar',
        name: 'new',
        description: '',
        versions: [],
      );

      final oldRequest = controller.selectHubTool(oldTool);
      final newRequest = controller.selectHubTool(newTool);
      client.detailRequests['litevar/new']!.complete(newTool);
      await newRequest;
      client.detailRequests['litevar/old']!.complete(oldTool);
      await oldRequest;

      expect(controller.selectedHubTool.value?.identity, 'litevar/new');
      expect(controller.isLoadingHubDetail.value, isFalse);
    },
  );

  test('closing Hub detail invalidates its pending request', () async {
    final client = _QueuedHubClient();
    final controller = _HubTestController(
      facade: _FakeFacade(),
      hubClient: client,
    );
    const tool = OpenToolHubTool(
      namespace: 'litevar',
      name: 'file',
      description: '',
      versions: [],
    );

    final request = controller.selectHubTool(tool);
    controller.clearSelectedHubTool();
    client.detailRequests['litevar/file']!.complete(tool);
    await request;

    expect(controller.selectedHubTool.value, isNull);
    expect(controller.isLoadingHubDetail.value, isFalse);
  });

  test(
    'opens the existing running Tool instead of running its Server again',
    () async {
      final facade = _BatchFacade();
      final controller = OpenToolController(facade: facade);
      controller.servers.add(
        OpenToolServerDto(
          id: 'server-1',
          alias: 'server-1',
          registry: '',
          namespace: 'local',
          version: '1.0.0',
          name: 'server',
          state: 'available',
          capabilities: ServerCapabilitiesDto(canRun: true, canRemove: true),
        ),
      );
      controller.tools.add(
        ToolDto(
          id: 'running-tool',
          alias: 'running-tool',
          host: '127.0.0.1',
          port: 3000,
          status: 'running',
          serverId: 'server-1',
        ),
      );
      controller.selectedTabIndex.value = OpenToolTabIndex.servers;

      expect(await controller.runServer('server-1'), isTrue);
      expect(facade.createdServerIds, isEmpty);
      expect(controller.selectedTabIndex.value, OpenToolTabIndex.tools);
      expect(controller.viewRunningToolForServer('server-2'), isFalse);
    },
  );

  test('batch-running Servers returns to the Tools tab', () async {
    final facade = _BatchFacade();
    final controller = OpenToolController(facade: facade);
    controller.isDaemonConnected.value = true;
    controller.servers.add(
      OpenToolServerDto(
        id: 'server-1',
        alias: 'server-1',
        registry: '',
        namespace: 'local',
        version: '1.0.0',
        name: 'server',
        state: 'available',
        capabilities: ServerCapabilitiesDto(canRun: true, canRemove: true),
      ),
    );
    controller.selectedServerIds.add('server-1');
    controller.selectedTabIndex.value = OpenToolTabIndex.servers;

    final failed = await controller.batchRunServers();

    expect(failed, 0);
    expect(facade.createdServerIds, ['server-1']);
    expect(controller.selectedTabIndex.value, OpenToolTabIndex.tools);
  });

  test('keeps a successful Hub pull terminal state', () async {
    final facade = _PullFacade();
    final controller = _HubTestController(facade: facade);
    controller.isDaemonConnected.value = true;
    const tool = OpenToolHubTool(
      namespace: 'litevar',
      name: 'file',
      description: '',
      versions: [OpenToolHubVersion(version: '1.0.0')],
    );

    expect(await controller.pullHubTool(tool, '1.0.0'), isTrue);
    expect(controller.pullState.value?.status, OpenToolPullStatus.ready);
    expect(controller.pullState.value?.server?.id, 'pulled');
  });

  test('pulls an explicitly selected deprecated Hub version', () async {
    final facade = _PullFacade();
    final controller = _HubTestController(facade: facade);
    const tool = OpenToolHubTool(
      namespace: 'litevar',
      name: 'file',
      description: '',
      versions: [OpenToolHubVersion(version: '0.9.0', status: 'deprecated')],
    );

    expect(await controller.pullHubTool(tool, '0.9.0'), isTrue);
    expect(controller.pullState.value?.status, OpenToolPullStatus.ready);
    expect(controller.pullState.value?.version, '0.9.0');
  });

  test(
    'continues rejecting an explicitly selected yanked Hub version',
    () async {
      final controller = _HubTestController(facade: _PullFacade());
      const tool = OpenToolHubTool(
        namespace: 'litevar',
        name: 'file',
        description: '',
        versions: [OpenToolHubVersion(version: '0.8.0', status: 'yanked')],
      );

      expect(await controller.pullHubTool(tool, '0.8.0'), isFalse);
      expect(controller.pullState.value?.error?.code, 'TOOL_VERSION_YANKED');
    },
  );

  test(
    'stays in Hub while running a pulled Server, then opens Tools',
    () async {
      final facade = _DelayedRunFacade();
      final controller = OpenToolController(facade: facade);
      final server = OpenToolServerDto(
        id: 'pulled',
        alias: 'pulled',
        registry: 'https://hub.example',
        namespace: 'litevar',
        version: '1.0.0',
        name: 'file',
        state: 'available',
        capabilities: ServerCapabilitiesDto(canRun: true, canRemove: true),
      );
      controller.servers.add(server);
      controller.pullState.value = OpenToolPullState(
        toolIdentity: 'litevar/file',
        version: '1.0.0',
        status: OpenToolPullStatus.ready,
        stage: 'ready',
        percent: 100,
        server: server,
      );
      controller.selectedTabIndex.value = OpenToolTabIndex.hub;

      final running = controller.runPulledServer();
      expect(controller.selectedTabIndex.value, OpenToolTabIndex.hub);
      expect(controller.isRunningPulledServer.value, isTrue);

      facade.createCompleter.complete(
        ToolDto(
          id: 'tool-pulled',
          alias: 'tool-pulled',
          host: '127.0.0.1',
          port: 3000,
          status: 'running',
          serverId: 'pulled',
        ),
      );
      expect(await running, isTrue);
      expect(controller.selectedTabIndex.value, OpenToolTabIndex.tools);
      expect(controller.isRunningPulledServer.value, isFalse);
      expect(controller.pullState.value, isNull);
    },
  );

  test('keeps a failed pulled Server run in Hub for retry', () async {
    final facade = _FailingRunFacade();
    final controller = OpenToolController(facade: facade);
    final server = OpenToolServerDto(
      id: 'pulled',
      alias: 'pulled',
      registry: 'https://hub.example',
      namespace: 'litevar',
      version: '1.0.0',
      name: 'file',
      state: 'available',
      capabilities: ServerCapabilitiesDto(canRun: true, canRemove: true),
    );
    controller.servers.add(server);
    controller.pullState.value = OpenToolPullState(
      toolIdentity: 'litevar/file',
      version: '1.0.0',
      status: OpenToolPullStatus.ready,
      stage: 'ready',
      percent: 100,
      server: server,
    );
    controller.selectedTabIndex.value = OpenToolTabIndex.hub;

    expect(await controller.runPulledServer(), isFalse);
    expect(controller.selectedTabIndex.value, OpenToolTabIndex.hub);
    expect(controller.pullState.value?.server?.id, 'pulled');
    expect(controller.isRunningPulledServer.value, isFalse);

    expect(await controller.runPulledServer(), isFalse);
    expect(facade.attempts, 2);
  });
}

class _BatchFacade extends OpenToolDaemonFacade {
  final createdServerIds = <String>[];

  @override
  Future<ToolDto> createTool(String serverId) async {
    createdServerIds.add(serverId);
    return ToolDto(
      id: 'tool-$serverId',
      alias: 'tool-$serverId',
      host: '127.0.0.1',
      port: 3000,
      status: 'running',
      serverId: serverId,
    );
  }

  @override
  Future<List<ToolDto>> listTools({required bool all}) async => const [];
}

class _ImportFailureFacade extends OpenToolDaemonFacade {
  @override
  Future<OpenToolServerDto> importServer(String path) {
    throw const OpenToolOperationError(
      code: 'PLATFORM_MISMATCH',
      message: 'Windows Server is not compatible with macOS',
    );
  }
}

class _DelayedRunFacade extends OpenToolDaemonFacade {
  final createCompleter = Completer<ToolDto>();

  @override
  Future<ToolDto> createTool(String serverId) => createCompleter.future;

  @override
  Future<List<ToolDto>> listTools({required bool all}) async => const [];
}

class _FailingRunFacade extends OpenToolDaemonFacade {
  int attempts = 0;

  @override
  Future<ToolDto> createTool(String serverId) async {
    attempts++;
    throw StateError('run failed');
  }

  @override
  Future<List<ToolDto>> listTools({required bool all}) async => const [];
}

class _PullFacade extends OpenToolDaemonFacade {
  late final pulled = OpenToolServerDto(
    id: 'pulled',
    alias: 'pulled',
    registry: 'https://hub.example',
    namespace: 'litevar',
    version: '1.0.0',
    name: 'file',
  );

  @override
  Future<OpenToolServerDto?> pull({
    required Uri registry,
    required String namespace,
    required String name,
    required String version,
    required void Function(OpenToolPullProgress progress) onProgress,
  }) async {
    onProgress(
      const OpenToolPullProgress(
        stage: 'downloading',
        percent: 50,
        downloadedBytes: 50,
        totalBytes: 100,
      ),
    );
    return pulled;
  }

  @override
  Future<List<OpenToolServerDto>> listServers() async => [pulled];
}

class _HubTestController extends OpenToolController {
  _HubTestController({
    required super.facade,
    super.hubClient,
    super.skillClient,
    super.npxLauncher,
    super.hubTarget,
  });

  @override
  Uri get hubOrigin => Uri.parse('https://hub.example');
}

class _FakeNpxLauncher extends NpxLauncher {
  _FakeNpxLauncher() : super(timeout: const Duration(seconds: 5));

  @override
  Future<int> runSkillInstallArgv(List<String> installArgv) async => 0;

  @override
  Future<String> resolveNpxExecutable() async => 'npx';
}

class _QueuedSkillClient extends OpenToolHubSkillClient {
  _QueuedSkillClient() : super(origin: Uri.parse('https://hub.example'));

  final listRequests = <Completer<List<OpenToolHubSkillSummary>>>[];
  final skillDetails = <String, OpenToolHubSkill>{};
  var downloadCalls = 0;
  List<int> nextDownload = const [];

  @override
  Future<List<OpenToolHubSkillSummary>> listSkills({String? query}) {
    final request = Completer<List<OpenToolHubSkillSummary>>();
    listRequests.add(request);
    return request.future;
  }

  @override
  Future<OpenToolHubSkill> getSkill(String namespace, String name) async {
    final detail = skillDetails['$namespace/$name'];
    if (detail == null) {
      throw const OpenToolHubException('SKILL_NOT_FOUND', 'missing');
    }
    return detail;
  }

  @override
  Future<Uint8List> downloadSkill(String downloadUrl) async {
    downloadCalls++;
    return Uint8List.fromList(nextDownload);
  }
}

List<OpenToolHubSkillSummary> _skillSummaries(String name) => [
  OpenToolHubSkillSummary(
    namespace: 'opentool',
    name: name,
    title: name,
    description: OpenToolHubSkillDescription(en: name),
  ),
];

class _QueuedHubClient extends OpenToolHubClient {
  _QueuedHubClient() : super(origin: Uri.parse('https://hub.example'));

  final catalogRequests = <Completer<OpenToolHubCatalog>>[];
  final catalogTargets = <({String? os, String? arch})>[];
  final categoryRequests = <Completer<List<OpenToolHubCategory>>>[];
  final detailRequests = <String, Completer<OpenToolHubTool>>{};

  @override
  Future<OpenToolHubCatalog> listTools({
    String? query,
    String? category,
    String? os,
    String? arch,
    int page = 1,
    int pageSize = 20,
  }) {
    final request = Completer<OpenToolHubCatalog>();
    catalogRequests.add(request);
    catalogTargets.add((os: os, arch: arch));
    return request.future;
  }

  @override
  Future<OpenToolHubTool> getTool(String namespace, String name) {
    final request = Completer<OpenToolHubTool>();
    detailRequests['$namespace/$name'] = request;
    return request.future;
  }

  @override
  Future<List<OpenToolHubCategory>> listCategories({required String locale}) {
    final request = Completer<List<OpenToolHubCategory>>();
    categoryRequests.add(request);
    return request.future;
  }
}

OpenToolHubCatalog _catalog(String name) => OpenToolHubCatalog(
  items: [
    OpenToolHubTool(
      namespace: 'litevar',
      name: name,
      description: '',
      versions: const [],
    ),
  ],
  page: 1,
  pageSize: 20,
  total: 1,
);

OpenToolServerDto _server({
  required String id,
  required String source,
  DateTime? createdAt,
  bool canRun = true,
  String state = 'available',
  String? builtinBundleFamily,
}) => OpenToolServerDto(
  id: id,
  alias: id,
  registry: '',
  namespace: 'local',
  version: '1.0.0',
  name: id,
  createdAt: createdAt,
  state: state,
  capabilities: ServerCapabilitiesDto(canRun: canRun, canRemove: true),
  source: ServerSourceDto(
    kind: source,
    namespace: 'local',
    name: id,
    version: '1.0.0',
    builtinBundleFamily: builtinBundleFamily,
  ),
);

class _FakeFacade extends OpenToolDaemonFacade {
  _FakeFacade({this.toolEventsEnabled = false});

  final bool toolEventsEnabled;
  final toolEvents = StreamController<void>.broadcast();
  var listServersCalls = 0;
  var listToolsCalls = 0;
  var watchToolChangesCalls = 0;

  @override
  Future<OpenToolDaemonStatus> probe() async => OpenToolDaemonStatus(
    mode: OpenToolDaemonMode.ready,
    version: VersionDto(
      name: 'OpenTool Daemon',
      version: '0.5.0',
      capabilities: [
        'artifactRegistryV2',
        'builtinReconcileV1',
        if (toolEventsEnabled) 'toolEventsV1',
      ],
    ),
  );

  @override
  Future<List<OpenToolServerDto>> listServers() async {
    listServersCalls++;
    return [
      OpenToolServerDto(
        id: 'existing',
        alias: 'existing',
        registry: '',
        namespace: 'local',
        version: '1.0.0',
        name: 'existing',
      ),
    ];
  }

  @override
  Future<List<ToolDto>> listTools({required bool all}) async {
    listToolsCalls++;
    return const [];
  }

  @override
  Future<Stream<void>> watchToolChanges() async {
    watchToolChangesCalls++;
    return toolEvents.stream;
  }

  @override
  Future<void> cancelPull() async {}
}
