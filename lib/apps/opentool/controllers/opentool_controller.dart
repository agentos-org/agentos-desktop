import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, debugPrint;
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show BuildContext;
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:opentool_daemon/opentool_daemon_client.dart';
import 'package:opentool_dart/opentool_client.dart';

import '../../../services/opentool/opentool_builtin_sync.dart';
import '../../../services/opentool/opentool_daemon_facade.dart';
import '../../../services/opentool/opentool_hub_client.dart';
import '../../../services/opentool/opentool_hub_models.dart';
import '../../../services/opentool/npx_launcher.dart';
import '../../../services/mcp/mcp_instance_registry.dart';
import '../../../services/mcp/mcp_instance_secrets.dart';
import '../../../services/mcp/mcp_agent_runtime_tier.dart';
import '../../../services/mcp/mcp_liteagent_export.dart';
import '../../../services/mcp/mcp_probe_result.dart';
import '../../../services/mcp/mcp_supervisor.dart';
import '../../liteagent/models/agent_model.dart';
import '../../liteagent/services/liteagent_api_service.dart';
import '../widgets/mcp_liteagent_export_dialog.dart';
import '../../../services/opentool/opentool_hub_mcp_client.dart';
import '../../../services/opentool/opentool_hub_mcp_models.dart';
import '../../../services/opentool/opentool_hub_skill_client.dart';
import '../../../services/opentool/opentool_hub_skill_install_store.dart';
import '../../../services/opentool/opentool_hub_skill_models.dart';
import '../../../services/system/env_config_service.dart';
import '../../../services/system/notification_service.dart';
import '../opentool_error_localization.dart';
import '../extensions/opentool_dto_extensions.dart';

export 'package:opentool_daemon/opentool_daemon_client.dart'
    show OpenToolServerDto, ToolDto;
export 'package:opentool_dart/opentool_client.dart' show FunctionModel;

export '../extensions/opentool_dto_extensions.dart';

class ImportServerResult {
  const ImportServerResult.success() : success = true, error = null;
  const ImportServerResult.failure(this.error) : success = false;

  final bool success;
  final OpenToolOperationError? error;

  bool get isPlatformMismatch =>
      error?.code == 'SYSTEM_MISMATCH' || error?.code == 'PLATFORM_MISMATCH';
}

class DeleteServerResult {
  const DeleteServerResult.success({required this.artifactRemoved})
    : success = true,
      error = null;
  const DeleteServerResult.failure(this.error)
    : success = false,
      artifactRemoved = false;

  final bool success;
  final bool artifactRemoved;
  final OpenToolOperationError? error;
}

abstract final class OpenToolTabIndex {
  static const tools = 0;
  static const servers = 1;
  static const hub = 2;
  static const skills = 3;
  static const mcp = 4;
  static const appTools = 5;
  static const settings = 6;
}

enum OpenToolPullStatus { pulling, ready, cancelled, error }

class OpenToolPullState {
  const OpenToolPullState({
    required this.toolIdentity,
    required this.version,
    required this.status,
    required this.stage,
    this.percent = 0,
    this.downloadedBytes,
    this.totalBytes,
    this.server,
    this.error,
  });

  final String toolIdentity;
  final String version;
  final OpenToolPullStatus status;
  final String stage;
  final int percent;
  final int? downloadedBytes;
  final int? totalBytes;
  final OpenToolServerDto? server;
  final OpenToolOperationError? error;

  bool get isPulling => status == OpenToolPullStatus.pulling;
}

class OpenToolController extends GetxController {
  OpenToolController({
    OpenToolDaemonFacade? facade,
    Future<bool> Function()? builtinSync,
    OpenToolHubClient? hubClient,
    OpenToolHubSkillClient? skillClient,
    OpenToolHubMcpClient? mcpClient,
    NpxLauncher? npxLauncher,
    OpenToolHubPlatform? hubTarget,
  }) : facade = facade ?? OpenToolDaemonFacade(),
       _builtinSync = builtinSync,
       _hubClient = hubClient,
       _skillClient = skillClient,
       _mcpClient = mcpClient,
       _npxLauncher = npxLauncher ?? const NpxLauncher(),
       hubTarget = hubTarget ?? OpenToolHubPlatform.current();

  final OpenToolDaemonFacade facade;
  final Future<bool> Function()? _builtinSync;
  final OpenToolHubPlatform? hubTarget;
  final NpxLauncher _npxLauncher;

  final servers = <OpenToolServerDto>[].obs;
  final tools = <ToolDto>[].obs;
  final hubTools = <OpenToolHubTool>[].obs;
  final hubCategories = <OpenToolHubCategory>[].obs;
  final selectedHubTool = Rxn<OpenToolHubTool>();
  final isLoadingServers = false.obs;
  final isLoadingTools = false.obs;
  final isLoadingHub = false.obs;
  final isLoadingHubDetail = false.obs;
  final isDaemonConnected = false.obs;
  final daemonMode = OpenToolDaemonMode.down.obs;
  final daemonVersion = Rxn<VersionDto>();
  final showAllTools = true.obs;
  final errorMessage = ''.obs;
  final hubError = ''.obs;
  final skills = <OpenToolHubSkillSummary>[].obs;
  final selectedSkill = Rxn<OpenToolHubSkill>();
  final isLoadingSkills = false.obs;
  final isLoadingSkillDetail = false.obs;
  final skillError = ''.obs;
  final skillQuery = ''.obs;
  final selectedSkillVersion = ''.obs;
  final isDownloadingSkillZip = false.obs;
  final isInstallingSkill = false.obs;
  final installedHubSkills = <String, String>{}.obs;
  final skillInstallTargetKey = ''.obs;

  final mcps = <OpenToolHubMcpSummary>[].obs;
  final selectedMcp = Rxn<OpenToolHubMcp>();
  final isLoadingMcps = false.obs;
  final isLoadingMcpDetail = false.obs;
  final mcpError = ''.obs;
  final mcpQuery = ''.obs;
  final mcpLocalInstances = <McpHubInstance>[].obs;
  final mcpRegisterKind = 'http'.obs;
  final mcpSecretDrafts = <String, String>{}.obs;
  final isRegisteringMcp = false.obs;
  final mcpRegisterError = ''.obs;
  final mcpProbeByInstanceId = <String, McpProbeUiState>{}.obs;
  final mcpProbingInstanceId = ''.obs;
  final mcpExportingInstanceId = ''.obs;
  final selectedTabIndex = OpenToolTabIndex.tools.obs;
  final autoRunEnabled = true.obs;

  final hubQuery = ''.obs;
  final hubCategory = ''.obs;
  final hubPage = 1.obs;
  final hubPageSize = 20.obs;
  final hubTotal = 0.obs;

  final pullState = Rxn<OpenToolPullState>();

  final McpSupervisor _mcpSupervisor = McpSupervisor();

  final isToolEditMode = false.obs;
  final isServerEditMode = false.obs;
  final selectedToolIds = <String>{}.obs;
  final selectedServerIds = <String>{}.obs;
  final isBatchOperating = false.obs;
  final isRunningPulledServer = false.obs;
  final serverSourceFilter = 'all'.obs;

  final _toolFunctionsCache = <String, List<FunctionModel>>{};
  StreamSubscription<OpentoolDaemonStatus>? _daemonStatusSub;
  StreamSubscription<void>? _toolEventSub;
  Timer? _heartbeatTimer;
  Timer? _autoRefreshTimer;
  Timer? _toolEventRetryTimer;
  Timer? _toolEventDebounce;
  Timer? _hubDebounce;
  Timer? _skillDebounce;
  Timer? _mcpDebounce;
  Future<void>? _serverRefreshTask;
  Future<void>? _toolRefreshTask;
  Future<void>? _probeTask;
  bool _toolEventConnecting = false;
  OpenToolHubClient? _hubClient;
  OpenToolHubSkillClient? _skillClient;
  OpenToolHubMcpClient? _mcpClient;
  OpenToolBuiltinSyncCoordinator? _builtinCoordinator;
  bool _hubLoaded = false;
  int _hubCatalogRequestId = 0;
  int _hubCategoryRequestId = 0;
  int _hubDetailRequestId = 0;
  String? _hubCategoryLocale;
  bool _skillsLoaded = false;
  int _skillCatalogRequestId = 0;
  int _skillDetailRequestId = 0;
  bool _mcpsLoaded = false;
  int _mcpCatalogRequestId = 0;
  int _mcpDetailRequestId = 0;

