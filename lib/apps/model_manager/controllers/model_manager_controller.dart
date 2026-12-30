import 'dart:async';
import 'package:agentos_runtime/kernel.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;
import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:logging/logging.dart';
import '../../../services/remote/model/remote_model_dto.dart';
import '../../../services/remote/remote_api_service.dart';
import '../../../services/system/notification_service.dart';
import '../../../kernel/event/event_bus.dart';
import '../../../kernel/event/events.dart';
import '../../../shared/logging/app_logger.dart';
import '../models/model_info.dart';
import '../models/platform_model_group.dart';

/// Directory check result before "Restore the default cache directory"
///
/// Only generated when the directory currently in use (or configured but temporarily unreachable) is not the system default,
/// and the UI uses it to decide whether to pop up a confirmation dialog and which options the dialog offers.
class CacheDirRestoreInfo {
  const CacheDirRestoreInfo({
    required this.currentDir,
    required this.defaultDir,
    required this.accessible,
  });

  /// Custom cache directory currently configured
  final String currentDir;

  /// System default cache directory
  final String defaultDir;

  /// Whether the custom directory is currently accessible (model files in it cannot be migrated when it is inaccessible)
  final bool accessible;
}

/// Model management controller
class ModelManagerController extends GetxController {
  static final Logger _logger = AppLogger.modelManager;

  /// Special key in downloadStatus marking an "interrupted download" (translated in the UI layer)
  static const kDownloadInterruptedKey = '__downloadInterrupted__';
  
  /// Recommended model list (filtered by system memory + sorted by score)
  final RxList<ModelInfo> models = <ModelInfo>[].obs;
  
  /// Full built-in model list (not filtered by memory, sorted by score only)
  final RxList<ModelInfo> allBuiltinModels = <ModelInfo>[].obs;
  
  final RxString selectedModelId = ''.obs;
  final RxInt currentTab = 0.obs;
  
  // Search keyword
  final RxString searchQuery = ''.obs;
  
  // Whether the recommended filter is used (default true, showing the recommended list filtered by memory)
  final RxBool isRecommendedFilter = true.obs;
  
  // Model type filter (null means "all", only effective when isRecommendedFilter=false)
  final Rx<ModelTask?> selectedTypeFilter = Rx<ModelTask?>(null);

  /// Tasks that have a secondary Modality filter (see [supportsModalitySubFilter]).
  ///
  /// Chat and decision models both declare their input modalities (text / image / audio / video) and show them on the
  /// model card, so the library can be narrowed down by them. The other tasks are fixed by the task itself.
  static const Set<ModelTask> modalitySubFilterTasks = {
    ModelTask.chat,
    ModelTask.decision,
  };

  /// Whether [task] has a secondary Modality filter. A null task ("All") has none.
  static bool supportsModalitySubFilter(ModelTask? task) =>
      task != null && modalitySubFilterTasks.contains(task);

  // Secondary filter: input Modality (only effective when [supportsModalitySubFilter] holds for selectedTypeFilter)
  // null means no Modality filtering (show all models of the selected type)
  final Rx<Modality?> selectedModalityFilter = Rx<Modality?>(null);
  
  // System information
  final Rx<SystemInfo?> systemInfo = Rx<SystemInfo?>(null);
  
  // Service state managed by model type (each type runs one model independently)
  final RxMap<ModelTask, LlamaServerStatus> serverStatusMap = <ModelTask, LlamaServerStatus>{}.obs;
  
  // API ports managed by model type
  final RxMap<ModelTask, int> apiPortMap = <ModelTask, int>{}.obs;
  
  // Download state
  final RxMap<String, String> downloadStatus = <String, String>{}.obs;
  
  // Model whose API documentation is currently being viewed (used to show the detail page)
  final Rx<ModelInfo?> apiDocsModel = Rx<ModelInfo?>(null);
  
  // Setting: auto-run switch (on by default)
  final RxBool autoRunEnabled = true.obs;
  
  // Setting: list of model IDs from the last run (supports several models)
  final RxList<String> lastRunModelIds = <String>[].obs;
  
  // Setting: Kernel run mode (default balanced)
  final Rx<KernelMode> kernelMode = KernelMode.balanced.obs;
  
  // Setting: custom cache directory
  final RxBool customCacheDirEnabled = false.obs;
  final RxString customCacheDir = ''.obs;
  final RxString currentCacheDir = ''.obs;

  // Migration state
  final RxBool isMigrating = false.obs;
  final Rx<MigrationPhase> migrationPhase = MigrationPhase.idle.obs;
  final RxDouble migrationProgress = 0.0.obs;
  final RxString migrationCurrentFile = ''.obs;

  StreamSubscription? _migrationSubscription;

  // Remote model list (platform models, cloud-synced)
  final RxList<ModelInfo> remoteModels = <ModelInfo>[].obs;
  
  // Custom remote model list (managed manually and locally)
  final RxList<ModelInfo> customRemoteModels = <ModelInfo>[].obs;

  // Third-party app model list
  final RxList<ModelInfo> appModels = <ModelInfo>[].obs;

  /// Apps collapsed on the app models page (keyed by [ModelInfo.appGroupKey]).
  ///
  /// Kept in the controller rather than in the widget State: list items get recycled by ListView, and the State would be lost or misaligned.
  final RxSet<String> collapsedAppKeys = <String>{}.obs;

  /// Platform model groups collapsed on the platform models page (keyed by [PlatformModelGroup.key]).
  ///
  /// Kept in the controller for the same reason as [collapsedAppKeys].
  final RxSet<String> collapsedPlatformGroupKeys = <String>{}.obs;

  /// Models whose App has a current subscription, including disabled models
  /// that are still visible for management.
  Iterable<ModelInfo> get visibleAppModels => appModels.where(
    (model) => ModelStore.instance.isAppModelOwnerSubscribed(
      model.appBundleId ?? '',
    ),
  );

  /// All non-disabled remote models (platform + custom + connected app).
  List<ModelInfo> get allRemoteModels => [
    ...remoteModels.where((m) => !m.isDisabled),
    ...customRemoteModels.where((m) => !m.isDisabled),
    ...visibleAppModels.where(
      (m) => !m.isDisabled && m.modelEndpoints.isNotEmpty,
    ),
  ];
  
  /// Open the API documentation detail page of a model
  void openApiDocs(ModelInfo model) {
    apiDocsModel.value = model;
  }
  
  /// Close the API documentation detail page
  void closeApiDocs() {
    apiDocsModel.value = null;
  }

  StreamSubscription? _statusSubscription;
  StreamSubscription<AuthEvent>? _authSubscription;

  /// Billing event subscription, see [startBillingEventListener].
  StreamSubscription<BillingEvent>? _billingSubscription;

  /// ModelStore change subscription: when an external App registers/modifies/unregisters/enables-disables an app model through the ModelKit API,
  /// the latest list is synced to [appModels] automatically, so the app models page needs no manual refresh.
  StreamSubscription<void>? _appModelsStoreSubscription;
  
  // Initialization-complete flag
  final Completer<void> _initCompleter = Completer<void>();
  bool _isInitialized = false;
  
  /// Whether initialization has completed
  bool get isInitialized => _isInitialized;
  
  /// Wait for initialization to complete
  Future<void> waitForInitialization() => _initCompleter.future;

  @override
  void onInit() {
    super.onInit();
    _initAsync();
  }

  Future<void> _initAsync() async {
    // Get the system information
    systemInfo.value = await SystemInfoService.instance.getSystemInfo();
    
    // Load the settings
    await _loadSettings();
    
    // Apply the custom cache directory setting
    await _applyCustomCacheDir();
    
    // Check for unfinished migrations
    await _checkPendingMigration();
    
    // Sync the Kernel run mode
    _syncKernelMode();
    
    // Initialize the model list
    await _initModels();
    
    // Load remote models (platform + custom + app)
    await _loadRemoteModels();
    await _loadCustomRemoteModels();
    // Subscribe first and load afterwards, so that writes by external Apps between loading and subscribing are not missed
    startAppModelsAutoRefresh();
    await _loadAppModels();

    // Listen for auth events and refresh the remote models automatically on login/logout (no dependency on the UI layer)
    _authSubscription = eventBus.on<AuthEvent>().listen((event) {
      if (event is AuthLoginEvent) {
        _loadRemoteModels();
      } else if (event is AuthLogoutEvent) {
        clearRemoteModels();
      }
    });

    // Reload the platform models when the pay-as-you-go strategy changes (the server resolves the billing route per request)
    startBillingEventListener();
    
    // Note: the auto-run logic has moved to Bootstrap.initialize(), executed after the whole AgentOS cold start
    
    // Listen to the LlamaService state (handled by model ID)
    _statusSubscription = LlamaService.instance.statusStream.listen((status) {
      if (status.modelType != null) {
        final type = status.modelType!;
        final modelId = status.modelId;
        
        // Update the state by type (for display)
        serverStatusMap[type] = status;
        if (status.port != null) {
          apiPortMap[type] = status.port!;
        }
        // If the service stopped, remove the port record
        if (status.state == LlamaServerState.stopped) {
          apiPortMap.remove(type);
        }
        
        // Sync the isRunning state of the given model
        if (modelId != null) {
          _syncModelRunningStateById(modelId, status.state == LlamaServerState.running);
        }
      }
    });
    
    // Listen to the WhisperService state (for ASR models)
    WhisperService.instance.statusStream.listen((status) {
      final llamaStatus = LlamaServerStatus(
        state: _convertWhisperState(status.state),
        message: status.message,
        port: status.port,
        modelType: ModelTask.asr,
        modelId: status.modelId,
      );
      serverStatusMap[ModelTask.asr] = llamaStatus;
      if (status.port != null) {
        apiPortMap[ModelTask.asr] = status.port!;
      }
      if (status.state == WhisperServerState.stopped) {
        apiPortMap.remove(ModelTask.asr);
      }
      
      final modelId = status.modelId ?? WhisperService.instance.runningModelId;
      if (modelId != null) {
        _syncModelRunningStateById(modelId, status.state == WhisperServerState.running);
        if (status.state == WhisperServerState.stopped) {
          _removeFromLastRunModels(modelId);
        }
      }
    });
    
    // Listen to the TtsService state (for TTS models)
    TtsService.instance.statusStream.listen((status) {
      final llamaStatus = LlamaServerStatus(
        state: _convertTtsState(status.state),
        message: status.message,
        port: status.port,
        modelType: ModelTask.tts,
        modelId: status.modelId,
      );
      serverStatusMap[ModelTask.tts] = llamaStatus;
      if (status.port != null) {
        apiPortMap[ModelTask.tts] = status.port!;
      }
      if (status.state == TtsServerState.stopped) {
        apiPortMap.remove(ModelTask.tts);
      }
      
      final modelId = status.modelId ?? TtsService.instance.runningModelId;
      if (modelId != null) {
        _syncModelRunningStateById(modelId, status.state == TtsServerState.running);
        if (status.state == TtsServerState.stopped) {
          _removeFromLastRunModels(modelId);
        }
      }
    });
    
    // Start monitoring the accessibility of the cache directory
    _startCacheDirMonitor();
    
    // Mark initialization as complete
    _isInitialized = true;
    if (!_initCompleter.isCompleted) {
      _initCompleter.complete();
    }
  }
  
