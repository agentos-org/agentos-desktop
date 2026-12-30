import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:agentos_runtime/agentos_runtime.dart';
import 'package:archive/archive_io.dart';
import 'package:opentool_daemon/opentool_daemon_client.dart';
import 'package:opentool_dart/opentool_client.dart';

enum OpenToolDaemonMode { ready, incompatible, down }

class OpenToolDaemonStatus {
  const OpenToolDaemonStatus({required this.mode, this.version, this.error});

  final OpenToolDaemonMode mode;
  final VersionDto? version;
  final OpenToolOperationError? error;

  bool supports(String capability) =>
      version?.capabilities.contains(capability) ?? false;
}

class OpenToolOperationError implements Exception {
  const OpenToolOperationError({
    required this.code,
    required this.message,
    this.retryable = false,
    this.requestId,
  });

  final String code;
  final String message;
  final bool retryable;
  final String? requestId;

  factory OpenToolOperationError.from(Object error) {
    if (error is OpenToolOperationError) return error;
    if (error is DaemonApiException) {
      return OpenToolOperationError(
        code: error.code,
        message: error.message,
        retryable: error.retryable,
        requestId: error.requestId,
      );
    }
    return OpenToolOperationError(
      code: 'OPENTOOL_OPERATION_FAILED',
      message: error.toString(),
    );
  }

  @override
  String toString() => '$code: $message';
}

class OpenToolPullProgress {
  const OpenToolPullProgress({
    required this.stage,
    this.percent,
    this.downloadedBytes,
    this.totalBytes,
  });

  final String stage;
  final int? percent;
  final int? downloadedBytes;
  final int? totalBytes;
}

/// Desktop's thinnest orchestration layer over the daemon's official Client.
class OpenToolDaemonFacade {
  OpenToolDaemonFacade()
    : _client = DaemonClient(
        host: '127.0.0.1',
        port: OpentoolDaemonService.instance.currentPort,
      );

  final DaemonClient _client;
  StreamSubscription<PullEvent>? _pullSubscription;
  Completer<OpenToolServerDto?>? _pullCompleter;
  bool _pullCancelled = false;

  bool get hasActivePull => _pullSubscription != null;

  Future<OpenToolDaemonStatus> probe() async {
    try {
      final version = await _client.getVersion().timeout(
        const Duration(seconds: 5),
      );
      final ready =
          version.name == 'OpenTool Daemon' &&
          version.apiVersion >= 2 &&
          version.capabilities.contains('artifactRegistryV2');
      return OpenToolDaemonStatus(
        mode: ready
            ? OpenToolDaemonMode.ready
            : OpenToolDaemonMode.incompatible,
        version: version,
      );
    } catch (error) {
      return OpenToolDaemonStatus(
        mode: OpenToolDaemonMode.down,
        error: OpenToolOperationError.from(error),
      );
    }
  }

  Future<List<OpenToolServerDto>> listServers() => _client.listServer();

  Future<List<ToolDto>> listTools({required bool all}) =>
      _client.listTool(all ? '1' : '0');

  Future<Stream<void>> watchToolChanges() async {
    await _require('toolEventsV1');
    final tokenPath = OpentoolDaemonService.hostTokenFilePath;
    if (tokenPath == null || tokenPath.isEmpty) {
      throw const OpenToolOperationError(
        code: 'HOST_AUTH_REQUIRED',
        message: 'OpenTool host credential is unavailable',
      );
    }
    final token = (await File(tokenPath).readAsString()).trim();
    if (token.isEmpty) {
      throw const OpenToolOperationError(
        code: 'HOST_AUTH_REQUIRED',
        message: 'OpenTool host credential is empty',
      );
    }
    final events = await _client.subscribeToolEvents(
      hostToken: token,
      snapshot: false,
    );
    return events.map<void>((_) {});
  }

  Future<OpenToolServerDto> importServer(String path) async {
    await _ensureReady();
    await validateImportPlatform(path);
    return _client.importServer(path);
  }

