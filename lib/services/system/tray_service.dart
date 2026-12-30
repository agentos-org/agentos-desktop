import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'package:agentos_runtime/agentos_runtime.dart' hide AppLogger;

import '../../shared/logging/app_logger.dart';
import '../../shared/logging/logger_config.dart';
import '../../kernel/boot/bootstrap.dart';
import 'harness_tray_helper.dart';
import 'pet_service.dart';

/// System tray service
/// 
/// Shows the app icon in the operating system menu bar/system tray,
/// providing service status viewing and quick toggle features
class TrayService with TrayListener {
  static TrayService? _instance;
  static TrayService get instance => _instance ??= TrayService._();
  static final Logger _logger = AppLogger.trayService;

  TrayService._();

  bool _initialized = false;
  StreamSubscription? _agentStatusSub;
  StreamSubscription? _llamaStatusSub;
  StreamSubscription? _whisperStatusSub;
  StreamSubscription? _ttsStatusSub;
  StreamSubscription? _opentoolDaemonStatusSub;
  StreamSubscription? _proxyStatusSub;
  StreamSubscription? _petSub;
  
  // Cache the available model of each model type (used for quick start)
  final Map<ModelTask, _CachedModelInfo?> _cachedModels = {};
  
  // Callback: wake up the main window
  VoidCallback? onShowMainWindow;
  
  // Callback: open model management and navigate to the given model
  void Function(String modelId)? onOpenModelManager;

  /// Initialize the tray service
  Future<void> init() async {
    if (_initialized) return;
    
    try {
      // Initialize window_manager
      await windowManager.ensureInitialized();
      
      // Copy the icon to the temp directory (tray_manager needs a file path)
      final iconPath = await _prepareIconFile();
      
      // Set the tray icon
      await trayManager.setIcon(iconPath);
      
      // Set the tray tooltip text
      if (Platform.isWindows) {
        await trayManager.setToolTip('AgentOS Desktop');
      }
      
      // Add listeners
      trayManager.addListener(this);
      
      // Initialize the menu
      await _updateMenu();
      
      // Listen for service state changes
      _agentStatusSub = AgentServerService.instance.statusStream.listen((_) {
        _updateMenu();
      });
      
      _llamaStatusSub = LlamaService.instance.statusStream.listen((_) {
        _updateMenu();
      });
      
      _whisperStatusSub = WhisperService.instance.statusStream.listen((_) {
        _updateMenu();
      });
      
      _ttsStatusSub = TtsService.instance.statusStream.listen((_) {
        _updateMenu();
      });
      
      _opentoolDaemonStatusSub = OpentoolDaemonService.instance.statusStream.listen((_) {
        _updateMenu();
      });
      
      final gatewayStream = GatewayHost.instance.statusStream;
      _proxyStatusSub = gatewayStream.listen((_) {
        _updateMenu();
      });

      // The pet publishes its menu and visibility through PetService
      _petSub = PetService.instance.changes.listen((_) {
        _updateMenu();
      });
      
      // Preload the available model information
      await _loadAvailableModels();
      
      // Refresh the menu after the models finish loading
      await _updateMenu();
      
      _initialized = true;
      _logger.info('Tray service initialized');
    } catch (e) {
      _logger.severe('Tray service initialization failed', e);
    }
  }

  /// Prepare the icon file
  /// 
  /// Copy the icon from assets to the temp directory and return the file path
  /// Windows needs the .ico format, while macOS/Linux use the .png format
  Future<String> _prepareIconFile() async {
    final tempDir = await getTemporaryDirectory();
    
    // Make sure the temp directory exists
    if (!tempDir.existsSync()) {
      tempDir.createSync(recursive: true);
    }
    
    final isWindows = Platform.isWindows;
    final ext = isWindows ? 'ico' : 'png';
    final iconFile = File(path.join(tempDir.path, 'agentos_tray_icon.$ext'));
    
    // Always copy from assets, to make sure the icon is the latest
    final data = await rootBundle.load('assets/icons/tray_icon.$ext');
    await iconFile.writeAsBytes(data.buffer.asUint8List());
    
    return iconFile.path;
  }