  /// Sync the running state by model ID
  void _syncModelRunningStateById(String modelId, bool isRunning) {
    bool hasChanges = false;
    for (final model in models) {
      if (model.id == modelId) {
        if (model.isRunning != isRunning) {
          model.isRunning = isRunning;
          model.isStarting = false;
          hasChanges = true;
        }
        break;
      }
    }
    
    for (final model in allBuiltinModels) {
      if (model.id == modelId) {
        if (model.isRunning != isRunning) {
          model.isRunning = isRunning;
          model.isStarting = false;
          hasChanges = true;
        }
        break;
      }
    }
    
    if (hasChanges) {
      models.refresh();
      allBuiltinModels.refresh();
    }
  }
  
  /// Convert WhisperServerState to LlamaServerState
  LlamaServerState _convertWhisperState(WhisperServerState state) {
    switch (state) {
      case WhisperServerState.stopped:
        return LlamaServerState.stopped;
      case WhisperServerState.starting:
        return LlamaServerState.starting;
      case WhisperServerState.running:
        return LlamaServerState.running;
      case WhisperServerState.error:
        return LlamaServerState.error;
    }
  }

  /// Convert TtsServerState to LlamaServerState
  LlamaServerState _convertTtsState(TtsServerState state) {
    switch (state) {
      case TtsServerState.stopped:
        return LlamaServerState.stopped;
      case TtsServerState.starting:
        return LlamaServerState.starting;
      case TtsServerState.running:
        return LlamaServerState.running;
      case TtsServerState.error:
        return LlamaServerState.error;
    }
  }

  @override
  void onClose() {
    _statusSubscription?.cancel();
    _authSubscription?.cancel();
    _billingSubscription?.cancel();
    _appModelsStoreSubscription?.cancel();
    _migrationSubscription?.cancel();
    _cacheDirCheckTimer?.cancel();
    super.onClose();
  }

  /// Initialize the model list
  /// 
  /// Load both the recommended list (filtered by memory + sorted by score) and the full list (not filtered or sorted)
  /// Then resume the downloads left unfinished before the process last shut down
  Future<void> _initModels() async {
    // Recommended list: filtered by memory + sorted by score
    final recommendedSources = await ModelRepository.instance.getFilteredAndSortedModels(
      systemInfo: systemInfo.value,
    );
    final recommendedList = recommendedSources.map((s) => ModelInfo.fromSource(s)).toList();
    await _updateLocalModelStatus(recommendedList);
    _restoreRunningStatus(recommendedList);
    models.value = recommendedList;

    // Full list: not filtered, not sorted by score
    final allSources = await ModelRepository.instance.getAllSortedModels();
    final allList = allSources.map((s) => ModelInfo.fromSource(s)).toList();
    await _updateLocalModelStatus(allList);
    _restoreRunningStatus(allList);
    allBuiltinModels.value = allList;
    
    // Resume the download state left unfinished before the process last shut down
    await _restoreInterruptedDownloads();
  }
  
  /// Resume the downloads left unfinished before the process last shut down
  /// 
  /// Check the persisted download state records and set the corresponding models to the paused state
  /// The user can manually click to resume the download
  Future<void> _restoreInterruptedDownloads() async {
    final interrupted = await ModelRepository.instance.getInterruptedDownloads();
    if (interrupted.isEmpty) return;
    
    _logger.info('Resuming ${interrupted.length} interrupted download task(s)');
    
    for (final state in interrupted) {
      final instances = _findModelById(state.modelId);
      if (instances.isEmpty) {
        _logger.warning('Resume download: model ${state.modelId} not found, removing persisted record');
        await ModelRepository.instance.removeDownloadState(state.modelId);
        continue;
      }
      
      // If the model has already been downloaded, remove the persisted record
      if (instances.first.isDownloaded) {
        await ModelRepository.instance.removeDownloadState(state.modelId);
        continue;
      }
      
      // Set to the paused state, so the user can resume manually
      _updateAllInstances(state.modelId, (m) {
        m.downloadState = DownloadState.paused;
        m.downloadProgress = state.progress;
      });
      // Store the translation key rather than the translated result, to avoid translation failures when the locale is not ready during initialization
      downloadStatus[state.modelId] = kDownloadInterruptedKey;
      
      _logger.fine('Restoring download state: ${state.modelId}, progress: ${(state.progress * 100).toStringAsFixed(1)}%');
    }
  }
  
  /// Restore the running state of models
  void _restoreRunningStatus(List<ModelInfo> modelList) {
    // Get all running Llama instances
    final runningInstances = LlamaService.instance.runningInstances;
    for (final instance in runningInstances) {
      final modelId = instance.currentModelId;
      if (modelId != null) {
        for (final model in modelList) {
          if (model.id == modelId) {
            model.isRunning = true;
            break;
          }
        }
      }
    }
    
    // Whisper service (ASR models)
    if (WhisperService.instance.isRunning) {
      final runningModelId = WhisperService.instance.runningModelId;
      if (runningModelId != null) {
        for (final model in modelList) {
          if (model.id == runningModelId) {
            model.isRunning = true;
            break;
          }
        }
      }
    }
    
    // TTS service (supports several instances running at the same time)
    for (final ttsInstance in TtsService.instance.runningInstances) {
      final runningModelId = ttsInstance.currentModelId;
      if (runningModelId != null) {
        for (final model in modelList) {
          if (model.id == runningModelId) {
            model.isRunning = true;
            break;
          }
        }
      }
    }
  }

  /// Update the local download state of models
  Future<void> _updateLocalModelStatus(List<ModelInfo> modelList) async {
    final localModels = await ModelRepository.instance.getLocalModels();
    final importedMeta = await ModelRepository.instance.getImportedModelsMeta();
    final activeDownloads = ModelRepository.instance.getActiveDownloadTasks();
    
    // Record the local model IDs already handled
    final processedIds = <String>{};
    
    // Update the download state of built-in models
    for (final model in modelList) {
      final local = localModels.where((l) => l.modelId == model.id).firstOrNull;
      if (local != null) {
        model.isDownloaded = true;
        model.downloadProgress = 1.0;
        model.localPath = local.filePath;
        model.actualSizeBytes = local.sizeBytes;
        processedIds.add(model.id);
      } else {
        // Check whether there are active download tasks
        final downloadTask = activeDownloads[model.id];
        if (downloadTask != null) {
          model.downloadState = downloadTask.state;
          model.downloadProgress = downloadTask.progress;
          downloadStatus[model.id] = downloadTask.state == DownloadState.paused ? 'paused'.tr : 'downloadingProgress'.tr;
          // Set the callbacks again to receive progress updates
          _setupDownloadCallbacks(model.id, downloadTask);
        }
      }
    }
    
    // Add imported non-built-in models
    for (final local in localModels) {
      if (processedIds.contains(local.modelId)) continue;

      final meta = importedMeta[local.modelId];
      if (meta != null) {
        final effectiveDisplayName =
            meta.displayName.isNotEmpty ? meta.displayName : local.modelId;
        final effectiveAlias =
            meta.alias.isNotEmpty ? meta.alias : local.modelId;
        final effectiveDescription = meta.description.isNotEmpty
            ? meta.description
            : 'importedLocalModel'.tr;
        // Create the ModelInfo from the saved full metadata (restoring task / modalities /
        // capabilities / displayName / alias / description and the local mmproj/vocoder paths)
        final importedModel = ModelInfo(
          id: local.modelId,
          name: local.fileName,
          displayName: effectiveDisplayName,
          alias: effectiveAlias,
          description: effectiveDescription,
          descriptionZh: effectiveDescription,
          size: local.sizeDisplay,
          parameters: 'unknown'.tr,
          quantization: _extractQuantization(local.fileName),
          task: meta.task,
          inputModalities: meta.inputModalities,
          outputModalities: meta.outputModalities,
          capabilities: meta.capabilities,
          isDownloaded: true,
          downloadProgress: 1.0,
          localPath: local.filePath,
          actualSizeBytes: local.sizeBytes,
        )
          ..localMmprojPath = meta.mmprojPath
          ..localVocoderPath = meta.vocoderPath;
        modelList.add(importedModel);
      } else {
        // Local models without metadata default to the text generation type
        final importedModel = ModelInfo(
          id: local.modelId,
          name: local.fileName,
          displayName: local.modelId,
          alias: local.modelId,
          description: 'localModel'.tr,
          size: local.sizeDisplay,
          parameters: 'unknown'.tr,
          quantization: _extractQuantization(local.fileName),
          task: ModelTask.chat,
          isDownloaded: true,
          downloadProgress: 1.0,
          localPath: local.filePath,
          actualSizeBytes: local.sizeBytes,
        );
        modelList.add(importedModel);
      }
    }
    
    // Load the ctx-size configuration of each model, and proactively write default values for downloaded models that have no record
    final ctxSizes = await ModelRepository.instance.getAllModelContextSizes();
    for (final m in modelList) {
      final saved = ctxSizes[m.id];
      if (saved != null) {
        m.contextSize = saved;
      } else if (m.isDownloaded) {
        await ModelRepository.instance.setModelContextSize(m.id, m.defaultContextSize);
      }
    }
  }
  
  /// Sync the download state of the given model from models to allBuiltinModels
  void _syncDownloadStateToAllModels(String modelId) {
    final src = models.where((m) => m.id == modelId).firstOrNull;
    final dst = allBuiltinModels.where((m) => m.id == modelId).firstOrNull;
    if (src == null || dst == null || identical(src, dst)) return;

    dst.downloadState = src.downloadState;
    dst.downloadProgress = src.downloadProgress;
    dst.isDownloaded = src.isDownloaded;
    dst.localPath = src.localPath;
    dst.actualSizeBytes = src.actualSizeBytes;
    allBuiltinModels.refresh();
  }

  /// Make sure the model's contextSize is persisted to disk (the default is written only when the user has not set it manually)
  Future<void> _ensureDefaultContextSize(String modelId, int defaultSize) async {
    final existing = await ModelRepository.instance.getModelContextSize(modelId);
    if (existing == null) {
      await ModelRepository.instance.setModelContextSize(modelId, defaultSize);
    }
  }