  /// Reads only the bundle manifest so older daemons that report a platform
  /// mismatch as INTERNAL_ERROR can still produce an actionable client error.
  static Future<void> validateImportPlatform(
    String path, {
    String? operatingSystem,
    String? cpuArchitecture,
  }) async {
    InputFileStream? input;
    Archive? archive;
    try {
      input = InputFileStream(path);
      archive = ZipDecoder().decodeStream(input, verify: true);
      final manifestEntry = archive.files.singleWhere(
        (entry) => entry.name == 'Opentoolfile.json',
      );
      if (manifestEntry.size > 1024 * 1024) return;
      final bytes = manifestEntry.readBytes();
      if (bytes == null) return;
      final manifest = jsonDecode(utf8.decode(bytes));
      if (manifest is! Map<String, dynamic>) return;

      final bundleOs = (manifest['os'] as String?)?.trim().toLowerCase();
      final bundleArch = (manifest['cpuArch'] as String?)?.trim().toLowerCase();
      final currentOs = (operatingSystem ?? Platform.operatingSystem)
          .toLowerCase();
      final currentArch =
          cpuArchitecture?.toLowerCase() ?? _currentCpuArchitecture();
      final osMismatch = bundleOs != null && bundleOs != currentOs;
      final archMismatch =
          bundleArch != null &&
          currentArch != null &&
          bundleArch != currentArch;
      if (osMismatch || archMismatch) {
        throw OpenToolOperationError(
          code: 'PLATFORM_MISMATCH',
          message:
              'Server platform $bundleOs-${bundleArch ?? 'unknown'} is not '
              'compatible with $currentOs-${currentArch ?? 'unknown'}',
        );
      }
    } on OpenToolOperationError {
      rethrow;
    } catch (_) {
      // Let the daemon return the canonical validation error for malformed or
      // unreadable bundles. This preflight only specializes platform mismatch.
    } finally {
      if (archive != null) {
        for (final entry in archive.files) {
          await entry.close();
        }
      }
      await input?.close();
    }
  }

  static String? _currentCpuArchitecture() {
    final abi = Abi.current().toString().toLowerCase();
    if (abi.contains('arm64')) return 'arm64';
    if (abi.contains('x64')) return 'x64';
    return null;
  }

  Future<ServerDeleteResultDto> deleteServer(String id) async {
    await _ensureReady();
    return _client.deleteServerDetailed(id);
  }

  Future<void> stopTool(String id) async {
    await _ensureReady();
    await _client.stopTool(id);
  }

  Future<void> deleteTool(String id) async {
    await _ensureReady();
    await _client.deleteTool(id);
  }

  Future<OpenTool?> loadTool(String id) => _client.loadTool(id);

  Future<void> startTool(String id) async {
    await _requireAll(const ['toolMaterializationV1', 'startToolTerminalV1']);
    await _client.startTool(
      id,
      onData: (_) {},
      onError: (_) {},
      timeoutSeconds: 90,
    );
  }

  Future<ToolDto> createTool(String serverId) async {
    await _require('toolMaterializationV1');
    final existing = (await _client.listTool('1'))
        .where((tool) => tool.serverId == serverId)
        .map((tool) => tool.id)
        .toSet();
    await _client.runServer(serverId, '127.0.0.1', timeoutSeconds: 90);
    final ready = selectReadyToolCandidate(
      tools: await _client.listTool('1'),
      serverId: serverId,
      existingToolIds: existing,
    );
    if (ready != null) return ready;
    throw const OpenToolOperationError(
      code: 'TOOL_NOT_READY',
      message: 'Daemon completed the Server run without a running Tool',
      retryable: true,
    );
  }

  /// Resolves the Tool produced by an idempotent Server run.
  ///
  /// The daemon owns one Tool per logical Server identity. It can therefore
  /// return an already-running Tool instead of creating a new Tool. Prefer a
  /// newly-created Tool when present, then fall back to the reused Tool.
  static ToolDto? selectReadyToolCandidate({
    required Iterable<ToolDto> tools,
    required String serverId,
    required Set<String> existingToolIds,
  }) {
    ToolDto? reused;
    for (final tool in tools) {
      if (tool.serverId != serverId || tool.status != 'running') continue;
      if (!existingToolIds.contains(tool.id)) return tool;
      reused ??= tool;
    }
    return reused;
  }