  /// Update the tray menu
  Future<void> _updateMenu() async {
    final items = <MenuItem>[];
    final pet = PetService.instance;
    // The menu is rebuilt before every popup
    final harnessRunning = await HarnessTrayHelper.instance.isRunning;
    
        
    // Open AgentOS button (Chinese label)
    items.add(MenuItem(
      key: 'open_app',
      label: 'AgentOS',
    ));
    
    // Divider
    items.add(MenuItem.separator());

    // Desktop pet (macOS/Windows), its own group above the services and models.
    // Shown: only the "桌宠" submenu (all pet options, "隐藏" last). Hidden: only "显示桌宠".
    if (pet.isSupportedPlatform) {
      if (pet.isVisible) {
        items.add(MenuItem.submenu(
          key: _petSubmenuKey,
          label: '桌宠',
          submenu: Menu(items: _buildPetSubmenuItems(pet)),
        ));
      } else {
        items.add(MenuItem(key: _petShowKey, label: '显示桌宠'));
      }
      items.add(MenuItem.separator());
    }
    
    // LiteAgent service status
    final agentRunning = AgentServerService.instance.isRunning;
    items.add(MenuItem.checkbox(
      key: 'agent_toggle',
      label: '  ${ApiConfig.liteagentNameZh}',
      checked: agentRunning,
    ));
    
    // OpenTool Daemon service status
    final daemonRunning = OpentoolDaemonService.instance.isRunning;
    items.add(MenuItem.checkbox(
      key: 'opentool_daemon_toggle',
      label: '  ${ApiConfig.opentoolNameZh}',
      checked: daemonRunning,
    ));
    
    // Service status of each task (using Chinese names)
    final modelDisplayNames = {
      ModelTask.chat: ApiConfig.llmChatNameZh,
      ModelTask.embedding: ApiConfig.llmEmbeddingNameZh,
      ModelTask.tts: ApiConfig.llmTtsNameZh,
      ModelTask.asr: ApiConfig.llmAsrNameZh,
      ModelTask.decision: ApiConfig.llmDecisionNameZh,
    };
    
    for (final type in modelDisplayNames.keys) {
      final isRunning = _isModelTypeRunning(type);
      final modelId = _getRunningModelId(type);
      final hasAvailableModel = _cachedModels[type] != null;
      final displayName = modelDisplayNames[type] ?? type.displayNameCN;
      
      String label = '  $displayName';
      if (isRunning && modelId != null) {
        // Truncate the model name (at most 12 characters)
        final shortId = modelId.length > 12 
            ? '${modelId.substring(0, 9)}...' 
            : modelId;
        label = '  $displayName - $shortId';
      }
      
      items.add(MenuItem.checkbox(
        key: 'model_${type.name}',
        label: label,
        checked: isRunning,
        // Running ones can be turned off; those not running but with an available model can be turned on
        disabled: !isRunning && !hasAvailableModel,
      ));
    }
    
    // Divider
    // AgentOS Harness helper
    items.add(MenuItem.separator());
    items.add(MenuItem(
      key: 'harness_open',
      label: harnessRunning ? '打开 Harness' : '启动 Harness',
    ));
    items.add(MenuItem(
      key: 'harness_quit',
      label: '退出 Harness',
      disabled: !harnessRunning,
    ));

    // Quit button (Chinese label)
    items.add(MenuItem(
      key: 'quit',
      label: '退出',
    ));
    
    // Settings menu
    final menu = Menu(items: items);
    await trayManager.setContextMenu(menu);
  }

  static const String _petShowKey = 'pet_show';
  static const String _petHideKey = 'pet_hide';
  static const String _petSubmenuKey = 'pet_menu';
  static const String _petCommandPrefix = 'pet:';

  /// Items of the "桌宠" submenu: the options published by the pet followed by "隐藏".
  /// The pet's own show/hide entry is skipped, "隐藏" covers it. Right after a start the pet has
  /// not published its menu yet, so only "隐藏" is there for a moment.
  List<MenuItem> _buildPetSubmenuItems(PetService pet) {
    final entries = PetMenuEntry.withoutVisibility(pet.menu);
    return [
      ..._petMenuItems(entries),
      if (entries.isNotEmpty) MenuItem.separator(),
      MenuItem(key: _petHideKey, label: '隐藏'),
    ];
  }

  List<MenuItem> _petMenuItems(List<PetMenuEntry> entries) {
    return entries.map((entry) {
      switch (entry.kind) {
        case PetMenuKind.separator:
          return MenuItem.separator();
        case PetMenuKind.submenu:
          return MenuItem.submenu(
            label: entry.label,
            submenu: Menu(items: _petMenuItems(entry.items)),
          );
        case PetMenuKind.item:
          final key = '$_petCommandPrefix${entry.id}';
          if (entry.checked != null) {
            return MenuItem.checkbox(
              key: key,
              label: entry.label,
              checked: entry.checked!,
              disabled: !entry.enabled,
            );
          }
          return MenuItem(key: key, label: entry.label, disabled: !entry.enabled);
      }
    }).toList();
  }