  /// Set the callbacks of the download task (used to keep receiving progress after the download state is restored)
  void _setupDownloadCallbacks(String modelId, dynamic downloadTask) {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    downloadTask.onProgress = (double progress) {
      _updateAllInstances(modelId, (m) => m.downloadProgress = progress);
    };
    
    downloadTask.onStatus = (String status) {
      downloadStatus[modelId] = status;
    };
    
    // The engram (PLE) table is downloaded before the main model and is exposed under the model id while that stage
    // runs. Its own "completed" state only means the table is done, not the model, so it must not reach the UI.
    final isPleTask =
        (downloadTask.filePath as String).endsWith(ModelRepository.pleFileSuffix);
    downloadTask.onStateChanged = (DownloadState state) {
      if (isPleTask && state == DownloadState.completed) return;
      _updateAllInstances(modelId, (m) => m.downloadState = state);
    };
  }

  void selectModel(String modelId) {
    selectedModelId.value = modelId;
  }

  ModelInfo? get selectedModel {
    if (selectedModelId.value.isEmpty) return null;
    try {
      return models.firstWhere((m) => m.id == selectedModelId.value);
    } catch (_) {
      return null;
    }
  }

  /// Get any running model
  ModelInfo? get runningModel {
    try {
      return allBuiltinModels.firstWhere((m) => m.isRunning);
    } catch (_) {
      return null;
    }
  }
  
  /// Get all running models
  List<ModelInfo> get runningModels {
    return allBuiltinModels.where((m) => m.isRunning).toList();
  }
  
  /// Get the running models of the given type
  /// 
  /// Look up from the models list first; if there is no result, query from the underlying service and match
  ModelInfo? getRunningModelForType(ModelTask type) {
    // First try to find it in the allBuiltinModels list (the normal case)
    try {
      final model = allBuiltinModels.firstWhere((m) => m.isRunning && m.type == type);
      return model;
    } catch (_) {
      // Not found in the allBuiltinModels list, try to query from the underlying service
    }
    
    // Fallback: get the running model ID from the underlying service, then match it against the models list
    String? runningModelId;
    
    if (type == ModelTask.asr) {
      // Check WhisperService first (whisper models)
      if (WhisperService.instance.isRunning) {
        runningModelId = WhisperService.instance.runningModelId;
      }
      // Then check LlamaService (llama-based ASR models such as qwen3-asr)
      if (runningModelId == null) {
        final modelIds = LlamaService.instance.getRunningModelIds(type);
        runningModelId = modelIds.isNotEmpty ? modelIds.first : null;
      }
    } else if (type == ModelTask.tts) {
      if (TtsService.instance.isRunning) {
        runningModelId = TtsService.instance.runningModelId;
      }
    } else {
      final modelIds = LlamaService.instance.getRunningModelIds(type);
      runningModelId = modelIds.isNotEmpty ? modelIds.first : null;
    }
    
    if (runningModelId == null) {
      return null;
    }
    
    // Find the corresponding model information in the allBuiltinModels list
    try {
      final model = allBuiltinModels.firstWhere((m) => m.id == runningModelId);
      // Sync the running state
      if (!model.isRunning) {
        model.isRunning = true;
        allBuiltinModels.refresh();
      }
      return model;
    } catch (_) {
      // The model is not in the list (the list may not be fully loaded yet during a cold start)
      // Return null and let the caller handle it
      return null;
    }
  }
  
  /// Check whether any model of the given type is running
  bool isTypeRunning(ModelTask type) {
    return allBuiltinModels.any((m) => m.isRunning && m.type == type);
  }
  
  /// Get the API port of the given type
  int? getPortForType(ModelTask type) {
    return apiPortMap[type];
  }
  
  // ID of the target model to scroll to (triggered by the "View" button of the model library)
  final RxnString targetModelId = RxnString(null);

  /// Navigate to the given model
  /// Switch to the local models tab and select the model
  void navigateToModel(String modelId) {
    // Switch to the local models tab
    currentTab.value = 1;
    // Select the model
    selectedModelId.value = modelId;
    // Close the API documentation page if it is open
    closeApiDocs();
    // Refresh the UI
    models.refresh();
  }

  /// Navigate to the local models page and scroll to the given model
  void navigateToLocalModel(String modelId) {
    targetModelId.value = modelId;
    currentTab.value = 1;
    closeApiDocs();
  }
  
  /// Get the service state of the given type
  LlamaServerStatus? getStatusForType(ModelTask type) {
    return serverStatusMap[type];
  }

  /// Find the model in models and allBuiltinModels, and return all matching instances
  List<ModelInfo> _findModelById(String modelId) {
    final result = <ModelInfo>[];
    final inModels = models.where((m) => m.id == modelId).firstOrNull;
    if (inModels != null) result.add(inModels);
    final inAll = allBuiltinModels.where((m) => m.id == modelId).firstOrNull;
    if (inAll != null && !identical(inAll, inModels)) result.add(inAll);
    return result;
  }

  /// Run the update on all matching model instances, then refresh both lists
  void _updateAllInstances(String modelId, void Function(ModelInfo m) updater) {
    bool changed = false;
    for (final m in models) {
      if (m.id == modelId) { updater(m); changed = true; break; }
    }
    for (final m in allBuiltinModels) {
      if (m.id == modelId) { updater(m); changed = true; break; }
    }
    if (changed) {
      models.refresh();
      allBuiltinModels.refresh();
    }
  }

  /// Download a model
  Future<void> downloadModel(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    final model = instances.first;
    
    if (model.downloadUrl == null) {
      NotificationService.instance.error('error'.tr, 'downloadUrlNotConfigured'.tr);
      return;
    }

    // Check whether the storage directory is accessible (to prevent downloading to the wrong location)
    if (customCacheDirEnabled.value && customCacheDir.value.isNotEmpty) {
      final accessible = await ModelRepository.instance.isDirectoryAccessible(customCacheDir.value);
      if (!accessible) {
        NotificationService.instance.error('error'.tr, 'cacheDirNotAccessible'.tr);
        return;
      }
    }
    
    downloadStatus[modelId] = 'connecting'.tr;
    _updateAllInstances(modelId, (m) => m.downloadState = DownloadState.downloading);

    // Persist the download state
    await ModelRepository.instance.saveDownloadState(
      modelId: modelId,
      downloadUrl: model.downloadUrl!,
      progress: 0.0,
      downloadedBytes: 0,
      totalBytes: 0,
      mmprojUrl: model.mmprojUrl,
      modelSizeGB: model.sizeGB,
      mmprojSizeGB: model.mmprojSizeGB,
      vocoderUrl: model.vocoderUrl,
      vocoderSizeGB: model.vocoderSizeGB,
      pleUrl: model.pleUrl,
      pleSizeGB: model.pleSizeGB,
    );

    // Progress value last persisted (used for throttling: write to disk once for every 5% change)
    double lastPersistedProgress = 0.0;

    // Progress and state callbacks
    void onProgress(double progress) {
      _updateAllInstances(modelId, (m) => m.downloadProgress = progress);
      // Persist the progress periodically (once for every 5%), so the progress is approximately accurate even after a process crash
      if (progress - lastPersistedProgress >= 0.05) {
        lastPersistedProgress = progress;
        final task = ModelRepository.instance.getDownloadTask(modelId);
        ModelRepository.instance.saveDownloadState(
          modelId: modelId,
          downloadUrl: model.downloadUrl!,
          progress: progress,
          downloadedBytes: task?.downloadedBytes ?? 0,
          totalBytes: task?.totalBytes ?? 0,
          mmprojUrl: model.mmprojUrl,
          modelSizeGB: model.sizeGB,
          mmprojSizeGB: model.mmprojSizeGB,
          vocoderUrl: model.vocoderUrl,
          vocoderSizeGB: model.vocoderSizeGB,
          pleUrl: model.pleUrl,
          pleSizeGB: model.pleSizeGB,
        );
      }
    }
    
    void onStatus(String status) {
      downloadStatus[modelId] = status;
    }
    
    void onStateChanged(DownloadState state) {
      _updateAllInstances(modelId, (m) => m.downloadState = state);
    }

    final result = await ModelRepository.instance.downloadModel(
      modelId: modelId,
      downloadUrl: model.downloadUrl!,
      mmprojUrl: model.mmprojUrl,
      modelSizeGB: model.sizeGB,
      mmprojSizeGB: model.mmprojSizeGB,
      vocoderUrl: model.vocoderUrl,
      vocoderSizeGB: model.vocoderSizeGB,
      pleUrl: model.pleUrl,
      pleSizeGB: model.pleSizeGB,
      onProgress: onProgress,
      onStatus: onStatus,
      onStateChanged: onStateChanged,
    );
    
    if (result.success) {
      _updateAllInstances(modelId, (m) {
        m.isDownloaded = true;
        m.downloadProgress = 1.0;
        m.downloadState = DownloadState.completed;
        m.localPath = result.filePath;
        m.actualSizeBytes = result.sizeBytes;
      });
      downloadStatus.remove(modelId);
      await ModelRepository.instance.removeDownloadState(modelId);
      await _ensureDefaultContextSize(modelId, model.defaultContextSize);
    } else if (result.cancelled) {
      _updateAllInstances(modelId, (m) {
        m.downloadProgress = 0.0;
        m.downloadState = DownloadState.idle;
      });
      downloadStatus.remove(modelId);
      await ModelRepository.instance.removeDownloadState(modelId);
    } else {
      _updateAllInstances(modelId, (m) {
        m.downloadProgress = 0.0;
        m.downloadState = DownloadState.failed;
      });
      downloadStatus[modelId] = result.error ?? 'downloadFailed'.tr;
      
      NotificationService.instance.error('downloadFailed'.tr, result.error ?? 'unknownError'.tr);
    }
    
    models.refresh();
    allBuiltinModels.refresh();
  }
  
  /// Pause the download
  Future<void> pauseDownload(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    await ModelRepository.instance.pauseDownload(modelId);
    _updateAllInstances(modelId, (m) => m.downloadState = DownloadState.paused);
    downloadStatus[modelId] = 'paused'.tr;
    
    // Update the persisted download progress
    final model = instances.first;
    final task = ModelRepository.instance.getDownloadTask(modelId);
    if (model.downloadUrl != null) {
      await ModelRepository.instance.saveDownloadState(
        modelId: modelId,
        downloadUrl: model.downloadUrl!,
        progress: model.downloadProgress,
        downloadedBytes: task?.downloadedBytes ?? 0,
        totalBytes: task?.totalBytes ?? 0,
        mmprojUrl: model.mmprojUrl,
        modelSizeGB: model.sizeGB,
        mmprojSizeGB: model.mmprojSizeGB,
        vocoderUrl: model.vocoderUrl,
        vocoderSizeGB: model.vocoderSizeGB,
        pleUrl: model.pleUrl,
        pleSizeGB: model.pleSizeGB,
      );
    }
  }
  