  Uri? get hubOrigin => EnvConfigService.instance.opentoolHubUrl;
  bool get hubEnabled => hubOrigin != null;
  bool supports(String capability) =>
      daemonVersion.value?.capabilities.contains(capability) ?? false;
  int get hubPageCount =>
      hubTotal.value == 0 ? 1 : (hubTotal.value / hubPageSize.value).ceil();
  String hubCategoryLabel(String slug) =>
      hubCategories
          .firstWhereOrNull((category) => category.slug == slug)
          ?.name ??
      slug;

  List<OpenToolHubVersion> compatibleHubVersions(OpenToolHubTool tool) {
    final target = hubTarget;
    if (target == null) return tool.versions;
    final hasPlatformMetadata = tool.versions.any(
      (version) => version.platforms.isNotEmpty,
    );
    if (!hasPlatformMetadata) return tool.versions;
    return tool.versions
        .where(
          (version) =>
              version.platforms.any((platform) => target.matches(platform)),
        )
        .toList();
  }

  List<OpenToolServerDto> get hostServers =>
      servers.where(_isVisibleToCurrentHost).toList();

  List<OpenToolServerDto> get filteredServers {
    final filter = serverSourceFilter.value;
    final visibleServers = filter == 'all'
        ? List<OpenToolServerDto>.from(hostServers)
        : hostServers.where((server) => server.source?.kind == filter).toList();
    final runningServerIds = tools
        .where((tool) => tool.isRunning)
        .map((tool) => tool.serverId)
        .whereType<String>()
        .toSet();

    visibleServers.sort((left, right) {
      final priorityComparison = _serverSortPriority(
        left,
        runningServerIds,
      ).compareTo(_serverSortPriority(right, runningServerIds));
      if (priorityComparison != 0) return priorityComparison;

      final createdAtComparison = _compareCreatedAtDescending(
        left.createdAt,
        right.createdAt,
      );
      if (createdAtComparison != 0) return createdAtComparison;

      final nameComparison = left.displayName.compareTo(right.displayName);
      return nameComparison != 0 ? nameComparison : left.id.compareTo(right.id);
    });
    return visibleServers;
  }

  static bool _isVisibleToCurrentHost(OpenToolServerDto server) {
    if (server.state?.toLowerCase() == 'retired') return false;
    final source = server.source;
    if (source?.kind != 'builtin') return true;
    final family = source?.builtinBundleFamily;
    return family == null ||
        family.isEmpty ||
        family == openToolBuiltinBundleFamily;
  }

  static int _serverSortPriority(
    OpenToolServerDto server,
    Set<String> runningServerIds,
  ) {
    if (runningServerIds.contains(server.id)) return 0;
    return server.canRunNow ? 1 : 2;
  }

  static int _compareCreatedAtDescending(DateTime? left, DateTime? right) {
    if (left == null) return right == null ? 0 : 1;
    if (right == null) return -1;
    return right.compareTo(left);
  }

  void setServerSourceFilter(String value) {
    if (serverSourceFilter.value == value) return;
    serverSourceFilter.value = value;
    selectedServerIds.clear();
  }

  bool get canPullFromHub => isDaemonConnected.value && supports('pullSseV1');

  @override
  void onInit() {
    super.onInit();
    unawaited(_loadInstalledHubSkills());
    unawaited(_loadMcpLocalInstances());
    _loadAutoRestoreLocal();
    _listenDaemonStatus();
    _startHeartbeat();
    _startAutoRefresh();
    unawaited(_checkDaemonAndLoad());
    ever<int>(selectedTabIndex, (index) {
      if (index != OpenToolTabIndex.mcp) {
        unawaited(stopMcpProbe());
      }
    });
  }

  @override
  void onClose() {
    _hubCatalogRequestId++;
    _hubCategoryRequestId++;
    _hubDetailRequestId++;
    _skillCatalogRequestId++;
    _skillDetailRequestId++;
    _mcpCatalogRequestId++;
    _mcpDetailRequestId++;
    _daemonStatusSub?.cancel();
    unawaited(_toolEventSub?.cancel());
    _heartbeatTimer?.cancel();
    _autoRefreshTimer?.cancel();
    _toolEventRetryTimer?.cancel();
    _toolEventDebounce?.cancel();
    _hubDebounce?.cancel();
    _skillDebounce?.cancel();
    _mcpDebounce?.cancel();
    _hubClient?.close();
    _skillClient?.close();
    _mcpClient?.close();
    unawaited(stopMcpProbe());
    unawaited(facade.cancelPull());
    super.onClose();
  }

  void _listenDaemonStatus() {
    _daemonStatusSub = OpentoolDaemonService.instance.statusStream.listen((
      status,
    ) {
      if (status.state == OpentoolDaemonState.running) {
        _builtinCoordinator?.invalidate();
        unawaited(_reloadAfterDaemonReady());
      } else if (status.state == OpentoolDaemonState.stopped ||
          status.state == OpentoolDaemonState.error) {
        _setDaemonUnavailable();
      }
    });
  }