  /// Tray icon click event
  @override
  void onTrayIconMouseDown() {
    if (Platform.isWindows) {
      // Windows: left click shows the main window directly
      _showMainWindow();
    } else {
      // macOS: left click shows the menu
      _showTrayMenu();
    }
  }

  /// Tray icon right-click event
  @override
  void onTrayIconRightMouseDown() {
    _showTrayMenu();
  }

  Future<void> _showTrayMenu() async {
    await _updateMenu();
    await trayManager.popUpContextMenu();
  }

  /// Menu item click event
  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case 'proxy_toggle':
        // Toggle the API Gateway service
        if (GatewayHost.instance.isRunning) {
          await GatewayHost.instance.stop();
        } else {
          await GatewayHost.instance.start();
        }
        await _updateMenu();
        break;
        
      case 'agent_toggle':
        // Toggle the LiteAgent service
        if (AgentServerService.instance.isRunning) {
          await AgentServerService.instance.stopServer();
        } else {
          await AgentServerService.instance.startServer();
        }
        await _updateMenu();
        break;
        
      case 'opentool_daemon_toggle':
        // Toggle the OpenTool Daemon service
        if (OpentoolDaemonService.instance.isRunning) {
          await OpentoolDaemonService.instance.stopDaemon();
        } else {
          await OpentoolDaemonService.instance.startDaemon();
        }
        await _updateMenu();
        break;
        
      case 'open_app':
        // Wake up the main window
        await _showMainWindow();
        break;

      case _petShowKey:
        // PetService updates its state first, so the refreshed menu already shows the pet submenu
        await PetService.instance.show();
        await _updateMenu();
        break;

      case _petHideKey:
        // The pet process stays alive, it is only hidden
        await PetService.instance.hide();
        await _updateMenu();
        break;

      case 'harness_open':
        await HarnessTrayHelper.instance.open();
        await _updateMenu();
        break;

      case 'harness_quit':
        await HarnessTrayHelper.instance.quit();
        await _updateMenu();
        break;
        
      case 'quit':
        // Quit the app
        await _quitApp();
        break;
        