  /// Resume the download
  /// 
  /// Two scenarios are supported:
  /// 1. normal pause and resume (a DownloadTask exists in memory)
  /// 2. resuming an interrupted download after a process restart (no in-memory Task, resumed through downloadModel)
  Future<void> resumeDownload(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    final model = instances.first;

    // Check whether the storage directory is accessible (to prevent downloading to the wrong location)
    if (customCacheDirEnabled.value && customCacheDir.value.isNotEmpty) {
      final accessible = await ModelRepository.instance.isDirectoryAccessible(customCacheDir.value);
      if (!accessible) {
        NotificationService.instance.error('error'.tr, 'cacheDirNotAccessible'.tr);
        return;
      }
    }
    
    // Check whether there is an in-memory download task
    final existingTask = ModelRepository.instance.getDownloadTask(modelId);
    final hasInMemoryTask = existingTask != null && existingTask.canResume;
    
    if (!hasInMemoryTask && model.downloadUrl != null) {
      // Resume after a process restart: use downloadModel (resumes automatically)
      await downloadModel(modelId);
      return;
    }
    
    _updateAllInstances(modelId, (m) => m.downloadState = DownloadState.downloading);
    downloadStatus[modelId] = 'resumeDownloading'.tr;
    
    // Progress and state callbacks
    void onProgress(double progress) {
      _updateAllInstances(modelId, (m) => m.downloadProgress = progress);
    }
    
    void onStatus(String status) {
      downloadStatus[modelId] = status;
    }
    
    void onStateChanged(DownloadState state) {
      _updateAllInstances(modelId, (m) => m.downloadState = state);
    }
    
    final result = await ModelRepository.instance.resumeDownload(
      modelId: modelId,
      mmprojUrl: model.mmprojUrl,
      modelSizeGB: model.sizeGB > 0 ? model.sizeGB : null,
      mmprojSizeGB: model.mmprojSizeGB,
      vocoderUrl: model.vocoderUrl,
      vocoderSizeGB: model.vocoderSizeGB,
      pleUrl: model.pleUrl,
      pleSizeGB: model.pleSizeGB,
      onProgress: onProgress,
      onStatus: onStatus,
      onStateChanged: onStateChanged,
    );
    
    if (result.success) {
      _updateAllInstances(modelId, (m) {
        m.isDownloaded = true;
        m.downloadProgress = 1.0;
        m.downloadState = DownloadState.completed;
        m.localPath = result.filePath;
        m.actualSizeBytes = result.sizeBytes;
      });
      downloadStatus.remove(modelId);
      await ModelRepository.instance.removeDownloadState(modelId);
      await _ensureDefaultContextSize(modelId, model.defaultContextSize);
    } else if (result.cancelled) {
      _updateAllInstances(modelId, (m) {
        m.downloadProgress = 0.0;
        m.downloadState = DownloadState.idle;
      });
      downloadStatus.remove(modelId);
      await ModelRepository.instance.removeDownloadState(modelId);
    } else {
      _updateAllInstances(modelId, (m) => m.downloadState = DownloadState.failed);
      downloadStatus[modelId] = result.error ?? 'downloadFailed'.tr;
      
      NotificationService.instance.error('downloadFailed'.tr, result.error ?? 'unknownError'.tr);
    }
    
    models.refresh();
    allBuiltinModels.refresh();
  }
  
  /// Cancel the download
  Future<void> cancelDownload(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    await ModelRepository.instance.cancelDownload(modelId);
    _updateAllInstances(modelId, (m) {
      m.downloadProgress = 0.0;
      m.downloadState = DownloadState.idle;
    });
    downloadStatus.remove(modelId);
    await ModelRepository.instance.removeDownloadState(modelId);
    
    NotificationService.instance.warning('cancelled'.tr, 'downloadCancelledMsg'.tr);
  }

  /// Download only the mmproj file (used when the main model exists but the mmproj is missing)
  /// 
  /// Restore the UI state to downloading, and back to downloaded once the download completes
  Future<void> _downloadMmprojOnly(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    final model = instances.first;
    if (model.mmprojUrl == null || model.mmprojUrl!.isEmpty) return;
    
    // Set the download state
    _updateAllInstances(modelId, (m) {
      m.downloadState = DownloadState.downloading;
      m.downloadProgress = 0.0;
    });
    downloadStatus[modelId] = 'downloadingVisualProjector'.tr;
    
    void onProgress(double progress) {
      _updateAllInstances(modelId, (m) => m.downloadProgress = progress);
    }
    
    void onStatus(String status) {
      downloadStatus[modelId] = status;
    }
    
    void onStateChanged(DownloadState state) {
      _updateAllInstances(modelId, (m) => m.downloadState = state);
    }
    
    final result = await ModelRepository.instance.downloadMmprojOnly(
      modelId: modelId,
      mmprojUrl: model.mmprojUrl!,
      onProgress: onProgress,
      onStatus: onStatus,
      onStateChanged: onStateChanged,
    );
    
    if (result.success) {
      _updateAllInstances(modelId, (m) {
        m.isDownloaded = true;
        m.downloadProgress = 1.0;
        m.downloadState = DownloadState.completed;
      });
      downloadStatus.remove(modelId);
      NotificationService.instance.success('downloadCompleteTitle'.tr, 'visualProjectorDownloadedMsg'.tr);
    } else if (result.cancelled) {
      _updateAllInstances(modelId, (m) {
        m.downloadProgress = 0.0;
        m.downloadState = DownloadState.idle;
      });
      downloadStatus.remove(modelId);
    } else {
      _updateAllInstances(modelId, (m) => m.downloadState = DownloadState.failed);
      downloadStatus[modelId] = result.error ?? 'downloadFailed'.tr;
      NotificationService.instance.error('downloadFailed'.tr, result.error ?? 'unknownError'.tr);
    }
    
    models.refresh();
    allBuiltinModels.refresh();
  }

  /// Download only the vocoder file (used when the TTS main model has been downloaded but the vocoder is missing)
  Future<void> _downloadVocoderOnly(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;

    final model = instances.first;
    if (model.vocoderUrl == null || model.vocoderUrl!.isEmpty) return;

    _updateAllInstances(modelId, (m) {
      m.downloadState = DownloadState.downloading;
      m.downloadProgress = 0.0;
    });
    downloadStatus[modelId] = 'downloadingVocoder'.tr;

    void onProgress(double progress) {
      _updateAllInstances(modelId, (m) => m.downloadProgress = progress);
    }

    void onStatus(String status) {
      downloadStatus[modelId] = status;
    }

    void onStateChanged(DownloadState state) {
      _updateAllInstances(modelId, (m) => m.downloadState = state);
    }

    final result = await ModelRepository.instance.downloadVocoderOnly(
      modelId: modelId,
      vocoderUrl: model.vocoderUrl!,
      onProgress: onProgress,
      onStatus: onStatus,
      onStateChanged: onStateChanged,
    );

    if (result.success) {
      _updateAllInstances(modelId, (m) {
        m.isDownloaded = true;
        m.downloadProgress = 1.0;
        m.downloadState = DownloadState.completed;
      });
      downloadStatus.remove(modelId);
      NotificationService.instance.success('downloadCompleteTitle'.tr, 'vocoderDownloadedMsg'.tr);
    } else if (result.cancelled) {
      _updateAllInstances(modelId, (m) {
        m.downloadProgress = 0.0;
        m.downloadState = DownloadState.idle;
      });
      downloadStatus.remove(modelId);
    } else {
      _updateAllInstances(modelId, (m) => m.downloadState = DownloadState.failed);
      downloadStatus[modelId] = result.error ?? 'downloadFailed'.tr;
      NotificationService.instance.error('downloadFailed'.tr, result.error ?? 'unknownError'.tr);
    }

    models.refresh();
    allBuiltinModels.refresh();
  }

  /// Delete a model
  Future<void> deleteModel(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;

    final model = instances.first;
    if (model.isRunning) {
      await stopModel(modelId);
    }
    
    final isImportedModel = model.downloadUrl == null || model.downloadUrl!.isEmpty;
    
    if (model.localPath != null) {
      await ModelRepository.instance.deleteModel(modelId, vocoderUrl: model.vocoderUrl);
      await ModelRepository.instance.removeImportedModelMeta(modelId);
    }
    
    // Clean up the persisted download state
    await ModelRepository.instance.removeDownloadState(modelId);
    downloadStatus.remove(modelId);
    
    if (isImportedModel) {
      models.removeWhere((m) => m.id == modelId);
      allBuiltinModels.removeWhere((m) => m.id == modelId);
    } else {
      _updateAllInstances(modelId, (m) {
        m.isDownloaded = false;
        m.downloadProgress = 0.0;
        m.downloadState = DownloadState.idle;
        m.localPath = null;
        m.actualSizeBytes = null;
      });
    }
    models.refresh();
    allBuiltinModels.refresh();
  }

  /// Import model state
  final RxBool isImporting = false.obs;
  final RxDouble importProgress = 0.0.obs;
  final RxString importStatus = ''.obs;