  void _startHeartbeat() {
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _probeAndRefreshOnChange(),
    );
  }

  void _startAutoRefresh() {
    _autoRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) async {
      if (isDaemonConnected.value && !isBatchOperating.value) {
        final refreshes = <Future<void>>[refreshServers(silent: true)];
        if (_toolEventSub == null) {
          refreshes.add(refreshTools(silent: true));
        }
        await Future.wait(refreshes);
      }
    });
  }

  Future<void> _probeAndRefreshOnChange() async {
    final previous = daemonMode.value;
    await _probe();
    if (daemonMode.value == OpenToolDaemonMode.ready &&
        previous != OpenToolDaemonMode.ready) {
      await Future.wait([refreshServers(), refreshTools()]);
      _startToolEventStream();
      _scheduleBuiltinReconcile();
    }
  }

  Future<void> _checkDaemonAndLoad() async {
    await _probe();
    if (isDaemonConnected.value) {
      await Future.wait([refreshServers(), refreshTools()]);
      _startToolEventStream();
      _scheduleBuiltinReconcile();
    }
  }

  Future<void> _probe() {
    return _probeTask ??= _performProbe().whenComplete(() => _probeTask = null);
  }

  Future<void> _performProbe() async {
    final status = await facade.probe();
    daemonMode.value = status.mode;
    daemonVersion.value = status.version;
    isDaemonConnected.value = status.mode == OpenToolDaemonMode.ready;
    if (!isDaemonConnected.value) {
      servers.clear();
      tools.clear();
      _stopToolEventStream();
      if (status.mode == OpenToolDaemonMode.incompatible) {
        errorMessage.value = 'opentoolErrorDaemonIncompatible'.tr;
      }
    }
  }

  void _setDaemonUnavailable() {
    daemonMode.value = OpenToolDaemonMode.down;
    daemonVersion.value = null;
    isDaemonConnected.value = false;
    servers.clear();
    tools.clear();
    _stopToolEventStream();
    _builtinCoordinator?.invalidate();
  }

  Future<void> refreshAll() async {
    await _probe();
    if (!isDaemonConnected.value) return;
    errorMessage.value = '';
    await Future.wait([refreshServers(), refreshTools()]);
    _startToolEventStream();
    _scheduleBuiltinReconcile();
  }

  void _startToolEventStream() {
    if (!isDaemonConnected.value ||
        !supports('toolEventsV1') ||
        _toolEventSub != null ||
        _toolEventConnecting) {
      return;
    }
    unawaited(_connectToolEventStream());
  }

  Future<void> _connectToolEventStream() async {
    _toolEventConnecting = true;
    try {
      final stream = await facade.watchToolChanges();
      if (isClosed || !isDaemonConnected.value) return;
      _toolEventRetryTimer?.cancel();
      _toolEventSub = stream.listen(
        (_) => _scheduleToolRefreshFromEvent(),
        onError: (Object _, StackTrace __) => _handleToolEventDisconnect(),
        onDone: _handleToolEventDisconnect,
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleToolEventReconnect();
    } finally {
      _toolEventConnecting = false;
    }
  }

  void _scheduleToolRefreshFromEvent() {
    _toolEventDebounce?.cancel();
    _toolEventDebounce = Timer(const Duration(milliseconds: 200), () {
      if (!isClosed && isDaemonConnected.value) {
        unawaited(refreshTools(silent: true));
      }
    });
  }

  void _handleToolEventDisconnect() {
    final subscription = _toolEventSub;
    _toolEventSub = null;
    unawaited(subscription?.cancel());
    _scheduleToolEventReconnect();
  }

  void _scheduleToolEventReconnect() {
    if (isClosed || !isDaemonConnected.value || !supports('toolEventsV1')) {
      return;
    }
    _toolEventRetryTimer?.cancel();
    _toolEventRetryTimer = Timer(
      const Duration(seconds: 5),
      _startToolEventStream,
    );
  }

  void _stopToolEventStream() {
    _toolEventRetryTimer?.cancel();
    _toolEventRetryTimer = null;
    _toolEventDebounce?.cancel();
    _toolEventDebounce = null;
    final subscription = _toolEventSub;
    _toolEventSub = null;
    unawaited(subscription?.cancel());
  }

  Future<void> _reloadAfterDaemonReady() async {
    await refreshAll();
  }

  Future<void> restartDaemonAndReconnect() async {
    final daemon = OpentoolDaemonService.instance;
    _builtinCoordinator?.invalidate();
    await daemon.stopDaemon();
    final result = await daemon.startDaemon();
    if (!result.success) {
      debugPrint('OpenTool daemon restart failed: ${result.error}');
      errorMessage.value = 'opentoolErrorDaemonRestartFailed'.tr;
      return;
    }
    await refreshAll();
  }

  Future<void> refreshServers({bool silent = false}) {
    return _serverRefreshTask ??= _refreshServers(silent)
        .whenComplete(() => _serverRefreshTask = null);
  }

  Future<void> _refreshServers(bool silent) async {
    if (!isDaemonConnected.value) return;
    if (!silent) isLoadingServers.value = true;
    try {
      servers.assignAll(await facade.listServers());
      final currentIds = servers.map((server) => server.id).toSet();
      selectedServerIds.removeWhere((id) => !currentIds.contains(id));
    } catch (error) {
      _showOperationError(error);
    } finally {
      if (!silent) isLoadingServers.value = false;
    }
  }

  Future<void> refreshTools({bool silent = false}) {
    return _toolRefreshTask ??= _refreshTools(silent)
        .whenComplete(() => _toolRefreshTask = null);
  }

  Future<void> _refreshTools(bool silent) async {
    if (!isDaemonConnected.value) return;
    if (!silent) isLoadingTools.value = true;
    try {
      final result = await facade.listTools(all: showAllTools.value);
      tools.assignAll(result.reversed);
      final currentIds = tools.map((tool) => tool.id).toSet();
      selectedToolIds.removeWhere((id) => !currentIds.contains(id));
    } catch (error) {
      _showOperationError(error);
    } finally {
      if (!silent) isLoadingTools.value = false;
    }
  }

  Future<void> _ensureBuiltins() async {
    if (!supports('builtinReconcileV1')) return;
    if (_builtinCoordinator == null) {
      final injected = _builtinSync;
      if (injected != null) {
        _builtinCoordinator = OpenToolBuiltinSyncCoordinator(injected);
      } else {
        // Shares the canonical data root (com.litevar.agentos) with Bootstrap / Runtime,
        // do not use getApplicationSupportDirectory() (it still points to the old Bundle ID directory).
        final sync = OpenToolBuiltinSync(dataDir: RuntimeEnv.dataDir);
        _builtinCoordinator = OpenToolBuiltinSyncCoordinator(sync.sync);
      }
    }
    await _builtinCoordinator!.ensure();
  }

  void _scheduleBuiltinReconcile() {
    if (!supports('builtinReconcileV1')) return;
    unawaited(_reconcileBuiltinsAndRefresh());
  }

  Future<void> _reconcileBuiltinsAndRefresh() async {
    try {
      await _ensureBuiltins();
      if (isClosed || !isDaemonConnected.value) return;
      await refreshServers(silent: true);
    } catch (error) {
      if (!isClosed) _showOperationError(error);
    }
  }

  Future<bool> startTool(String toolId) => _operateTool(() async {
    final tool = tools.firstWhereOrNull((item) => item.id == toolId);
    if (tool == null || !canStartTool(tool)) {
      throw const OpenToolOperationError(
        code: 'TOOL_NOT_STARTABLE',
        message: 'The Tool cannot start in its current content state',
      );
    }
    await facade.startTool(toolId);
  });

  Future<bool> stopTool(String toolId) =>
      _operateTool(() => facade.stopTool(toolId));

  Future<bool> deleteTool(String toolId) async {
    final ok = await _operateTool(() => facade.deleteTool(toolId));
    _toolFunctionsCache.remove(toolId);
    return ok;
  }

  Future<bool> _operateTool(Future<void> Function() operation) async {
    try {
      await operation();
      await refreshTools();
      return true;
    } catch (error) {
      _showOperationError(error);
      await refreshTools();
      return false;
    }
  }

  Future<DeleteServerResult> deleteServer(String serverId) async {
    final server = servers.firstWhereOrNull((item) => item.id == serverId);
    if (server == null || server.isProtected || !server.canRemove) {
      return const DeleteServerResult.failure(
        OpenToolOperationError(
          code: 'SERVER_PROTECTED',
          message: 'The Server cannot be removed',
        ),
      );
    }
    try {
      final result = await facade.deleteServer(serverId);
      await refreshServers();
      return DeleteServerResult.success(
        artifactRemoved: result.artifactRemoved,
      );
    } catch (error) {
      final normalized = OpenToolOperationError.from(error);
      _showOperationError(normalized);
      await refreshServers();
      return DeleteServerResult.failure(normalized);
    }
  }

  Future<bool> runServer(String serverId) async {
    final server = servers.firstWhereOrNull((item) => item.id == serverId);
    if (server == null) return false;
    if (getRunningToolForServer(serverId) != null) {
      selectedTabIndex.value = OpenToolTabIndex.tools;
      return true;
    }
    if (!server.canRunNow) return false;
    try {
      await facade.createTool(serverId);
      await refreshTools();
      return true;
    } catch (error) {
      _showOperationError(error);
      await refreshTools();
      return false;
    }
  }

  Future<List<FunctionModel>> loadToolFunctions(String toolId) async {
    final cached = _toolFunctionsCache[toolId];
    if (cached != null) return cached;
    try {
      final functions = (await facade.loadTool(toolId))?.functions ?? [];
      return _toolFunctionsCache[toolId] = functions;
    } catch (error) {
      _showOperationError(error);
      return [];
    }
  }

  String? getServerNameForTool(ToolDto tool) {
    if (tool.serverDisplayName case final name?) return name;
    return servers
        .firstWhereOrNull((server) => server.id == tool.serverId)
        ?.displayName;
  }

  ToolDto? getRunningToolForServer(String serverId) => tools.firstWhereOrNull(
    (tool) => tool.serverId == serverId && tool.isRunning,
  );

  ToolDto? get pulledServerTool {
    final serverId = pullState.value?.server?.id;
    if (serverId == null) return null;
    return tools.firstWhereOrNull((tool) => tool.serverId == serverId);
  }

  bool viewRunningToolForServer(String serverId) {
    if (getRunningToolForServer(serverId) == null) return false;
    selectedTabIndex.value = OpenToolTabIndex.tools;
    return true;
  }

  bool canStartTool(ToolDto tool) {
    if (tool.isRunning || tool.isBroken) return false;
    final server = servers.firstWhereOrNull((item) => item.id == tool.serverId);
    return server == null || server.canRunNow;
  }

  bool get canBatchStartTools {
    final selected = tools.where((tool) => selectedToolIds.contains(tool.id));
    return selected.isNotEmpty && selected.every(canStartTool);
  }

  bool get canBatchStopTools =>
      tools.any((tool) => selectedToolIds.contains(tool.id) && tool.isRunning);

  bool get canBatchRunServers => servers.any(
    (server) => selectedServerIds.contains(server.id) && server.canRunNow,
  );

  void toggleShowAllTools() {
    showAllTools.toggle();
    unawaited(refreshTools());
  }

  Future<ImportServerResult> importServer(String filePath) async {
    try {
      await facade.importServer(filePath);
      await refreshServers();
      return const ImportServerResult.success();
    } catch (error) {
      final normalized = OpenToolOperationError.from(error);
      return ImportServerResult.failure(normalized);
    }
  }

  bool isBuiltinServer(String serverId) =>
      servers.firstWhereOrNull((server) => server.id == serverId)?.isBuiltin ??
      false;

  Future<void> _loadAutoRestoreLocal() async {
    autoRunEnabled.value = await OpentoolDaemonService.readAutoRestoreSetting();
  }

  Future<void> setAutoRunEnabled(bool value) async {
    autoRunEnabled.value = value;
    await OpentoolDaemonService.saveAutoRestoreSetting(value);
  }

  OpenToolHubClient? _getHubClient() {
    final origin = hubOrigin;
    if (origin == null) return null;
    return _hubClient ??= OpenToolHubClient(origin: origin);
  }

  void setHubQuery(String value) {
    hubQuery.value = value;
    _hubCatalogRequestId++;
    _hubDebounce?.cancel();
    _hubDebounce = Timer(const Duration(milliseconds: 350), () {
      hubPage.value = 1;
      unawaited(refreshHub());
    });
  }

  void setHubCategory(String value) {
    if (hubCategory.value == value) return;
    hubCategory.value = value;
    hubPage.value = 1;
    unawaited(refreshHub());
  }

  void ensureHubLoaded() {
    if (_hubLoaded || isLoadingHub.value) return;
    _hubLoaded = true;
    unawaited(refreshHub());
  }

  void ensureHubCategories(String locale) {
    final normalizedLocale = locale == 'zh-CN' ? 'zh-CN' : 'en';
    if (_hubCategoryLocale == normalizedLocale && hubCategories.isNotEmpty) {
      return;
    }
    unawaited(_refreshHubCategories(normalizedLocale));
  }

  Future<void> _refreshHubCategories(String locale) async {
    final requestId = ++_hubCategoryRequestId;
    _hubCategoryLocale = locale;
    final client = _getHubClient();
    if (client == null) return;
    try {
      final categories = await client.listCategories(locale: locale);
      if (requestId != _hubCategoryRequestId || isClosed) return;
      hubCategories.assignAll(categories);
    } on OpenToolHubException {
      // Keep the existing taxonomy so a transient category request does not
      // collapse or disable an already usable filter.
    }
  }

  Future<void> setHubPage(int value) async {
    if (value < 1 || value > hubPageCount) return;
    hubPage.value = value;
    await refreshHub();
  }

  Future<void> refreshHub() async {
    _hubLoaded = true;
    final requestId = ++_hubCatalogRequestId;
    final client = _getHubClient();
    if (client == null) {
      hubTools.clear();
      hubError.value = 'hubNotConfigured'.tr;
      return;
    }
    isLoadingHub.value = true;
    hubError.value = '';
    try {
      final catalog = await client.listTools(
        query: hubQuery.value,
        category: hubCategory.value,
        os: hubTarget?.os,
        arch: hubTarget?.arch,
        page: hubPage.value,
        pageSize: hubPageSize.value,
      );
      if (requestId != _hubCatalogRequestId || isClosed) return;
      hubTools.assignAll(catalog.items);
      hubPage.value = catalog.page;
      hubPageSize.value = catalog.pageSize;
      hubTotal.value = catalog.total;
    } on OpenToolHubException catch (error) {
      if (requestId != _hubCatalogRequestId || isClosed) return;
      debugPrint('OpenTool Hub: $error');
      hubError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
    } finally {
      if (requestId == _hubCatalogRequestId && !isClosed) {
        isLoadingHub.value = false;
      }
    }
  }

  Future<void> selectHubTool(OpenToolHubTool tool) async {
    final requestId = ++_hubDetailRequestId;
    selectedHubTool.value = tool;
    isLoadingHubDetail.value = true;
    try {
      final detail = await _getHubClient()?.getTool(tool.namespace, tool.name);
      if (requestId != _hubDetailRequestId || isClosed) return;
      selectedHubTool.value = detail;
    } on OpenToolHubException catch (error) {
      if (requestId != _hubDetailRequestId || isClosed) return;
      selectedHubTool.value = null;
      debugPrint('OpenTool Hub: $error');
      hubError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
    } finally {
      if (requestId == _hubDetailRequestId && !isClosed) {
        isLoadingHubDetail.value = false;
      }
    }
  }

  void clearSelectedHubTool() {
    _hubDetailRequestId++;
    selectedHubTool.value = null;
    isLoadingHubDetail.value = false;
  }

  OpenToolHubSkillClient? _getSkillClient() {
    final origin = hubOrigin;
    if (origin == null) return null;
    return _skillClient ??= OpenToolHubSkillClient(origin: origin);
  }

  void setSkillQuery(String value) {
    skillQuery.value = value;
    _skillCatalogRequestId++;
    _skillDebounce?.cancel();
    _skillDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(refreshSkills());
    });
  }

  void ensureSkillsLoaded() {
    if (_skillsLoaded || isLoadingSkills.value) return;
    _skillsLoaded = true;
    unawaited(refreshSkills());
  }

  Future<void> refreshSkills() async {
    _skillsLoaded = true;
    final requestId = ++_skillCatalogRequestId;
    final client = _getSkillClient();
    if (client == null) {
      skills.clear();
      skillError.value = 'hubNotConfigured'.tr;
      return;
    }
    isLoadingSkills.value = true;
    skillError.value = '';
    try {
      final items = await client.listSkills(query: skillQuery.value);
      if (requestId != _skillCatalogRequestId || isClosed) return;
      skills.assignAll(items);
    } on OpenToolHubException catch (error) {
      if (requestId != _skillCatalogRequestId || isClosed) return;
      debugPrint('OpenTool Hub skills: $error');
      skillError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
    } finally {
      if (requestId == _skillCatalogRequestId && !isClosed) {
        isLoadingSkills.value = false;
      }
    }
  }

  OpenToolHubSkillRelease? get activeSkillRelease {
    final skill = selectedSkill.value;
    final version = selectedSkillVersion.value;
    if (skill == null || version.isEmpty) return null;
    return skill.releaseFor(version);
  }

  void setSelectedSkillVersion(String version) {
    if (selectedSkillVersion.value == version) return;
    selectedSkillVersion.value = version;
  }

  Future<void> copySkillInstallCommand() async {
    final command = activeSkillRelease?.installCommand ?? '';
    if (command.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: command));
    if (!Get.testMode) {
      NotificationService.instance.success(
        'copied'.tr,
        'labelCopiedToClipboard'.trParams({
          'label': 'skillCopyInstallCommand'.tr,
        }),
      );
    }
  }

  Future<void> _loadInstalledHubSkills() async {
    final records = await OpenToolHubSkillInstallStore.load();
    if (isClosed) return;
    installedHubSkills.assignAll(records);
  }

  /// Exposed for tests that simulate a cold start after persistence.
  Future<void> reloadInstalledHubSkills() => _loadInstalledHubSkills();

  bool isHubSkillInstalled({
    required String namespace,
    required String name,
    required String version,
    required String sha256,
  }) {
    if (sha256.isEmpty) return false;
    final key = OpenToolHubSkillInstallStore.recordKey(
      namespace,
      name,
      version,
    );
    return installedHubSkills[key]?.toLowerCase() == sha256.toLowerCase();
  }

  bool isActiveSkillInstalled() {
    final skill = selectedSkill.value;
    final release = activeSkillRelease;
    if (skill == null || release == null) return false;
    return isHubSkillInstalled(
      namespace: skill.namespace,
      name: skill.name,
      version: release.version,
      sha256: release.sha256,
    );
  }

  Future<Uint8List?> _downloadVerifiedSkillArchive(
    OpenToolHubSkillRelease release,
  ) async {
    final client = _getSkillClient();
    if (client == null) {
      skillError.value = 'hubNotConfigured'.tr;
      return null;
    }
    final bytes = await client.downloadSkill(release.downloadUrl);
    if (isClosed) return null;
    if (release.sha256.isNotEmpty) {
      final digest = sha256.convert(bytes).toString();
      if (digest != release.sha256.toLowerCase()) {
        skillError.value = 'skillSha256Mismatch'.tr;
        return null;
      }
    }
    return bytes;
  }

  Future<bool> installSkill(
    String namespace,
    String name,
    String version,
  ) async {
    if (isInstallingSkill.value) return false;
    final client = _getSkillClient();
    if (client == null) {
      skillError.value = 'hubNotConfigured'.tr;
      return false;
    }
    final targetKey = OpenToolHubSkillInstallStore.recordKey(
      namespace,
      name,
      version,
    );
    isInstallingSkill.value = true;
    skillInstallTargetKey.value = targetKey;
    skillError.value = '';
    try {
      final detail = await client.getSkill(namespace, name);
      if (isClosed) return false;
      final release = detail.releaseFor(version);
      if (release == null) {
        skillError.value = 'skillInstallReleaseMissing'.tr;
        return false;
      }
      if (!release.hasInstallArgv) {
        skillError.value = 'skillInstallArgvMissing'.tr;
        return false;
      }
      final verified = await _downloadVerifiedSkillArchive(release);
      if (verified == null || isClosed) return false;

      final exitCode = await _npxLauncher.runSkillInstallArgv(
        release.installArgv,
      );
      if (isClosed) return false;
      if (exitCode != 0) {
        skillError.value = 'skillInstallFailed'.trParams({'code': '$exitCode'});
        if (!Get.testMode) {
          NotificationService.instance.error(
            'skillInstall'.tr,
            skillError.value,
          );
        }
        return false;
      }
      await OpenToolHubSkillInstallStore.saveRecord(
        namespace: namespace,
        name: name,
        version: version,
        sha256: release.sha256,
      );
      if (isClosed) return false;
      installedHubSkills[targetKey] = release.sha256;
      if (!Get.testMode) {
        NotificationService.instance.success(
          'skillInstall'.tr,
          'skillInstallSuccess'.tr,
        );
      }
      return true;
    } on OpenToolHubException catch (error) {
      if (isClosed) return false;
      debugPrint('OpenTool Hub skill install: $error');
      skillError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
      return false;
    } on NpxLaunchException catch (error) {
      if (isClosed) return false;
      debugPrint('OpenTool Hub skill install: $error');
      skillError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'skillInstallFailedGeneric',
      );
      if (!Get.testMode) {
        NotificationService.instance.error('skillInstall'.tr, skillError.value);
      }
      return false;
    } catch (error) {
      if (isClosed) return false;
      debugPrint('OpenTool Hub skill install: $error');
      skillError.value = 'skillInstallFailedGeneric'.tr;
      return false;
    } finally {
      if (!isClosed) {
        isInstallingSkill.value = false;
        skillInstallTargetKey.value = '';
      }
    }
  }

  Future<void> installActiveSkill() async {
    final skill = selectedSkill.value;
    final version = selectedSkillVersion.value;
    if (skill == null || version.isEmpty) return;
    await installSkill(skill.namespace, skill.name, version);
  }

  Future<void> downloadActiveSkillZip() async {
    final release = activeSkillRelease;
    final skill = selectedSkill.value;
    if (release == null || release.downloadUrl.isEmpty || skill == null) {
      return;
    }
    if (isDownloadingSkillZip.value) return;
    isDownloadingSkillZip.value = true;
    skillError.value = '';
    try {
      final bytes = await _downloadVerifiedSkillArchive(release);
      if (bytes == null || isClosed) {
        if (bytes == null &&
            skillError.value == 'skillSha256Mismatch'.tr &&
            !Get.testMode) {
          NotificationService.instance.error(
            'downloadFailed'.tr,
            'skillSha256Mismatch'.tr,
          );
        }
        return;
      }
      final archiveName =
          '${skill.skillName.isNotEmpty ? skill.skillName : skill.name}-${release.version}.zip';
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'skillDownloadZip'.tr,
        fileName: archiveName,
        type: FileType.custom,
        allowedExtensions: const ['zip'],
      );
      if (savedPath == null || isClosed) return;
      await File(savedPath).writeAsBytes(bytes, flush: true);
      if (!Get.testMode) {
        NotificationService.instance.success(
          'downloadSuccess'.tr,
          'downloadComplete'.tr,
        );
      }
    } on OpenToolHubException catch (error) {
      if (isClosed) return;
      debugPrint('OpenTool Hub skill download: $error');
      final message = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
      skillError.value = message;
      if (!Get.testMode) {
        NotificationService.instance.error('downloadFailed'.tr, message);
      }
    } catch (error) {
      if (isClosed) return;
      debugPrint('OpenTool Hub skill download: $error');
      final message = 'saveFileFailed'.trParams({'error': '$error'});
      skillError.value = message;
      if (!Get.testMode) {
        NotificationService.instance.error('downloadFailed'.tr, message);
      }
    } finally {
      if (!isClosed) {
        isDownloadingSkillZip.value = false;
      }
    }
  }

  Future<void> selectSkill(OpenToolHubSkillSummary skill) async {
    final requestId = ++_skillDetailRequestId;
    selectedSkillVersion.value = '';
    selectedSkill.value = OpenToolHubSkill(
      namespace: skill.namespace,
      name: skill.name,
      title: skill.title,
      description: skill.description,
      author: skill.author,
      sourceUrl: skill.sourceUrl,
    );
    isLoadingSkillDetail.value = true;
    try {
      final detail = await _getSkillClient()?.getSkill(
        skill.namespace,
        skill.name,
      );
      if (requestId != _skillDetailRequestId || isClosed) return;
      selectedSkill.value = detail;
      selectedSkillVersion.value = detail == null || detail.versions.isEmpty
          ? ''
          : detail.versions.first.version;
    } on OpenToolHubException catch (error) {
      if (requestId != _skillDetailRequestId || isClosed) return;
      selectedSkill.value = null;
      debugPrint('OpenTool Hub skills: $error');
      skillError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
    } finally {
      if (requestId == _skillDetailRequestId && !isClosed) {
        isLoadingSkillDetail.value = false;
      }
    }
  }

  void clearSelectedSkill() {
    _skillDetailRequestId++;
    selectedSkill.value = null;
    selectedSkillVersion.value = '';
    isLoadingSkillDetail.value = false;
  }

  OpenToolHubMcpClient? _getMcpClient() {
    final origin = hubOrigin;
    if (origin == null) return null;
    return _mcpClient ??= OpenToolHubMcpClient(origin: origin);
  }

  void setMcpQuery(String value) {
    mcpQuery.value = value;
    _mcpCatalogRequestId++;
    _mcpDebounce?.cancel();
    _mcpDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(refreshMcps());
    });
  }

  void ensureMcpsLoaded() {
    if (_mcpsLoaded || isLoadingMcps.value) return;
    _mcpsLoaded = true;
    unawaited(refreshMcps());
  }

  Future<void> refreshMcps() async {
    _mcpsLoaded = true;
    final requestId = ++_mcpCatalogRequestId;
    final client = _getMcpClient();
    if (client == null) {
      mcps.clear();
      mcpError.value = 'hubNotConfigured'.tr;
      return;
    }
    isLoadingMcps.value = true;
    mcpError.value = '';
    try {
      final items = await client.listMcps(query: mcpQuery.value);
      if (requestId != _mcpCatalogRequestId || isClosed) return;
      mcps.assignAll(items);
    } on OpenToolHubException catch (error) {
      if (requestId != _mcpCatalogRequestId || isClosed) return;
      debugPrint('OpenTool Hub MCP: $error');
      mcpError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
    } finally {
      if (requestId == _mcpCatalogRequestId && !isClosed) {
        isLoadingMcps.value = false;
      }
    }
  }

  Future<void> selectMcp(OpenToolHubMcpSummary item) async {
    final requestId = ++_mcpDetailRequestId;
    selectedMcp.value = OpenToolHubMcp(
      namespace: item.namespace,
      name: item.name,
      title: item.title,
      description: item.description,
      author: item.author,
      sourceUrl: item.sourceUrl,
    );
    isLoadingMcpDetail.value = true;
    try {
      final detail = await _getMcpClient()?.getMcp(item.namespace, item.name);
      if (requestId != _mcpDetailRequestId || isClosed) return;
      selectedMcp.value = detail;
      if (detail != null) {
        _resetMcpRegisterForm(detail);
      }
    } on OpenToolHubException catch (error) {
      if (requestId != _mcpDetailRequestId || isClosed) return;
      selectedMcp.value = null;
      debugPrint('OpenTool Hub MCP: $error');
      mcpError.value = localizedOpenToolErrorCode(
        error.code,
        fallbackKey: 'opentoolErrorHubUnavailable',
      );
    } finally {
      if (requestId == _mcpDetailRequestId && !isClosed) {
        isLoadingMcpDetail.value = false;
      }
    }
  }

  void clearSelectedMcp() {
    _mcpDetailRequestId++;
    selectedMcp.value = null;
    isLoadingMcpDetail.value = false;
  }

  Future<void> copyMcpCursorConfig(String kind) async {
    final text = selectedMcp.value?.cursorConfigFor(kind: kind) ?? '';
    if (text.isEmpty) return;
    await _copyMcpSnippet(text, 'mcpCopyCursorConfig');
  }

  Future<void> copyMcpCodexConfig(String kind) async {
    final text = selectedMcp.value?.codexConfigFor(kind: kind) ?? '';
    if (text.isEmpty) return;
    await _copyMcpSnippet(text, 'mcpCopyCodexConfig');
  }

  Future<void> _copyMcpSnippet(String text, String labelKey) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!Get.testMode) {
      NotificationService.instance.success(
        'copied'.tr,
        'labelCopiedToClipboard'.trParams({'label': labelKey.tr}),
      );
    }
  }

  Future<void> _loadMcpLocalInstances() async {
    final items = await McpInstanceRegistry.load();
    if (isClosed) return;
    mcpLocalInstances.assignAll(items);
  }

  Future<void> reloadMcpLocalInstances() => _loadMcpLocalInstances();

  List<McpHubInstance> mcpInstancesForHub(String hubRef) =>
      mcpLocalInstances.where((item) => item.hubRef == hubRef).toList();

  bool isMcpInstanceRevisionStale(
    McpHubInstance instance, {
    OpenToolHubMcp? hubDetail,
  }) {
    final detail = hubDetail ?? selectedMcp.value;
    if (detail == null || detail.identity != instance.hubRef) return false;
    return detail.configRevision > instance.configRevision;
  }

  bool isSelectedMcpRegisterStale() {
    final detail = selectedMcp.value;
    if (detail == null) return false;
    final id = McpInstanceRegistry.stableInstanceId(
      detail.identity,
      mcpRegisterKind.value,
    );
    final existing = mcpLocalInstances.firstWhereOrNull(
      (item) => item.id == id,
    );
    if (existing == null) return false;
    return detail.configRevision > existing.configRevision;
  }

  void setMcpRegisterKind(String kind) {
    if (mcpRegisterKind.value == kind) return;
    mcpRegisterKind.value = kind;
    mcpSecretDrafts.clear();
    mcpRegisterError.value = '';
  }

  void setMcpSecretDraft(String name, String value) {
    if (value.isEmpty) {
      mcpSecretDrafts.remove(name);
    } else {
      mcpSecretDrafts[name] = value;
    }
  }

  void _resetMcpRegisterForm(OpenToolHubMcp detail) {
    mcpRegisterError.value = '';
    mcpSecretDrafts.clear();
    if (detail.hasHttp) {
      mcpRegisterKind.value = 'http';
    } else if (detail.hasStdio) {
      mcpRegisterKind.value = 'stdio';
    }
  }

  Future<bool> registerSelectedMcpToLocal() async {
    final detail = selectedMcp.value;
    if (detail == null || isRegisteringMcp.value) return false;
    final kind = mcpRegisterKind.value;
    if (!McpInstanceRegistry.supportsKind(detail, kind)) {
      mcpRegisterError.value = 'mcpRegisterKindUnsupported'.tr;
      return false;
    }
    final required = McpInstanceRegistry.requiredSecretNames(detail, kind);
    for (final name in required) {
      if (mcpSecretDrafts[name]?.trim().isNotEmpty != true) {
        mcpRegisterError.value = 'mcpRegisterSecretsMissing'.tr;
        return false;
      }
    }
    isRegisteringMcp.value = true;
    mcpRegisterError.value = '';
    try {
      final instanceId = McpInstanceRegistry.stableInstanceId(
        detail.identity,
        kind,
      );
      final previous = mcpLocalInstances.firstWhereOrNull(
        (item) => item.id == instanceId,
      );
      final record = await McpInstanceRegistry.upsert(
        hubRef: detail.identity,
        connectionKind: kind,
        configRevision: detail.configRevision,
        secretNames: required,
      );
      for (final name in required) {
        await McpInstanceSecrets.write(
          instanceId: record.id,
          secretName: name,
          value: mcpSecretDrafts[name]!.trim(),
        );
      }
      if (previous != null) {
        final dropped = previous.secretNames
            .where((name) => !required.contains(name))
            .toList();
        if (dropped.isNotEmpty) {
          await McpInstanceSecrets.deleteForInstance(
            instanceId: record.id,
            secretNames: dropped,
          );
        }
      }
      await _loadMcpLocalInstances();
      mcpSecretDrafts.clear();
      if (!Get.testMode) {
        NotificationService.instance.success(
          'mcpAddToLocal'.tr,
          'mcpRegisterSuccess'.tr,
        );
      }
      return true;
    } catch (error) {
      debugPrint('OpenTool MCP register: $error');
      mcpRegisterError.value = 'mcpRegisterFailed'.tr;
      return false;
    } finally {
      if (!isClosed) {
        isRegisteringMcp.value = false;
      }
    }
  }

  Future<void> removeMcpLocalInstance(String instanceId) async {
    final instance = mcpLocalInstances.firstWhereOrNull(
      (item) => item.id == instanceId,
    );
    if (instance == null) return;
    if (mcpProbingInstanceId.value == instanceId) {
      await stopMcpProbe();
    }
    mcpProbeByInstanceId.remove(instanceId);
    await McpInstanceSecrets.deleteForInstance(
      instanceId: instance.id,
      secretNames: instance.secretNames,
    );
    await McpInstanceRegistry.remove(instanceId);
    await _loadMcpLocalInstances();
  }

  McpProbeUiState mcpProbeStateFor(String instanceId) =>
      mcpProbeByInstanceId[instanceId] ?? const McpProbeUiState();

  Future<void> stopMcpProbe() async {
    await _mcpSupervisor.stop();
    mcpProbingInstanceId.value = '';
  }

  Future<OpenToolHubMcp?> _hubDetailForMcpInstance(
    McpHubInstance instance,
  ) async {
    var detail = selectedMcp.value?.identity == instance.hubRef
        ? selectedMcp.value
        : null;
    if (detail != null && (detail.hasHttp || detail.hasStdio)) {
      return detail;
    }
    final parts = instance.hubRef.split('/');
    if (parts.length != 2) return null;
    try {
      return await _getMcpClient()?.getMcp(parts[0], parts[1]);
    } catch (error) {
      debugPrint('OpenTool MCP hub detail: $error');
      return null;
    }
  }

  String get mcpLiteAgentExportActionLabelKey =>
      McpAgentRuntimeTierGate.sessionMcpToolsAvailable
      ? 'mcpExportToLiteAgent'
      : 'mcpExportWriteAgentConfig';

  Future<bool> exportMcpInstanceToLiteAgent(
    BuildContext context,
    String instanceId,
  ) async {
    if (mcpExportingInstanceId.value.isNotEmpty ||
        mcpProbingInstanceId.value.isNotEmpty) {
      return false;
    }
    final instance = mcpLocalInstances.firstWhereOrNull(
      (item) => item.id == instanceId,
    );
    if (instance == null) return false;

    await stopMcpProbe();

    if (!AgentServerService.instance.isRunning) {
      if (!Get.testMode) {
        NotificationService.instance.warning(
          'mcpExportToLiteAgent'.tr,
          'mcpExportAgentServerDown'.tr,
        );
      }
      return false;
    }

    final detail = await _hubDetailForMcpInstance(instance);
    if (detail == null) {
      if (!Get.testMode) {
        NotificationService.instance.error('error'.tr, 'mcpExportFailed'.tr);
      }
      return false;
    }

    final spec = McpLiteAgentExport.buildOpenSpec(
      hubDetail: detail,
      instance: instance,
    );
    if (spec == null) {
      if (!Get.testMode) {
        NotificationService.instance.warning(
          'mcpExportToLiteAgent'.tr,
          'mcpExportNoVerifiedConfig'.tr,
        );
      }
      return false;
    }

    final secretValues = <String>[];
    for (final name in instance.secretNames) {
      final value = await McpInstanceSecrets.read(
        instanceId: instance.id,
        secretName: name,
      );
      if (value != null && value.isNotEmpty) {
        secretValues.add(value);
      }
    }
    if (McpLiteAgentExport.openSpecLeaksSecretValues(
      config: spec,
      secretValues: secretValues,
    )) {
      if (!Get.testMode) {
        NotificationService.instance.error('error'.tr, 'mcpExportFailed'.tr);
      }
      return false;
    }

    List<AgentInfo> agents;
    try {
      agents = await LiteAgentApiService.instance.listAgents();
    } catch (error) {
      debugPrint('OpenTool MCP export agents: $error');
      if (!Get.testMode) {
        NotificationService.instance.error('error'.tr, 'mcpExportFailed'.tr);
      }
      return false;
    }
    if (agents.isEmpty) {
      if (!Get.testMode) {
        NotificationService.instance.warning(
          'mcpExportToLiteAgent'.tr,
          'mcpExportNoAgents'.tr,
        );
      }
      return false;
    }

    final agentId = await showMcpLiteAgentExportDialog(context);
    if (agentId == null || agentId.isEmpty) return false;

    mcpExportingInstanceId.value = instanceId;
    try {
      final agent = await LiteAgentApiService.instance.getAgent(agentId);
      if (agent == null) return false;

      if (McpLiteAgentExport.agentAlreadyHasSpec(
        agent.capability.openSpecList,
        spec,
      )) {
        if (!Get.testMode) {
          NotificationService.instance.info(
            'mcpExportToLiteAgent'.tr,
            'mcpExportDuplicate'.tr,
          );
        }
        return true;
      }

      final merged = McpLiteAgentExport.appendToAgent(
        agent.capability.openSpecList,
        spec,
      );
      final updated = AgentInfo(
        agentId: agent.agentId,
        name: agent.name,
        capability: agent.capability.copyWith(openSpecList: merged),
        subAgentList: agent.subAgentList,
      );
      final success = await LiteAgentApiService.instance.updateAgent(updated);
      if (!Get.testMode && success) {
        final bodyKey = McpAgentRuntimeTierGate.sessionMcpToolsAvailable
            ? 'mcpExportToLiteAgentSuccess'
            : 'mcpExportWrittenToAgentConfig';
        NotificationService.instance.success(
          mcpLiteAgentExportActionLabelKey.tr,
          bodyKey.tr,
        );
      }
      return success;
    } catch (error) {
      debugPrint('OpenTool MCP export: $error');
      if (!Get.testMode) {
        NotificationService.instance.error('error'.tr, 'mcpExportFailed'.tr);
      }
      return false;
    } finally {
      if (!isClosed && mcpExportingInstanceId.value == instanceId) {
        mcpExportingInstanceId.value = '';
      }
    }
  }

  Future<bool> probeMcpInstance(String instanceId) async {
    if (mcpProbingInstanceId.value.isNotEmpty) return false;
    final instance = mcpLocalInstances.firstWhereOrNull(
      (item) => item.id == instanceId,
    );
    if (instance == null) return false;

    isLoadingMcpDetail.value = true;
    OpenToolHubMcp? detail;
    try {
      detail = await _hubDetailForMcpInstance(instance);
    } finally {
      if (!isClosed) {
        isLoadingMcpDetail.value = false;
      }
    }
    if (detail == null) return false;

    mcpProbingInstanceId.value = instanceId;
    mcpProbeByInstanceId[instanceId] = const McpProbeUiState(
      status: McpProbeStatus.probing,
    );
    mcpProbeByInstanceId.refresh();

    try {
      final result = await _mcpSupervisor.probe(
        instance: McpHubInstanceRecord.fromRegistry(instance),
        hubDetail: detail,
      );
      mcpProbeByInstanceId[instanceId] = McpProbeUiState.fromResult(result);
      mcpProbeByInstanceId.refresh();
      if (!Get.testMode && result.isSuccess) {
        NotificationService.instance.success(
          'mcpProbeTest'.tr,
          'mcpProbeSuccess'.trParams({'count': '${result.toolNames.length}'}),
        );
      }
      return result.isSuccess;
    } catch (error) {
      debugPrint('OpenTool MCP probe: $error');
      mcpProbeByInstanceId[instanceId] = McpProbeUiState(
        status: McpProbeStatus.failed,
        message: 'mcpProbeFailed'.tr,
      );
      mcpProbeByInstanceId.refresh();
      return false;
    } finally {
      if (!isClosed && mcpProbingInstanceId.value == instanceId) {
        mcpProbingInstanceId.value = '';
      }
    }
  }

  bool isHubVersionLocal(OpenToolHubTool tool, String version) {
    final registry = tool.registry.isNotEmpty
        ? tool.registry
        : hubOrigin?.toString() ?? '';
    final digests = tool.artifactDigestsFor(version);
    if (registry.isEmpty || digests.isEmpty) return false;

    return servers.any((server) {
      final source = server.source;
      if (source?.kind != 'hub') return false;
      final serverRegistry = source?.registry ?? server.registry;
      if (_canonicalRegistry(serverRegistry) != _canonicalRegistry(registry)) {
        return false;
      }
      if (server.namespace != tool.namespace ||
          server.name != tool.name ||
          server.version != version) {
        return false;
      }
      final digest = server.artifact?.digest;
      return digest != null && digests.contains(digest);
    });
  }

  static String _canonicalRegistry(String value) =>
      value.trim().replaceFirst(RegExp(r'/+$'), '').toLowerCase();

  Future<bool> pullHubTool(OpenToolHubTool tool, String version) async {
    final origin = hubOrigin;
    if (origin == null || pullState.value?.isPulling == true) return false;
    final hubVersion = tool.versionFor(version);
    if (hubVersion == null || !hubVersion.isPullable) {
      final error = OpenToolOperationError(
        code: hubVersion?.isYanked == true
            ? 'TOOL_VERSION_YANKED'
            : 'TOOL_VERSION_UNAVAILABLE',
        message: 'Only an exact published or deprecated OpenTool version can be pulled',
      );
      pullState.value = OpenToolPullState(
        toolIdentity: tool.identity,
        version: version,
        status: OpenToolPullStatus.error,
        stage: 'resolving',
        error: error,
      );
      return false;
    }
    pullState.value = OpenToolPullState(
      toolIdentity: tool.identity,
      version: version,
      status: OpenToolPullStatus.pulling,
      stage: 'resolving',
    );
    hubError.value = '';
    try {
      final server = await facade.pull(
        registry: origin,
        namespace: tool.namespace,
        name: tool.name,
        version: version,
        onProgress: (progress) {
          final current = pullState.value;
          if (current == null || !current.isPulling) return;
          pullState.value = OpenToolPullState(
            toolIdentity: current.toolIdentity,
            version: current.version,
            status: OpenToolPullStatus.pulling,
            stage: progress.stage,
            percent: progress.percent ?? current.percent,
            downloadedBytes:
                progress.downloadedBytes ?? current.downloadedBytes,
            totalBytes: progress.totalBytes ?? current.totalBytes,
          );
        },
      );
      if (server == null) {
        if (pullState.value?.isPulling == true) {
          pullState.value = OpenToolPullState(
            toolIdentity: tool.identity,
            version: version,
            status: OpenToolPullStatus.cancelled,
            stage: 'cancelled',
          );
        }
        return false;
      }
      await refreshServers();
      pullState.value = OpenToolPullState(
        toolIdentity: tool.identity,
        version: version,
        status: OpenToolPullStatus.ready,
        stage: 'ready',
        percent: 100,
        server: server,
      );
      return true;
    } catch (error) {
      final normalized = OpenToolOperationError.from(error);
      debugPrint('OpenTool pull: $normalized');
      pullState.value = OpenToolPullState(
        toolIdentity: tool.identity,
        version: version,
        status: OpenToolPullStatus.error,
        stage: pullState.value?.stage ?? 'resolving',
        percent: pullState.value?.percent ?? 0,
        downloadedBytes: pullState.value?.downloadedBytes,
        totalBytes: pullState.value?.totalBytes,
        error: normalized,
      );
      return false;
    }
  }

  Future<void> cancelPull() async {
    final current = pullState.value;
    if (current == null || !current.isPulling) return;
    await facade.cancelPull();
    pullState.value = OpenToolPullState(
      toolIdentity: current.toolIdentity,
      version: current.version,
      status: OpenToolPullStatus.cancelled,
      stage: 'cancelled',
      percent: current.percent,
      downloadedBytes: current.downloadedBytes,
      totalBytes: current.totalBytes,
    );
  }

  void clearPullState() => pullState.value = null;

  Future<bool> runPulledServer() async {
    final server = pullState.value?.server;
    if (server == null || isRunningPulledServer.value) return false;
    if (pulledServerTool != null) {
      clearPullState();
      showAllTools.value = true;
      selectedTabIndex.value = OpenToolTabIndex.tools;
      return true;
    }
    isRunningPulledServer.value = true;
    try {
      final success = await runServer(server.id);
      if (success) {
        clearPullState();
        selectedTabIndex.value = OpenToolTabIndex.tools;
      }
      return success;
    } finally {
      isRunningPulledServer.value = false;
    }
  }

  void _showOperationError(Object error) {
    final normalized = OpenToolOperationError.from(error);
    debugPrint('OpenTool: $normalized');
    errorMessage.value = localizedOpenToolError(normalized);
  }

  void enterToolEditMode() {
    isToolEditMode.value = true;
    selectedToolIds.clear();
  }

  void exitToolEditMode() {
    isToolEditMode.value = false;
    selectedToolIds.clear();
  }

  void toggleToolSelection(String id) => selectedToolIds.contains(id)
      ? selectedToolIds.remove(id)
      : selectedToolIds.add(id);
  void selectAllTools() =>
      selectedToolIds.assignAll(tools.map((tool) => tool.id));
  void deselectAllTools() => selectedToolIds.clear();
  bool get allToolsSelected =>
      tools.isNotEmpty && selectedToolIds.length == tools.length;

  void enterServerEditMode() {
    isServerEditMode.value = true;
    selectedServerIds.clear();
  }

  void exitServerEditMode() {
    isServerEditMode.value = false;
    selectedServerIds.clear();
  }

  void toggleServerSelection(String id) => selectedServerIds.contains(id)
      ? selectedServerIds.remove(id)
      : selectedServerIds.add(id);
  void selectAllServers() =>
      selectedServerIds.assignAll(filteredServers.map((server) => server.id));
  void deselectAllServers() => selectedServerIds.clear();
  bool get allServersSelected {
    final visibleIds = filteredServers.map((server) => server.id).toSet();
    return visibleIds.isNotEmpty &&
        visibleIds.every(selectedServerIds.contains);
  }

  Future<int> batchStartTools() =>
      _batchTools((tool) => facade.startTool(tool.id), where: canStartTool);

  Future<int> batchStopTools() => _batchTools(
    (tool) => facade.stopTool(tool.id),
    where: (tool) => tool.isRunning,
  );

  Future<int> batchDeleteTools() => _batchTools((tool) async {
    await facade.deleteTool(tool.id);
    _toolFunctionsCache.remove(tool.id);
  });

  Future<int> _batchTools(
    Future<void> Function(ToolDto tool) action, {
    bool Function(ToolDto tool)? where,
  }) async {
    if (selectedToolIds.isEmpty) return 0;
    isBatchOperating.value = true;
    var failed = 0;
    OpenToolOperationError? firstError;
    try {
      final targets = tools
          .where((tool) => selectedToolIds.contains(tool.id))
          .where(where ?? (_) => true)
          .toList();
      for (final tool in targets) {
        try {
          await action(tool);
        } catch (error) {
          failed++;
          firstError ??= OpenToolOperationError.from(error);
          debugPrint('OpenTool batch operation: $error');
        }
      }
      await refreshTools();
    } finally {
      isBatchOperating.value = false;
      exitToolEditMode();
    }
    if (failed > 0) {
      errorMessage.value = failed == 1
          ? localizedOpenToolError(firstError)
          : 'batchToolOperationFailed'.trParams({'count': '$failed'});
    }
    return failed;
  }

  Future<int> batchRunServers() async {
    if (selectedServerIds.isEmpty) return 0;
    isBatchOperating.value = true;
    var failed = 0;
    OpenToolOperationError? firstError;
    try {
      final targets = servers.where(
        (server) => selectedServerIds.contains(server.id) && server.canRunNow,
      );
      for (final server in targets) {
        try {
          await facade.createTool(server.id);
        } catch (error) {
          failed++;
          firstError ??= OpenToolOperationError.from(error);
          debugPrint('OpenTool batch run: $error');
        }
      }
      await refreshTools();
    } finally {
      isBatchOperating.value = false;
      exitServerEditMode();
    }
    selectedTabIndex.value = OpenToolTabIndex.tools;
    if (failed > 0) {
      errorMessage.value = failed == 1
          ? localizedOpenToolError(firstError)
          : 'batchRunFailed'.trParams({'count': '$failed'});
    }
    return failed;
  }

  Future<int> batchDeleteServers() async {
    if (selectedServerIds.isEmpty) return 0;
    isBatchOperating.value = true;
    var skipped = 0;
    try {
      for (final id in selectedServerIds.toList()) {
        final server = servers.firstWhereOrNull((item) => item.id == id);
        if (server == null || server.isProtected || !server.canRemove) {
          skipped++;
        } else {
          try {
            await facade.deleteServer(id);
          } catch (_) {
            skipped++;
          }
        }
      }
      await refreshServers();
    } finally {
      isBatchOperating.value = false;
      exitServerEditMode();
    }
    return skipped;
  }
}