      default:
        // Pet submenu command, forwarded to the pet which owns the menu
        if (menuItem.key?.startsWith(_petCommandPrefix) == true) {
          PetService.instance.sendCommand(menuItem.key!.substring(_petCommandPrefix.length));
          break;
        }
        // Handle the model service switch
        if (menuItem.key?.startsWith('model_') == true) {
          final typeName = menuItem.key!.substring(6); // Remove the 'model_' prefix
          final type = ModelTask.values.firstWhere(
            (t) => t.name == typeName,
            orElse: () => ModelTask.chat,
          );
          
          await _toggleModelService(type);
        }
        break;
    }
  }
  
  /// Toggle the model service switch
  Future<void> _toggleModelService(ModelTask type) async {
    final isRunning = _isModelTypeRunning(type);
    
    if (isRunning) {
      // Stop the service
      await _stopModelService(type);
    } else {
      // Start the service
      await _startModelService(type);
    }
    
    await _updateMenu();
  }
  
  /// Check whether the model service of the given type is running
  bool _isModelTypeRunning(ModelTask type) {
    if (type == ModelTask.asr) {
      return WhisperService.instance.isRunning;
    }
    if (type == ModelTask.tts) {
      return TtsService.instance.isRunning;
    }
    return LlamaService.instance.isRunning(type);
  }
  
  /// Get the running model ID
  String? _getRunningModelId(ModelTask type) {
    if (type == ModelTask.asr) {
      return WhisperService.instance.runningModelId;
    }
    if (type == ModelTask.tts) {
      return TtsService.instance.runningModelId;
    }
    final modelIds = LlamaService.instance.getRunningModelIds(type);
    return modelIds.isNotEmpty ? modelIds.first : null;
  }
  
  /// Stop the model service
  Future<void> _stopModelService(ModelTask type) async {
    if (type == ModelTask.asr) {
      await WhisperService.instance.stopServer();
    } else if (type == ModelTask.tts) {
      await TtsService.instance.stopServer();
    } else {
      await LlamaService.instance.stopServerForType(type);
    }
  }
  
  /// Start the model service
  Future<void> _startModelService(ModelTask type) async {
    final cached = _cachedModels[type];
    if (cached == null) {
      _logger.warning('No available ${type.name} model');
      return;
    }
    
    _logger.info('Starting ${type.name} service: ${cached.modelId}');
    
    if (type == ModelTask.asr) {
      // Whisper service
      await WhisperService.instance.startServer(
        modelPath: cached.modelPath,
        modelId: cached.modelId,
      );
    } else if (type == ModelTask.tts) {
      // TTS service
      await TtsService.instance.startServer(
        modelPath: cached.modelPath,
        modelId: cached.modelId,
        vocoderPath: cached.vocoderPath,
      );
    } else {
      // Llama service
      await LlamaService.instance.startServerForType(
        modelType: type,
        modelPath: cached.modelPath,
        modelId: cached.modelId,
        mmprojPath: cached.mmprojPath,
      );
    }
    
    // After starting the model, open the main window and navigate to model management
    if (onOpenModelManager != null) {
      onOpenModelManager!(cached.modelId);
    }
  }
  
  /// Load the available models of each type
  Future<void> _loadAvailableModels() async {
    try {
      // Get the local model list
      final localModels = await ModelRepository.instance.getLocalModels();
      // Get the metadata of imported models (including type information)
      final importedMeta = await ModelRepository.instance.getImportedModelsMeta();
      // Get the built-in model list (used to match types)
      final builtinModels = await ModelRepository.instance.getBuiltinModels();
      
      // Clear the cache
      _cachedModels.clear();
      
      for (final local in localModels) {
        // Determine the model type
        ModelTask? type;
        String? mmprojPath;
        String? vocoderPath;
        
        // Look it up from the imported metadata first
        final meta = importedMeta[local.modelId];
        if (meta != null) {
          type = meta.task;
        } else {
          // Match from the built-in model list
          final builtin = builtinModels.where((m) => m.id == local.modelId).firstOrNull;
          if (builtin != null) {
            type = builtin.task;
            // VLM models need an mmproj file
            if (builtin.needsMmproj) {
              mmprojPath = await ModelRepository.instance.getMmprojPath(local.modelId);
              if (mmprojPath == null) continue;
            }
            // TTS models need a vocoder file
            if (builtin.needsVocoder) {
              vocoderPath = await ModelRepository.instance.getVocoderPath(
                local.modelId,
                vocoderUrl: builtin.vocoderUrl,
              );
              if (vocoderPath == null) continue;
            }
          }
        }
        
        // Defaults to the text generation type
        type ??= ModelTask.chat;
        
        // If this type has no cached model yet, cache it
        if (_cachedModels[type] == null) {
          _cachedModels[type] = _CachedModelInfo(
            modelId: local.modelId,
            modelPath: local.filePath,
            mmprojPath: mmprojPath,
            vocoderPath: vocoderPath,
          );
        }
      }
      
      _logger.info('Loaded available models: ${_cachedModels.keys.map((t) => t.name).join(', ')}');
    } catch (e) {
      _logger.severe('Failed to load available models', e);
    }
  }
  
  /// Refresh the available model cache
  Future<void> refreshAvailableModels() async {
    await _loadAvailableModels();
    await _updateMenu();
  }

  /// Refresh tray actions after bundled apps finish loading.
  Future<void> refreshMenu() => _updateMenu();

  /// Show the main window
  Future<void> _showMainWindow() async {
    try {
      // Try the callback first
      if (onShowMainWindow != null) {
        onShowMainWindow!();
      }
      
      // Windows: restore the taskbar icon
      if (Platform.isWindows) {
        await windowManager.setSkipTaskbar(false);
      }
      
      // Activate the window using window_manager
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      _logger.severe('Failed to show main window', e);
    }
  }

  /// Quit the app
  Future<void> _quitApp() async {
    await Bootstrap.shutdown();
    await LoggerConfig.dispose();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
    exit(0);
  }

  /// Dispose the tray service
  Future<void> dispose() async {
    _agentStatusSub?.cancel();
    _llamaStatusSub?.cancel();
    _whisperStatusSub?.cancel();
    _ttsStatusSub?.cancel();
    _opentoolDaemonStatusSub?.cancel();
    _proxyStatusSub?.cancel();
    _petSub?.cancel();
    trayManager.removeListener(this);
    await trayManager.destroy();
    _initialized = false;
  }
}

/// Cached model information
class _CachedModelInfo {
  final String modelId;
  final String modelPath;
  final String? mmprojPath;
  final String? vocoderPath;
  
  _CachedModelInfo({
    required this.modelId,
    required this.modelPath,
    this.mmprojPath,
    this.vocoderPath,
  });
}