  /// Import a model (by the local model structure)
  ///
  /// Accepts all local model fields at once, and [ModelRepository.importModel] copies the
  /// main file, mmproj and vocoder underneath and persists the full metadata. The caller should collect these parameters through the unified import
  /// dialog; the UI no longer calls this method several times.
  Future<void> importModel({
    required String modelPath,
    required ModelTask task,
    String? name,
    String? displayName,
    String? alias,
    String? description,
    String provider = ModelProvider.openai,
    List<Modality> inputModalities = const [Modality.text],
    List<Modality> outputModalities = const [Modality.text],
    ModelCapabilities capabilities = const ModelCapabilities(),
    String? mmprojPath,
    String? vocoderPath,
  }) async {
    isImporting.value = true;
    importProgress.value = 0.0;
    importStatus.value = 'importing'.tr;

    try {
      final result = await ModelRepository.instance.importModel(
        sourcePath: modelPath,
        task: task,
        customName: (name == null || name.trim().isEmpty) ? null : name.trim(),
        displayName: displayName ?? '',
        alias: alias ?? '',
        description: description ?? '',
        provider: provider,
        inputModalities: inputModalities,
        outputModalities: outputModalities,
        capabilities: capabilities,
        mmprojSourcePath: mmprojPath,
        vocoderSourcePath: vocoderPath,
        onProgress: (progress) {
          importProgress.value = progress;
        },
        onStatus: (statusKey) {
          importStatus.value = statusKey.tr;
        },
      );

      if (!result.success) {
        NotificationService.instance.error('importFailed'.tr, result.error ?? 'unknownError'.tr);
        return;
      }

      final modelId = result.modelId!;
      final fileName = '$modelId.gguf';
      final effectiveDisplayName = (displayName != null && displayName.isNotEmpty)
          ? displayName
          : modelId;
      final effectiveAlias = (alias != null && alias.isNotEmpty) ? alias : modelId;

      // Recompute the actual local auxiliary file paths after the import (consistent with the save convention in the repository)
      final modelsDir = await ModelRepository.instance.getModelsDirectory();
      final importedMmprojPath = (mmprojPath != null && mmprojPath.isNotEmpty)
          ? '$modelsDir/$modelId-mmproj.gguf'
          : null;
      final importedVocoderPath = (vocoderPath != null && vocoderPath.isNotEmpty)
          ? '$modelsDir/$modelId-vocoder.gguf'
          : null;

      ModelInfo buildInfo() => ModelInfo(
            id: modelId,
            name: fileName,
            displayName: effectiveDisplayName,
            alias: effectiveAlias,
            description: 'importedLocalModel'.tr,
            size: ModelRepository.instance.formatFileSize(result.sizeBytes ?? 0),
            parameters: 'unknown'.tr,
            quantization: _extractQuantization(fileName),
            task: task,
            provider: ModelProvider.normalize(provider),
            inputModalities: inputModalities,
            outputModalities: outputModalities,
            capabilities: capabilities,
            isDownloaded: true,
            downloadProgress: 1.0,
            localPath: result.filePath,
            actualSizeBytes: result.sizeBytes,
          )
            ..localMmprojPath = importedMmprojPath
            ..localVocoderPath = importedVocoderPath;

      // Update both lists in sync
      final existingIndex = models.indexWhere((m) => m.id == modelId);
      if (existingIndex != -1) {
        models[existingIndex] = buildInfo();
      } else {
        models.add(buildInfo());
      }
      models.refresh();
      _syncDownloadStateToAllModels(modelId);
      if (allBuiltinModels.indexWhere((m) => m.id == modelId) == -1) {
        allBuiltinModels.add(buildInfo());
        allBuiltinModels.refresh();
      }

      // Write the default contextSize (8K for vision/video input, 4K otherwise)
      final hasVision = inputModalities.contains(Modality.image) ||
          inputModalities.contains(Modality.video);
      final defaultCtx = (task == ModelTask.chat && hasVision) ? 8192 : 4096;
      await _ensureDefaultContextSize(modelId, defaultCtx);

      NotificationService.instance.success(
        'importSuccess'.tr,
        'modelImportedSuccess'.trParams({'model': effectiveDisplayName}),
      );
    } catch (e) {
      NotificationService.instance.error('importFailed'.tr, 'errorOccurred'.trParams({'error': '$e'}));
    } finally {
      isImporting.value = false;
      importProgress.value = 0.0;
      importStatus.value = '';
    }
  }
  
  /// Import an mmproj file for an existing model (VLM model or multimodal embedding model)
  Future<void> importMmprojForModel(String modelId, String mmprojPath) async {
    isImporting.value = true;
    importProgress.value = 0.0;
    // Show a different projector name depending on the model type
    final modelIndex = models.indexWhere((m) => m.id == modelId);
    final projectorLabel = (modelIndex != -1 && models[modelIndex].type == ModelTask.embedding) 
        ? 'multimodalProjector'.tr : 'visualProjector'.tr;
    importStatus.value = 'importingProjector'.trParams({'label': projectorLabel});
    
    try {
      final result = await ModelRepository.instance.importMmproj(
        sourcePath: mmprojPath,
        modelId: modelId,
        onProgress: (progress) {
          importProgress.value = progress;
        },
      );
      
      if (result.success) {
        NotificationService.instance.success('importSuccess'.tr, 'projectorImportedSuccess'.trParams({'projector': projectorLabel}));
      } else {
        NotificationService.instance.error('importFailed'.tr, result.error ?? 'unknownError'.tr);
      }
    } catch (e) {
      NotificationService.instance.error('importFailed'.tr, 'errorOccurred'.trParams({'error': '$e'}));
    } finally {
      isImporting.value = false;
      importProgress.value = 0.0;
      importStatus.value = '';
    }
  }

  /// Extract quantization information from the file name
  String _extractQuantization(String fileName) {
    final patterns = [
      RegExp(r'[_-](Q[0-9]+_[0-9A-Za-z_]+)', caseSensitive: false),
      RegExp(r'[_-](Q[0-9]+)', caseSensitive: false),
      RegExp(r'[_-](FP16|FP32|F16|F32)', caseSensitive: false),
    ];
    
    for (final pattern in patterns) {
      final match = pattern.firstMatch(fileName);
      if (match != null) {
        return match.group(1)!.toUpperCase();
      }
    }
    return 'unknown'.tr;
  }

  /// Start a model
  Future<void> startModel(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    final model = instances.first;
    if (!model.isDownloaded) return;

    final modelType = model.type;

    final modelPath = model.localPath;
    if (modelPath == null) {
      NotificationService.instance.error('error'.tr, 'modelPathUnknown'.tr);
      return;
    }
    
    // Set the starting state
    _updateAllInstances(modelId, (m) => m.isStarting = true);
    
    // Update the service state of this type
    serverStatusMap[modelType] = LlamaServerStatus(
      state: LlamaServerState.starting,
      message: 'startingService'.trParams({'type': modelType.localizedDisplayName}),
      modelType: modelType,
    );
    models.refresh();
    allBuiltinModels.refresh();
    
    // Choose a different service by model type
    bool success = false;
    String? error;
    int? port;
    
    if (modelType == ModelTask.asr && !model.needsMmproj) {
      // whisper-server models (such as whisper-large-v3)
      final result = await WhisperService.instance.startServer(
        modelPath: modelPath,
        modelId: modelId,
      );
      success = result.success;
      error = result.error;
      port = result.port;
    } else if (modelType == ModelTask.tts) {
      String? vocoderPath;
      if (model.needsVocoder) {
        // An imported model prefers the local vocoder chosen in the dialog; built-in models then look it up through the URL convention
        vocoderPath = model.localVocoderPath ??
            await ModelRepository.instance.getVocoderPath(modelId, vocoderUrl: model.vocoderUrl);
        if (vocoderPath == null) {
          if (model.vocoderUrl != null && model.vocoderUrl!.isNotEmpty) {
            _updateAllInstances(modelId, (m) => m.isStarting = false);
            serverStatusMap.remove(modelType);
            NotificationService.instance.info('autoDownload'.tr, 'downloadingVocoderFile'.tr);
            await _downloadVocoderOnly(modelId);
            return;
          }
        }
      }
      final result = await TtsService.instance.startServer(
        modelPath: modelPath,
        modelId: modelId,
        vocoderPath: vocoderPath,
      );
      success = result.success;
      error = result.error;
      port = result.port;
    } else {
      String? mmprojPath;
      if (model.needsMmproj) {
        // An imported model prefers the local mmproj chosen in the dialog; built-in models then look it up through the modelId convention
        mmprojPath = model.localMmprojPath ??
            await ModelRepository.instance.getMmprojPath(modelId);
        if (mmprojPath == null) {
          if (model.mmprojUrl != null && model.mmprojUrl!.isNotEmpty) {
            _updateAllInstances(modelId, (m) => m.isStarting = false);
            serverStatusMap.remove(modelType);

            NotificationService.instance.info('autoDownload'.tr, 'downloadingVisualProjectorFile'.tr);
            await _downloadMmprojOnly(modelId);
            return;
          }
          NotificationService.instance.error('startFailed'.tr, 'projectorNotFoundRedownload'.tr);
          _updateAllInstances(modelId, (m) => m.isStarting = false);
          serverStatusMap.remove(modelType);
          return;
        }
      }
      
      final result = await LlamaService.instance.startServerForType(
        modelType: modelType,
        modelPath: modelPath,
        modelId: modelId,
        modelAlias: model.alias,
        mmprojPath: mmprojPath,
        contextSize: model.effectiveContextSize,
      );
      success = result.success;
      error = result.error;
      port = result.port;
    }
    
    // Clear the starting state
    _updateAllInstances(modelId, (m) => m.isStarting = false);
    
    if (success) {
      _updateAllInstances(modelId, (m) => m.isRunning = true);
      selectedModelId.value = modelId;
      if (port != null) {
        apiPortMap[modelType] = port;
      }
      _addToLastRunModels(modelId);
    } else {
      NotificationService.instance.error('startFailed'.tr, error ?? 'unknownError'.tr);
    }
    
    models.refresh();
    allBuiltinModels.refresh();
  }

  /// Stop a model
  Future<void> stopModel(String modelId) async {
    final instances = _findModelById(modelId);
    if (instances.isEmpty) return;
    
    final model = instances.first;
    final modelType = model.type;
    
    if (modelType == ModelTask.asr && !model.needsMmproj) {
      // whisper-server models
      await WhisperService.instance.stopServer();
    } else if (modelType == ModelTask.tts) {
      await TtsService.instance.stopServerByModelId(modelId);
    } else {
      await LlamaService.instance.stopServerByModelId(modelId);
    }
    
    _updateAllInstances(modelId, (m) => m.isRunning = false);
    serverStatusMap[modelType] = LlamaServerStatus(
      state: LlamaServerState.stopped,
      message: 'serviceStopped'.trParams({'name': modelType.localizedDisplayName}),
      modelType: modelType,
      modelId: modelId,
    );
    models.refresh();
    allBuiltinModels.refresh();
    
    _removeFromLastRunModels(modelId);
  }
  
  /// Refresh the model list
  Future<void> refreshModels() async {
    await _initModels();
  }
  
  /// Set the search keyword
  ///
  /// When the search box goes from empty to non-empty, automatically switch to the "All" tab to widen the search scope;
  /// when the search box already has content, the user's manual tab switching is not affected.
  void setSearchQuery(String query) {
    final wasEmpty = searchQuery.value.isEmpty;
    searchQuery.value = query;
    if (wasEmpty && query.isNotEmpty) {
      isRecommendedFilter.value = false;
      selectedTypeFilter.value = null;
      selectedModalityFilter.value = null;
    }
  }
  
  /// Switch to the recommended filter
  void setRecommendedFilter() {
    isRecommendedFilter.value = true;
    selectedTypeFilter.value = null;
    selectedModalityFilter.value = null;
  }
  
  /// Set the model type filter (null means "All"), and exit recommended mode at the same time
  /// Clear the Modality secondary filter along with a type switch
  void setTypeFilter(ModelTask? type) {
    isRecommendedFilter.value = false;
    selectedTypeFilter.value = type;
    selectedModalityFilter.value = null;
  }