  Future<OpenToolServerDto?> pull({
    required Uri registry,
    required String namespace,
    required String name,
    required String version,
    required void Function(OpenToolPullProgress progress) onProgress,
  }) async {
    if (hasActivePull) {
      throw const OpenToolOperationError(
        code: 'PULL_IN_PROGRESS',
        message: 'Another OpenTool pull is already running',
      );
    }
    await _require('pullSseV1');
    _validateReference(namespace, name, version);
    _pullCancelled = false;
    final completer = Completer<OpenToolServerDto?>();
    _pullCompleter = completer;
    final stream = _client.pullServerEvents(
      PullInfoDto(
        registry: registry.toString(),
        namespace: namespace,
        name: name,
        version: version,
        client: 'desktop',
      ),
    );
    _pullSubscription = stream.listen(
      (event) {
        switch (event) {
          case PullStarted(:final data):
            onProgress(OpenToolPullProgress(stage: data.stage));
          case PullProgress(:final data):
            onProgress(
              OpenToolPullProgress(
                stage: data.stage,
                percent: data.percent,
                downloadedBytes: data.downloadedBytes,
                totalBytes: data.totalBytes,
              ),
            );
          case PullCompleted(:final data):
            onProgress(OpenToolPullProgress(stage: data.stage, percent: 100));
            if (!completer.isCompleted) completer.complete(data.server);
          case PullFailed(:final data):
            if (!completer.isCompleted) {
              completer.completeError(
                OpenToolOperationError(
                  code: data.code,
                  message: data.message,
                  retryable: data.retryable,
                  requestId: data.requestId,
                ),
              );
            }
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted && !_pullCancelled) {
          completer.completeError(OpenToolOperationError.from(error), stack);
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          if (_pullCancelled) {
            completer.complete(null);
          } else {
            completer.completeError(
              const OpenToolOperationError(
                code: 'PULL_INCOMPLETE',
                message: 'Pull stream closed before completion',
                retryable: true,
              ),
            );
          }
        }
      },
      cancelOnError: true,
    );
    try {
      return await completer.future;
    } finally {
      await _pullSubscription?.cancel();
      _pullSubscription = null;
      _pullCompleter = null;
    }
  }

  Future<void> cancelPull() async {
    _pullCancelled = true;
    await _pullSubscription?.cancel();
    if (!(_pullCompleter?.isCompleted ?? true)) {
      _pullCompleter!.complete(null);
    }
    _pullSubscription = null;
  }

  Future<void> _require(String capability) async {
    await _requireAll([capability]);
  }

  Future<void> _requireAll(Iterable<String> capabilities) async {
    final status = await _ensureReady();
    for (final capability in capabilities) {
      if (!status.supports(capability)) {
        throw OpenToolOperationError(
          code: 'CAPABILITY_REQUIRED',
          message: 'OpenTool daemon capability $capability is required',
        );
      }
    }
  }

  Future<OpenToolDaemonStatus> _ensureReady() async {
    final status = await probe();
    if (status.mode != OpenToolDaemonMode.ready) {
      throw const OpenToolOperationError(
        code: 'DAEMON_VERSION_MISMATCH',
        message: 'A compatible OpenTool daemon API V2 is required',
      );
    }
    return status;
  }

  static void _validateReference(
    String namespace,
    String name,
    String version,
  ) {
    final part = RegExp(r'^[a-z0-9]+(?:[._-][a-z0-9]+)*$');
    final semver = RegExp(
      r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
      r'(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?'
      r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
    );
    if (!part.hasMatch(namespace) ||
        !part.hasMatch(name) ||
        !semver.hasMatch(version)) {
      throw const OpenToolOperationError(
        code: 'INVALID_REFERENCE',
        message: 'A namespace/name and exact SemVer are required',
      );
    }
  }
}