  /// Set the Modality secondary filter (effective only under a type that [supportsModalitySubFilter], i.e. Chat / Decision)
  /// Ignore the call if the current main type has no secondary filter
  void setModalityFilter(Modality? modality) {
    if (!supportsModalitySubFilter(selectedTypeFilter.value)) return;
    selectedModalityFilter.value = modality;
  }

  /// Set of input Modalities that actually appear in the model library for the given [task]
  ///
  /// Used for the UI secondary filter menu: shows only the modalities that really exist in the current list of that task
  Set<Modality> availableModalitiesOf(ModelTask task) {
    final result = <Modality>{};
    for (final model in allBuiltinModels) {
      if (model.type != task) continue;
      result.addAll(model.inputModalities);
    }
    return result;
  }

  /// Get the filtered model list
  ///
  /// Recommended mode: use the models list filtered by memory
  /// All/category mode: use the unfiltered allBuiltinModels list
  List<ModelInfo> get filteredModels {
    final query = searchQuery.value.trim().toLowerCase();
    final typeFilter = selectedTypeFilter.value;
    final modalityFilter = selectedModalityFilter.value;
    final source = isRecommendedFilter.value ? models : allBuiltinModels;
    
    return source.where((model) {
      if (!isRecommendedFilter.value && typeFilter != null && model.type != typeFilter) {
        return false;
      }
      // Secondary Modality filter: effective only under a type that has one (Chat / Decision)
      if (!isRecommendedFilter.value &&
          supportsModalitySubFilter(typeFilter) &&
          modalityFilter != null &&
          !model.inputModalities.contains(modalityFilter)) {
        return false;
      }
      if (query.isNotEmpty) {
        final searchFields = [
          model.name.toLowerCase(),
          model.displayName.toLowerCase(),
          model.description.toLowerCase(),
          model.descriptionZh.toLowerCase(),
          model.parameters.toLowerCase(),
          model.quantization.toLowerCase(),
          model.id.toLowerCase(),
        ];
        if (!searchFields.any((field) => field.contains(query))) {
          return false;
        }
      }
      return true;
    }).toList();
  }
  
  // ===== Settings related methods =====

  /// Load the settings
  ///
  /// Read from [HiveStorage.modelManagerSettingsBox]. Versions before 0.4.0 automatically write the old `~/.agentos/model_manager_settings.json`
  /// into this Box during the MigrationRunner phase.
  Future<void> _loadSettings() async {
    try {
      final box = HiveStorage.modelManagerSettingsBox;
      if (box.isEmpty) return;

      final autoRun = box.get('autoRunEnabled');
      if (autoRun is bool) {
        autoRunEnabled.value = autoRun;
      }

      final lastRun = box.get('lastRunModelIds');
      if (lastRun is List) {
        lastRunModelIds.value = lastRun.whereType<String>().toList();
      }

      final modeStr = box.get('kernelMode');
      if (modeStr is String) {
        kernelMode.value = KernelMode.values.firstWhere(
          (m) => m.name == modeStr,
          orElse: () => KernelMode.balanced,
        );
      }

      final customEnabled = box.get('customCacheDirEnabled');
      if (customEnabled is bool) {
        customCacheDirEnabled.value = customEnabled;
      }

      final customDir = box.get('customCacheDir');
      if (customDir is String) {
        customCacheDir.value = customDir;
      }
    } catch (e) {
      _logger.severe('Failed to load settings', e);
    }
  }

  /// Save the settings
  Future<void> _saveSettings() async {
    try {
      final box = HiveStorage.modelManagerSettingsBox;
      await box.putAll(<String, dynamic>{
        'autoRunEnabled': autoRunEnabled.value,
        'lastRunModelIds': lastRunModelIds.toList(),
        'kernelMode': kernelMode.value.name,
        'customCacheDirEnabled': customCacheDirEnabled.value,
        'customCacheDir': customCacheDir.value,
      });
    } catch (e) {
      _logger.severe('Failed to save settings', e);
    }
  }
  
  /// Set the Kernel run mode
  void setKernelMode(KernelMode mode) {
    kernelMode.value = mode;
    _syncKernelMode();
    _saveSettings();
  }
  
  /// Sync the current run mode to KernelService
  void _syncKernelMode() {
    final ks = GatewayHost.instance.kernelService;
    if (ks != null) {
      ks.setMode(kernelMode.value);
    }
  }
  
  /// Set the auto-run switch
  void setAutoRunEnabled(bool value) {
    autoRunEnabled.value = value;
    
    if (value) {
      // When turned on: read the list of currently running models
      _syncRunningModelsToMemory();
    } else {
      // When turned off: clear the memory
      lastRunModelIds.clear();
    }
    
    _saveSettings();
  }
  
  /// Sync the currently running models to the memory list
  void _syncRunningModelsToMemory() {
    lastRunModelIds.clear();
    for (final model in allBuiltinModels) {
      if (model.isRunning) {
        lastRunModelIds.add(model.id);
      }
    }
  }
  
  /// Add a model to the running list (only when auto-run is on)
  void _addToLastRunModels(String modelId) {
    if (!autoRunEnabled.value) return;
    
    if (!lastRunModelIds.contains(modelId)) {
      lastRunModelIds.add(modelId);
      _saveSettings();
    }
  }
  
  /// Remove a model from the running list (only when auto-run is on)
  void _removeFromLastRunModels(String modelId) {
    if (!autoRunEnabled.value) return;
    
    if (lastRunModelIds.contains(modelId)) {
      lastRunModelIds.remove(modelId);
      _saveSettings();
    }
  }
  
  /// Perform auto-run (called by Bootstrap)
  /// 
  /// This method is called by Bootstrap after the AgentOS cold start
  /// Note: before calling, make sure the global ModelManagerController has been registered and fully initialized
  static Future<void> performAutoRunOnStartup() async {
    ModelManagerController._logger.info('Running cold-start auto-run check...');
    
    // Get the global controller instance (registered by Bootstrap before calling this method)
    final ModelManagerController controller;
    try {
      controller = Get.find<ModelManagerController>();
    } catch (e) {
      ModelManagerController._logger.warning('Auto-run: controller not registered, skipping auto-run');
      return;
    }
    
    // Make sure the controller is initialized
    if (!controller.isInitialized) {
      ModelManagerController._logger.info('Auto-run: controller not initialized yet, waiting...');
      await controller.waitForInitialization();
    }
    
    if (!controller.autoRunEnabled.value || controller.lastRunModelIds.isEmpty) {
      ModelManagerController._logger.fine('Auto-run: disabled or no recorded models');
      return;
    }
    
    ModelManagerController._logger.info('Auto-run: preparing to start ${controller.lastRunModelIds.length} model(s)');
    
    // Copy the list to avoid modifying it during iteration
    final modelIdsToStart = List<String>.from(controller.lastRunModelIds);
    
    for (final modelId in modelIdsToStart) {
      // Find the corresponding model
      final modelIndex = controller.allBuiltinModels.indexWhere((m) => m.id == modelId);
      if (modelIndex == -1) {
        ModelManagerController._logger.warning('Auto-run: model $modelId not found');
        continue;
      }
      
      final model = controller.allBuiltinModels[modelIndex];
      
      // Check whether the model has been downloaded
      if (!model.isDownloaded) {
        ModelManagerController._logger.warning('Auto-run: model ${model.id} is not downloaded');
        continue;
      }
      
      // Check whether the model is already running
      if (model.isRunning) {
        ModelManagerController._logger.fine('Auto-run: model ${model.id} is already running');
        continue;
      }
      
      ModelManagerController._logger.info('Auto-run: starting model ${model.id}');
      await controller.startModel(model.id);
    }
    
    ModelManagerController._logger.info('Auto-run completed');
  }
  
  // ===== Remote model management (data source: GET /modelkit/system/models, read-only) =====

  /// Refresh the remote model list (force fetching the latest data from the network)
  Future<void> refreshRemoteModels() async => _fetchRemoteModelsFromNetwork();

  /// Reload the platform models whenever the user's pay-as-you-go strategy changes (idempotent; repeated calls replace the old subscription).
  ///
  /// The server builds the system model list from the billing route: with pay-as-you-go in effect it returns the shared
  /// pay-as-you-go card models instead of the plan models, so the list shown here is stale right after the strategy is saved.
  /// The settings app announces the change with [PayAsYouGoChangedEvent]; the refresh is silent and its failures are handled by
  /// [refreshRemoteModels] itself, so they never reach the sender.
  void startBillingEventListener() {
    _billingSubscription?.cancel();
    _billingSubscription = eventBus.on<BillingEvent>().listen((event) {
      if (event is! PayAsYouGoChangedEvent) return;
      _logger.info('Remote models: pay-as-you-go policy changed, refreshing platform models');
      unawaited(refreshRemoteModels());
    });
  }

  /// Clear the remote model list and sync to the Kernel
  ///
  /// Note: do not delete the local cache. Besides model snapshots, the cache also carries the user's
  /// `isDisabled` preference; if authentication has not been restored early in startup, deleting the cache directly would lose
  /// the disabled state the next time it is pulled from the server.
  void clearRemoteModels() {
    remoteModels.clear();
    // Also clear the in-memory list of the runtime ModelStore (the cache is kept, preserving the isDisabled preference)
    ModelStore.instance.clearPlatformRemoteModels();
    _syncRemoteModelsToKernel();
  }

  /// Load the remote model list
  ///
  /// Strategy: restore the last list from the local cache first (so it is usable right at startup),
  /// then fetch the latest data from the network asynchronously as an incremental update.
  Future<void> _loadRemoteModels() async {
    // 1. restore from the local cache
    final cached = await _loadRemoteModelsCache();
    if (cached.isNotEmpty) {
      remoteModels.value = cached;
      _logger.fine('Remote models: restored ${cached.length} model(s) from cache');
      _syncRemoteModelsToKernel();
    }

    // 2. refresh from the network asynchronously (does not block the initialization flow)
    _fetchRemoteModelsFromNetwork();
  }

  /// Fetch the remote model list from the network API and update the cache
  ///
  /// When the network request fails or returns an empty list, clear the cache and the list, so the UI shows the latest state.
  Future<void> _fetchRemoteModelsFromNetwork() async {
    try {
      final remoteApi = RemoteApiService.instance;
      if (!remoteApi.isAuthenticated) {
        _logger.fine('Remote models: not authenticated, skipping network load');
        clearRemoteModels();
        return;
      }

      final list = await remoteApi.getAgentOSModels();

      if (list.isEmpty) {
        _logger.info('Remote models: server returned an empty list, clearing local cache');
        clearRemoteModels();
        return;
      }

      // The platform API does not send baseUrl, so it is assembled from the current logged-in gateway address (such as .../agentos-server/v1)
      final newModels = buildPlatformModels(
        list,
        baseUrl: remoteApi.platformRemoteModelBaseUrl,
      );
      remoteModels.value = newModels;
      _syncRemoteModelsToKernel();
      await _saveRemoteModelsCache();
    } catch (e) {
      _logger.severe('Failed to load remote models from the remote API, clearing local cache', e);
      clearRemoteModels();
    }
  }

  // ===== Remote model cache (Hive) =====

  Future<void> _saveRemoteModelsCache() async {
    try {
      // Persisted through the runtime ModelStore (which also updates its in-memory list, used by ServiceLocator)
      await ModelStore.instance.setPlatformRemoteModels(
        remoteModels.map((m) => m.toRemoteRecord()).toList(),
      );
    } catch (e) {
      _logger.warning('Failed to save remote model cache', e);
    }
  }

  Future<List<ModelInfo>> _loadRemoteModelsCache() async {
    try {
      final box = HiveStorage.remoteModelsCacheBox;
      // System models never carry a description, also not one cached by an older version.
      return box.values
          .map((r) => ModelInfo.fromRemoteRecord(r, keepDescription: false))
          .toList();
    } catch (e) {
      _logger.warning('Failed to read remote model cache', e);
      return [];
    }
  }

  void _deleteRemoteModelsCache() {
    try {
      HiveStorage.remoteModelsCacheBox.clear();
    } catch (e) {
      _logger.warning('Failed to delete remote model cache', e);
    }
  }

  /// Sync to the Kernel after remote models (platform + custom) change
  void _syncRemoteModelsToKernel() {
    final gateway = GatewayHost.instance;
    if (!gateway.isRunning) return;
    gateway.notifyRemoteModelsChanged();
  }

  // ===== Custom remote model management (Hive storage, manual add/delete/modify) =====

  Future<void> _loadCustomRemoteModels() async {
    try {
      final box = HiveStorage.customRemoteModelsBox;
      customRemoteModels.value =
          box.values.map(ModelInfo.fromRemoteRecord).toList();
      _syncRemoteModelsToKernel();
    } catch (e) {
      _logger.severe('Failed to load custom remote models', e);
    }
  }

  Future<void> _saveCustomRemoteModels() async {
    try {
      // Persisted through the runtime ModelStore (which also updates its in-memory list, used by ServiceLocator)
      await ModelStore.instance.setCustomRemoteModels(
        customRemoteModels.map((m) => m.toRemoteRecord()).toList(),
      );
    } catch (e) {
      _logger.severe('Failed to save custom remote models', e);
    }
  }

  Future<void> addCustomRemoteModel(ModelInfo model) async {
    customRemoteModels.add(model);
    await _saveCustomRemoteModels();
    _syncRemoteModelsToKernel();
    NotificationService.instance.success('added'.tr, 'customModelAdded'.trParams({'name': model.displayName}));
  }

  Future<void> updateCustomRemoteModel(String id, ModelInfo updated) async {
    final index = customRemoteModels.indexWhere((m) => m.id == id);
    if (index == -1) return;
    customRemoteModels[index] = updated;
    customRemoteModels.refresh();
    await _saveCustomRemoteModels();
    _syncRemoteModelsToKernel();
    NotificationService.instance.success('updated'.tr, 'customModelUpdated'.trParams({'name': updated.displayName}));
  }

  Future<void> deleteCustomRemoteModel(String id) async {
    final index = customRemoteModels.indexWhere((m) => m.id == id);
    if (index == -1) return;
    final name = customRemoteModels[index].displayName;
    customRemoteModels.removeAt(index);
    await _saveCustomRemoteModels();
    _syncRemoteModelsToKernel();
    NotificationService.instance.success('deleted'.tr, 'customModelDeleted'.trParams({'name': name}));
  }

  // ===== Third-party app model management (Hive storage, written by the ModelKit API) =====

  Future<void> _loadAppModels() async {
    try {
      final box = HiveStorage.appModelsBox;
      appModels.value =
          box.values.map(ModelInfo.fromAppModelRecord).toList();
      _syncRemoteModelsToKernel();
    } catch (e) {
      _logger.severe('Failed to load app models', e);
    }
  }

  Future<void> _saveAppModels() async {
    try {
      await ModelStore.instance.setAppModels(
        appModels.map((m) => m.toAppModelRecord()).toList(),
      );
    } catch (e) {
      _logger.severe('Failed to save app models', e);
    }
  }

  /// Refresh the app model list (reload from Hive)
  Future<void> refreshAppModels() async {
    await _loadAppModels();
  }

  /// Turn on automatic refresh of app models (idempotent; repeated calls replace the old subscription).
  ///
  /// Registration/modification/unregistration/enable-disable requests of external Apps all end up in [ModelStore], which broadcasts
  /// [ModelStore.remoteModelsChanged] after persisting or when an App's connection changes.
  /// The controller's own writes (such as [toggleAppModelDisabled]) also trigger this event,
  /// so the handler [_syncAppModelsFromStore] must be read-only, to avoid a feedback loop.
  void startAppModelsAutoRefresh() {
    _appModelsStoreSubscription?.cancel();
    _appModelsStoreSubscription = ModelStore.instance.remoteModelsChanged.listen(
      (_) => _syncAppModelsFromStore(),
    );
  }

  /// Rebuild [appModels] as a whole from the in-memory list of [ModelStore].
  ///
  /// Do not read Hive: [ModelStore] persists in two asynchronous writes, clear + putAll, and reading the box may hit the empty window,
  /// making the list flash empty briefly; the in-memory list is updated before persistence and is always the authoritative state.
  /// It also does not trigger a Kernel sync: GatewayHost already subscribes to the same event and handles the sync.
  void _syncAppModelsFromStore() {
    try {
      appModels.value =
          ModelStore.instance.appModels.map(ModelInfo.fromAppModelRecord).toList();
      _logger.fine('App models auto-refreshed after an external change, ${appModels.length} in total');
    } catch (e) {
      _logger.warning('Failed to auto-refresh app models', e);
    }
  }

  // ===== Remote model disable switch =====

  /// Toggle the disabled state of a platform model
  Future<void> toggleRemoteModelDisabled(String id) async {
    final index = remoteModels.indexWhere((m) => m.id == id);
    if (index == -1) return;
    remoteModels[index].isDisabled = !remoteModels[index].isDisabled;
    remoteModels.refresh();
    await _saveRemoteModelsCache();
    _syncRemoteModelsToKernel();
  }

  // ===== Platform models: groups by billing source (free / plan / pay as you go / benefit cards) =====

  /// Builds the platform models from the server list.
  ///
  /// The billing fields (`billingType`, `cardName`, `planNameZh`, `planNameEn`) are parsed from the model list itself
  /// (`GET /modelkit/system/models`); nothing else is looked up. Each model keeps the `isDisabled` choice of the
  /// model with the same id in [remoteModels].
  List<ModelInfo> buildPlatformModels(List<RemoteModelDto> dtos, {String? baseUrl}) {
    final previousById = {for (final m in remoteModels) m.id: m};
    return dtos.map((dto) {
      final model = ModelInfo.fromRemoteModelDto(dto, baseUrl: baseUrl);
      final previous = previousById[dto.id];
      if (previous != null) model.isDisabled = previous.isDisabled;
      return model;
    }).toList();
  }

  /// The platform models grouped by billing source, derived from [remoteModels].
  List<PlatformModelGroup> get platformModelGroups => groupPlatformModels(remoteModels);

  /// The platform models of the group with the given [PlatformModelGroup.key].
  List<ModelInfo> platformModelsOfGroup(String groupKey) {
    for (final group in platformModelGroups) {
      if (group.key == groupKey) return group.models;
    }
    return const [];
  }

  /// Whether the given platform model group is collapsed on the platform models page.
  bool isPlatformGroupCollapsed(String groupKey) =>
      collapsedPlatformGroupKeys.contains(groupKey);

  /// Collapse / expand the given platform model group.
  void togglePlatformGroupCollapsed(String groupKey) {
    if (!collapsedPlatformGroupKeys.remove(groupKey)) {
      collapsedPlatformGroupKeys.add(groupKey);
    }
  }

  /// Enable / disable all platform models of the given group ([PlatformModelGroup.key]) uniformly.
  Future<void> setPlatformModelsDisabledOfGroup(String groupKey, bool disabled) async {
    var changed = false;
    for (final model in platformModelsOfGroup(groupKey)) {
      if (model.isDisabled != disabled) {
        model.isDisabled = disabled;
        changed = true;
      }
    }
    if (!changed) return;
    remoteModels.refresh();
    await _saveRemoteModelsCache();
    _syncRemoteModelsToKernel();
  }

  /// Toggle the disabled state of a custom model
  Future<void> toggleCustomRemoteModelDisabled(String id) async {
    final index = customRemoteModels.indexWhere((m) => m.id == id);
    if (index == -1) return;
    customRemoteModels[index].isDisabled = !customRemoteModels[index].isDisabled;
    customRemoteModels.refresh();
    await _saveCustomRemoteModels();
    _syncRemoteModelsToKernel();
  }

  /// Toggle the disabled state of an app model. [id] is the hashid of the app model (generated by the gateway at registration).
  Future<void> toggleAppModelDisabled(String id) async {
    final index = appModels.indexWhere((m) => m.id == id);
    if (index == -1) return;
    appModels[index].isDisabled = !appModels[index].isDisabled;
    appModels.refresh();
    await _saveAppModels();
    _syncRemoteModelsToKernel();
  }

  // ===== App models: operations on a whole app =====

  /// All app models under the given app ([ModelInfo.appGroupKey]).
  List<ModelInfo> appModelsOfApp(String appKey) =>
      appModels.where((m) => m.appGroupKey == appKey).toList();

  /// Whether the given app is collapsed on the app models page.
  bool isAppCollapsed(String appKey) => collapsedAppKeys.contains(appKey);

  /// Collapse / expand the given app.
  void toggleAppCollapsed(String appKey) {
    if (!collapsedAppKeys.remove(appKey)) {
      collapsedAppKeys.add(appKey);
    }
  }

  /// Delete a single app model. [id] is the hashid of the app model.
  ///
  /// Returns the deleted model; returns null when [id] does not exist. The caller is responsible for UI hints.
  Future<ModelInfo?> deleteAppModel(String id) async {
    final index = appModels.indexWhere((m) => m.id == id);
    if (index == -1) return null;
    final removed = appModels.removeAt(index);
    await _saveAppModels();
    _syncRemoteModelsToKernel();
    return removed;
  }

  /// Delete all app models under the given app ([ModelInfo.appGroupKey]).
  ///
  /// Returns the list of deleted models; an empty list when the app does not exist. The caller is responsible for UI hints.
  Future<List<ModelInfo>> deleteAppModelsOfApp(String appKey) async {
    final removed = appModelsOfApp(appKey);
    if (removed.isEmpty) return removed;
    appModels.removeWhere((m) => m.appGroupKey == appKey);
    await _saveAppModels();
    _syncRemoteModelsToKernel();
    return removed;
  }

  /// Enable / disable all app models under the given app ([ModelInfo.appGroupKey]) uniformly.
  Future<void> setAppModelsDisabledOfApp(String appKey, bool disabled) async {
    var changed = false;
    for (final model in appModels) {
      if (model.appGroupKey == appKey && model.isDisabled != disabled) {
        model.isDisabled = disabled;
        changed = true;
      }
    }
    if (!changed) return;
    appModels.refresh();
    await _saveAppModels();
    _syncRemoteModelsToKernel();
  }

  // ===== Custom cache directory =====

  /// Error state when the cache directory is inaccessible (used for the red UI hint)
  final RxBool cacheDirNotAccessible = false.obs;

  /// Apply the custom cache directory setting to the ModelRepository
  Future<void> _applyCustomCacheDir() async {
    if (customCacheDirEnabled.value && customCacheDir.value.isNotEmpty) {
      ModelRepository.instance.setCustomModelsDirectory(customCacheDir.value);
    } else {
      ModelRepository.instance.setCustomModelsDirectory(null);
      cacheDirNotAccessible.value = false;
    }
    currentCacheDir.value = await ModelRepository.instance.getModelsDirectory();
    cacheDirNotAccessible.value = ModelRepository.instance.isCustomDirDegraded;
  }

  /// Periodically check the accessibility of the cache directory (external devices may be unplugged or reconnected at any time)
  Timer? _cacheDirCheckTimer;

  void _startCacheDirMonitor() {
    _cacheDirCheckTimer?.cancel();
    _cacheDirCheckTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!customCacheDirEnabled.value || customCacheDir.value.isEmpty) {
        if (cacheDirNotAccessible.value) {
          cacheDirNotAccessible.value = false;
        }
        return;
      }
      final accessible = await ModelRepository.instance.isDirectoryAccessible(
        customCacheDir.value,
        maxRetries: 1,
      );
      if (accessible && cacheDirNotAccessible.value) {
        ModelRepository.instance.setCustomModelsDirectory(customCacheDir.value);
        currentCacheDir.value = await ModelRepository.instance.getModelsDirectory();
        cacheDirNotAccessible.value = ModelRepository.instance.isCustomDirDegraded;
        if (!cacheDirNotAccessible.value) {
          _logger.info('Custom cache directory is accessible again: ${customCacheDir.value}');
        }
      } else if (!accessible && !cacheDirNotAccessible.value) {
        cacheDirNotAccessible.value = true;
        _logger.warning('Custom cache directory became inaccessible: ${customCacheDir.value}');
      }
    });
  }

  /// Check for unfinished migrations and recover
  Future<void> _checkPendingMigration() async {
    final state = await MigrationService.instance.checkPendingMigration();
    if (state == null) return;

    _logger.info('Detected an unfinished migration (phase: ${state.phase})');

    if (state.phase == MigrationPhase.switching || state.phase == MigrationPhase.cleaning) {
      // Verified successfully, make sure the setting points to the new directory
      customCacheDirEnabled.value = true;
      customCacheDir.value = state.targetDir;
      ModelRepository.instance.setCustomModelsDirectory(state.targetDir);
      currentCacheDir.value = state.targetDir;
      await _saveSettings();
    }

    await MigrationService.instance.recoverFromCrash(state);
  }

  /// Select the custom cache directory
  Future<void> pickCustomCacheDir() async {
    final result = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'selectCacheDir'.tr,
    );
    if (result == null) return;
    customCacheDir.value = result;
  }

  /// Migrate the data and switch to the target directory specified by customCacheDir
  Future<void> enableCustomCacheDir() async {
    if (customCacheDir.value.isEmpty) {
      NotificationService.instance.warning('warning'.tr, 'migrationTargetEmpty'.tr);
      return;
    }

    final sourceDir = await ModelRepository.instance.getModelsDirectory();
    final targetDir = customCacheDir.value;
    final defaultDir = await ModelRepository.instance.getDefaultModelsDirectory();
    final isRestoringDefault = _isSamePath(targetDir, defaultDir);

    // Pre-check
    final hasActiveDownloads = ModelRepository.instance.getActiveDownloadTasks().isNotEmpty;
    final hasRunning = allBuiltinModels.any((m) => m.isRunning);

    final check = await MigrationService.instance.preCheck(
      sourceDir: sourceDir,
      targetDir: targetDir,
      hasActiveDownloads: hasActiveDownloads,
      hasRunningModels: hasRunning,
    );

    if (!check.success) {
      // errorParams fills the placeholders (such as @needed / @available when disk space is insufficient)
      NotificationService.instance.error(
        'migrationCheckFailed'.tr,
        (check.errorKey ?? '').trParams(check.errorParams),
      );
      return;
    }

    // Listen to the migration progress
    isMigrating.value = true;
    _migrationSubscription?.cancel();
    _migrationSubscription = MigrationService.instance.progressStream.listen((p) {
      migrationPhase.value = p.phase;
      migrationProgress.value = p.progress;
      migrationCurrentFile.value = p.currentFile;
    });

    final success = await MigrationService.instance.migrate(
      sourceDir: sourceDir,
      targetDir: targetDir,
    );

    _migrationSubscription?.cancel();
    isMigrating.value = false;
    migrationPhase.value = MigrationPhase.idle;
    migrationProgress.value = 0.0;
    migrationCurrentFile.value = '';

    if (success) {
      if (isRestoringDefault) {
        _applyDefaultCacheDirState(defaultDir);
      } else {
        customCacheDirEnabled.value = true;
        ModelRepository.instance.setCustomModelsDirectory(targetDir);
        currentCacheDir.value = targetDir;
      }
      await _saveSettings();
      await refreshModels();
      NotificationService.instance.success(
        'migrationComplete'.tr,
        isRestoringDefault ? 'migrationRestoreCompleteDesc'.tr : 'migrationCompleteDesc'.tr,
      );
    } else {
      // Show the specific failure reason (such as a full disk); cases without a recorded reason, such as a cancelled migration, keep the generic hint
      final failure = MigrationService.instance.lastFailure;
      if (failure != null) {
        _logger.warning('Migration failed: $failure');
      }
      NotificationService.instance.error(
        'migrationFailed'.tr,
        (failure?.errorKey ?? 'migrationFailedDesc').trParams(failure?.errorParams ?? const {}),
      );
    }
  }

  /// Check the state of the cache directory before "Restore default"
  ///
  /// It is based on [ModelRepository.customModelsDir] (the committed configuration), not on the
  /// [customCacheDir] in the UI, which may only be a pending target. Returns null when the current directory is already the system default,
  /// in which case "Restore default" needs no user confirmation.
  Future<CacheDirRestoreInfo?> inspectCacheDirForRestore() async {
    final configured = ModelRepository.instance.customModelsDir;
    if (configured == null || configured.isEmpty) return null;

    final defaultDir = await ModelRepository.instance.getDefaultModelsDirectory();
    if (_isSamePath(configured, defaultDir)) return null;

    final accessible = await ModelRepository.instance.isDirectoryAccessible(
      configured,
      maxRetries: 1,
    );
    return CacheDirRestoreInfo(
      currentDir: configured,
      defaultDir: defaultDir,
      accessible: accessible,
    );
  }

  /// Restore the default cache directory
  ///
  /// After a successful restore the persisted custom directory configuration is cleared, and later startups no longer read the old custom directory.
  /// - already the default directory: only clean up the leftover pending target / old configuration and save;
  /// - currently using a custom directory: when [migrate] is true, the model files are first migrated back to the default directory,
  ///   otherwise only the directory is switched (files in the original directory are kept and no longer used).
  Future<void> restoreDefaultCacheDir({bool migrate = false}) async {
    final defaultDir = await ModelRepository.instance.getDefaultModelsDirectory();
    final info = await inspectCacheDirForRestore();
    if (info == null) {
      _applyDefaultCacheDirState(defaultDir);
      await _saveSettings();
      return;
    }

    customCacheDir.value = defaultDir;
    if (migrate && info.accessible) {
      await enableCustomCacheDir();
    } else {
      await switchCacheDirWithoutMigration();
    }
  }

  /// Reset the in-memory state and the ModelRepository together to the system default cache directory (without persistence)
  ///
  /// Both [customCacheDirEnabled] and [customCacheDir] must be cleared, and the caller must then call [_saveSettings],
  /// otherwise the old custom directory would still be read back from Hive at the next startup.
  void _applyDefaultCacheDirState(String defaultDir) {
    customCacheDirEnabled.value = false;
    customCacheDir.value = '';
    ModelRepository.instance.setCustomModelsDirectory(null);
    currentCacheDir.value = defaultDir;
    cacheDirNotAccessible.value = false;
  }

  /// Cancel the pending target and restore the box to the currently effective path
  void cancelPendingCacheDir() {
    customCacheDir.value = '';
  }

  /// Only switch the directory (no data migration)
  Future<void> switchCacheDirWithoutMigration() async {
    if (customCacheDir.value.isEmpty) {
      NotificationService.instance.warning('warning'.tr, 'migrationTargetEmpty'.tr);
      return;
    }

    final targetDir = customCacheDir.value;
    final defaultDir = await ModelRepository.instance.getDefaultModelsDirectory();
    final isRestoringDefault = _isSamePath(targetDir, defaultDir);

    if (!isRestoringDefault) {
      final accessible = await ModelRepository.instance.isDirectoryAccessible(targetDir);
      if (!accessible) {
        NotificationService.instance.error('error'.tr, 'cacheDirNotAccessible'.tr);
        return;
      }
    }

    if (isRestoringDefault) {
      _applyDefaultCacheDirState(defaultDir);
    } else {
      customCacheDirEnabled.value = true;
      ModelRepository.instance.setCustomModelsDirectory(targetDir);
      currentCacheDir.value = targetDir;
    }
    await _saveSettings();
    await refreshModels();
    NotificationService.instance.success('switchComplete'.tr, 'switchWithoutMigrationCompleteDesc'.tr);
  }

  bool _isSamePath(String a, String b) {
    final normalizedA = a.replaceAll('\\', '/').toLowerCase();
    final normalizedB = b.replaceAll('\\', '/').toLowerCase();
    return normalizedA == normalizedB;
  }

  /// Cancel the migration in progress
  void cancelMigration() {
    MigrationService.instance.cancelMigration();
  }
}
