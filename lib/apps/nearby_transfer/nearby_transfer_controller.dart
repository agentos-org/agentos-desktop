import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
// ignore: implementation_imports
import 'package:desktop_drop/src/events.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:agentos_api/agentos_api.dart'
    show PeerDeviceEvent, FileReceivePolicy, TransferFileInfo, TransferSession, TransferState,
         TransferCancelSource, FileTransferState, TransferHistoryRecord, TransferDirection,
         UserProfile;
import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;

import '../../services/system/system_prefs_service.dart';
import '../../services/system/notification_service.dart';
import '../../services/system/nearby_send_service.dart';
import '../../kernel/boot/boot_controller.dart';
import 'nearby_receive_tracker.dart';
import 'nearby_transfer_models.dart';
import 'nearby_transfer_navigation.dart';

/// Core controller of nearby transfer, managing all shared state
class NearbyTransferController extends GetxController {
  static final _logger = Logger('NearbyTransferController');
  static const _prefsKeyEnabled = 'nearby_transfer.enabled';
  static const _prefsKeyAutoAccept = 'nearby_transfer.auto_accept';
  static const _prefsKeySaveDir = 'nearby_transfer.save_dir';
  static const _prefsKeyFavorites = 'nearby_transfer.paired_devices';

  // --- Navigation state ---
  final currentNavIndex = 0.obs;
  final sendShowHistory = false.obs;
  final receiveShowHistory = false.obs;

  // --- Core switches ---
  final enabled = false.obs;
  final autoAccept = true.obs;

  // --- Save directory ---
  late String _currentSaveDir;
  String get currentSaveDir => _currentSaveDir;
  final pendingSaveDir = ''.obs;
  final showSaveDirAdvanced = false.obs;

  // --- This device's information (the "me" that other devices see in their nearby list) ---
  final selfName = ''.obs;
  final selfDeviceName = ''.obs;
  StreamSubscription<UserProfile?>? _selfProfileSub;

  // --- Favorite devices ---
  final favorites = <FavoriteDevice>[].obs;

  // --- Discovered devices ---
  final scanResults = <ScanResult>[].obs;
  StreamSubscription<PeerDeviceEvent>? _peerSub;
  final isScanning = false.obs;

  // --- Send page: file container ---
  final pendingFiles = <PendingFile>[].obs;
  final isDragging = false.obs;

  // --- Drag hover over the file area (true only when the mouse is above the file area) ---
  final isFileSectionDragHovered = false.obs;

  // --- Nearby device hovered by a drag (tracked only when an external drag enters) ---
  final dragHoveredDeviceId = RxnString();

  // --- Send page: multi-select of devices ---
  final selectedDeviceIds = <String>{}.obs;

  // --- Multi-device sequential send state ---
  final isSending = false.obs;
  final deviceSendStatuses = <DeviceSendStatus>[].obs;
  final currentSendingDeviceIndex = (-1).obs;
  final activeSession = Rxn<TransferSession>();
  StreamSubscription<TransferSession>? _progressSub;

  // --- External send request ---
  StreamSubscription<List<String>>? _nearbySendSub;

  // --- IP device online status probing ---
  final favoriteOnlineStatus = <String, bool?>{}.obs;
  final isProbing = false.obs;
  Timer? _ipProbeTimer;
  static const _ipProbeInterval = Duration(seconds: 30);
  static const _ipProbeTimeout = Duration(seconds: 3);

  // --- Receive page: active receive sessions ---
  // The receive sessions are owned by the app-lifetime [NearbyReceiveTracker], not by this window-scoped controller:
  // files received while this app is closed (or minimized) must still be shown when it is opened later.
  NearbyReceiveTracker get _receiveTracker => NearbyReceiveTracker.instance;

  /// Active / finished receive sessions, newest first.
  RxList<ActiveReceiveSession> get activeReceiveSessions =>
      _receiveTracker.sessions;

  // --- Receive session count statistics (shown live on the sidebar "Receive" tab; RxInt notifies only when the value changes) ---
  RxInt get receivingReceiveCount => _receiveTracker.receivingCount;
  RxInt get completedReceiveCount => _receiveTracker.completedCount;

  // --- History version number (used to trigger a refresh of the history page) ---
  final historyVersion = 0.obs;

  // --- File list scroll controller ---
  final fileListScrollController = ScrollController();
  int _prevFileCount = 0;

  RuntimeServiceLocator get _locator => GatewayHost.instance.serviceLocator;

  static String get defaultSaveDir {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.systemTemp.path;
    return '$home${Platform.pathSeparator}Downloads';
  }

  @override
  void onInit() {
    super.onInit();
    final prefs = SystemPrefsService.instance;
    enabled.value = prefs.getBool(_prefsKeyEnabled) ?? true;
    autoAccept.value = prefs.getBool(_prefsKeyAutoAccept) ?? true;
    _currentSaveDir = prefs.getString(_prefsKeySaveDir) ?? defaultSaveDir;
    pendingSaveDir.value = _currentSaveDir;
    _loadFavorites();
    _syncToRuntime();
    _startListening();
    _refreshSelfInfo();
    _selfProfileSub = _locator.userProfileChangedStream.listen((_) => _refreshSelfInfo());
    if (Get.isRegistered<BootController>()) {
      Get.find<BootController>().syncUserProfileThrottled();
    }
    DesktopDrop.instance.init();
    DesktopDrop.instance.addRawDropEventListener(_onRawDropEvent);
    _nearbySendSub = NearbySendService.instance.onFilesReceived.listen((_) {
      currentNavIndex.value = 0;
      _loadExternalFiles();
    });
    // Start the periodic online status probing of IP devices
    if (enabled.value) _startIpProbeTimer();
    // When leaving the send page, automatically clear the send result if there is a completed one
    // Trigger one online status probe when switching to the send page
    ever(currentNavIndex, (index) {
      if (index != 0 && hasSendResults) {
        clearSendResults();
      }
      if (index == 0 && enabled.value) {
        probeIpDeviceStatuses();
      }
    });
    // Listen for file list changes and automatically scroll to the bottom when files are added
    ever(pendingFiles, (files) {
      if (files.length > _prevFileCount) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (fileListScrollController.hasClients &&
              fileListScrollController.position.maxScrollExtent > 0) {
            fileListScrollController.animateTo(
              fileListScrollController.position.maxScrollExtent,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
        });
      }
      _prevFileCount = files.length;
    });
    // Page navigation triggered by clicking a system notification: switch pages directly when the app is already open,
    // otherwise (the app was just started by the notification) consume the pending intent recorded before startup.
    NearbyTransferNavigation.attach(_openNavPage);
    final pendingNav = NearbyTransferNavigation.takePending();
    if (pendingNav != null) _openNavPage(pendingNav);
  }

  /// Switch to the given sidebar page and return to the "current" view of that page (not the history).
  void _openNavPage(int index) {
    sendShowHistory.value = false;
    receiveShowHistory.value = false;
    currentNavIndex.value = index;
  }

  @override
  void onClose() {
    NearbyTransferNavigation.detach(_openNavPage);
    _stopIpProbeTimer();
    DesktopDrop.instance.removeRawDropEventListener(_onRawDropEvent);
    _selfProfileSub?.cancel();
    _nearbySendSub?.cancel();
    _peerSub?.cancel();
    _progressSub?.cancel();
    fileListScrollController.dispose();
    NearbySendService.instance.cancelRequest();
    super.onClose();
  }

  // =========================================================================
  // This device's information
  // =========================================================================

  /// Refresh this device's displayed information; the rules are consistent with the discovery broadcast (alias / deviceModel):
  /// the name takes the logged-in user name first, otherwise falls back to the device name; when the device name is empty it falls back to the host name.
  void _refreshSelfInfo() {
    final deviceName = _locator.deviceDisplayName.isNotEmpty
        ? _locator.deviceDisplayName
        : Platform.localHostname;
    final profileName = _locator.userProfile?.name;
    selfDeviceName.value = deviceName;
    selfName.value =
        (profileName != null && profileName.isNotEmpty) ? profileName : deviceName;
  }

  // =========================================================================
  // Settings related
  // =========================================================================

  void _syncToRuntime() {
    _locator.setNearbyTransferEnabled(enabled.value);
    _locator.setReceivePolicy(
      autoAccept.value
          ? FileReceivePolicy.autoAccept
          : FileReceivePolicy.requireConfirm,
    );
    _locator.setSaveDirectory(_currentSaveDir);
  }

  Future<void> toggleEnabled(bool value) async {
    enabled.value = value;
    await SystemPrefsService.instance.setBool(_prefsKeyEnabled, value);
    _syncToRuntime();
    if (value) {
      await _locator.nearbyReady;
      _startListening();
      _startIpProbeTimer();
    } else {
      _peerSub?.cancel();
      _peerSub = null;
      isScanning.value = false;
      scanResults.clear();
      _stopIpProbeTimer();
      favoriteOnlineStatus.clear();
    }
  }

  Future<void> toggleAutoAccept(bool value) async {
    autoAccept.value = value;
    await SystemPrefsService.instance.setBool(_prefsKeyAutoAccept, value);
    _locator.setReceivePolicy(
      value
          ? FileReceivePolicy.autoAccept
          : FileReceivePolicy.requireConfirm,
    );
  }

  Future<void> pickSaveDir() async {
    final result = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'nearbySaveDirSelect'.tr,
    );
    if (result == null) return;
    pendingSaveDir.value = result;
  }

  void restoreDefaultSaveDir() {
    pendingSaveDir.value = defaultSaveDir;
  }

  Future<void> confirmSaveDir() async {
    _currentSaveDir = pendingSaveDir.value;
    await SystemPrefsService.instance.setString(_prefsKeySaveDir, _currentSaveDir);
    _locator.setSaveDirectory(_currentSaveDir);
  }

  void cancelSaveDir() {
    pendingSaveDir.value = _currentSaveDir;
  }

  bool get hasPendingSaveDirChange => pendingSaveDir.value != _currentSaveDir;

  // =========================================================================
  // Favorite devices
  // =========================================================================

  void _loadFavorites() {
    final raw = SystemPrefsService.instance.getString(_prefsKeyFavorites);
    if (raw == null || raw.isEmpty) {
      favorites.clear();
      return;
    }
    try {
      final list = jsonDecode(raw) as List;
      favorites.value = list
          .map((e) => FavoriteDevice.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _logger.warning('Failed to load favorites: $e');
      favorites.clear();
    }
  }

  Future<void> _saveFavorites() async {
    final json = jsonEncode(favorites.map((d) => d.toJson()).toList());
    await SystemPrefsService.instance.setString(_prefsKeyFavorites, json);
  }

  /// Check whether the given IP is already in the favorite device list
  bool isIpInFavorites(String ip) {
    return favorites.any((d) => d.ip == ip);
  }

  Future<void> addFavorite(FavoriteDevice device) async {
    favorites.removeWhere((d) => d.ip == device.ip);
    favorites.insert(0, device);
    await _saveFavorites();
  }

  Future<void> removeFavorite(int index) async {
    favorites.removeAt(index);
    await _saveFavorites();
  }

  Future<void> updateFavorite(int index, FavoriteDevice device) async {
    if (index < 0 || index >= favorites.length) return;
    favorites[index] = device;
    await _saveFavorites();
  }

  Future<void> sendPairingRequest(
    String ip,
    BuildContext dialogContext,
    void Function(void Function()) setDialogState,
    void Function(String error) onError, {
    String? alias,
  }) async {
    try {
      final result = await _locator.sendPairingRequest(targetHost: ip);
      if (result != null) {
        final device = FavoriteDevice(
          ip: ip,
          name: result.alias,
          deviceName: result.deviceModel,
          deviceId: result.fingerprint,
          port: result.port,
          avatarUrl: result.avatarUrl,
          alias: alias,
          addedAt: DateTime.now(),
        );
        await addFavorite(device);
        if (dialogContext.mounted) Navigator.of(dialogContext).pop();
        NotificationService.instance.success(
          'nearbyTransfer'.tr,
          'nearbyPairingSuccess'.tr,
        );
      } else {
        onError('nearbyPairingDeclined'.tr);
      }
    } catch (e) {
      _logger.warning('Pairing request failed: $e');
      onError('nearbyPairingFailed'.tr);
    }
  }

  // =========================================================================
  // Device discovery
  // =========================================================================

  List<ScanResult> _buildScanResults() {
    final remotePeers = _locator.discoveredPeers;
    final selfDeviceId = _locator.deviceFingerprint;
    final results = <ScanResult>[];

    for (final peer in remotePeers) {
      if (peer.deviceId == selfDeviceId) continue;
      results.add(ScanResult(
        username: peer.name,
        deviceName: peer.deviceName,
        deviceId: peer.deviceId,
        host: peer.host,
        port: peer.port,
        avatarUrl: peer.avatarUrl,
      ));
    }
    return results;
  }

  void _startListening() {
    _peerSub?.cancel();
    _peerSub = null;
    if (enabled.value) {
      scanResults.value = _buildScanResults();
      isScanning.value = true;
      _syncFavoriteStatusFromPeers();
      _peerSub = _locator.peerEventStream.listen(
        (event) {
          scanResults.value = _buildScanResults();
          _syncFavoriteStatusFromPeers();
        },
        onError: (error) {
          _logger.warning('peerEventStream error: $error');
          _peerSub?.cancel();
          _peerSub = null;
          isScanning.value = false;
        },
        onDone: () {
          _logger.fine('peerEventStream closed');
          _peerSub = null;
          isScanning.value = false;
        },
      );
    }
  }

  /// Update the online status of IP devices by matching IPs against the nearby discovered device list
  void _syncFavoriteStatusFromPeers() {
    if (favorites.isEmpty) return;
    final peerHosts = <String>{};
    for (final peer in _locator.discoveredPeers) {
      peerHosts.add(peer.host);
    }
    for (final fav in favorites) {
      if (peerHosts.contains(fav.ip)) {
        if (favoriteOnlineStatus[fav.deviceId] != true) {
          favoriteOnlineStatus[fav.deviceId] = true;
          // The device just came online, clear the avatar negative cache to trigger a reload
          final avatarUrl = 'https://${fav.ip}:${fav.port}/api/localsend/v2/avatar';
          PeerAvatarImage.clearCacheForUrl(avatarUrl);
        }
      } else {
        // Mark as offline because of leaving only when the device had previously been marked online by nearby discovery
        // Avoid overwriting the accurate result obtained by the timer probe
        if (favoriteOnlineStatus[fav.deviceId] == true) {
          favoriteOnlineStatus[fav.deviceId] = false;
        }
      }
    }
  }

  void refreshScanning() {
    _startListening();
  }

  // =========================================================================
  // IP device online status probing
  // =========================================================================

  void _startIpProbeTimer() {
    _ipProbeTimer?.cancel();
    // First probe after a 1 second delay
    Future.delayed(const Duration(seconds: 1), () {
      if (!isClosed) probeIpDeviceStatuses();
    });
    _ipProbeTimer = Timer.periodic(_ipProbeInterval, (_) {
      if (!isClosed) probeIpDeviceStatuses();
    });
  }

  void _stopIpProbeTimer() {
    _ipProbeTimer?.cancel();
    _ipProbeTimer = null;
  }

  /// Probe the online status of all IP devices in parallel, and refresh the avatar cache at the same time
  Future<void> probeIpDeviceStatuses() async {
    if (favorites.isEmpty || !enabled.value) return;
    isProbing.value = true;

    final futures = <Future>[];
    for (final fav in favorites) {
      futures.add(_probeSingleDevice(fav));
    }
    await Future.wait(futures);
    isProbing.value = false;
  }

  Future<void> _probeSingleDevice(FavoriteDevice fav) async {
    final url = 'https://${fav.ip}:${fav.port}/api/localsend/v2/avatar';
    final client = HttpClient();
    client.badCertificateCallback = (_, __, ___) => true;
    client.connectionTimeout = _ipProbeTimeout;

    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close().timeout(_ipProbeTimeout);
      await response.drain<void>();
      // Request succeeded (any HTTP response) = the device is online
      favoriteOnlineStatus[fav.deviceId] = true;
      // Clear the negative cache of PeerAvatarImage so the avatar can reload
      PeerAvatarImage.clearCacheForUrl(url);
    } catch (_) {
      favoriteOnlineStatus[fav.deviceId] = false;
    } finally {
      client.close();
    }
  }

  // =========================================================================
  // Device selection (multi-select)
  // =========================================================================

  void toggleDeviceSelection(String deviceId) {
    if (isSending.value) return;
    if (selectedDeviceIds.contains(deviceId)) {
      selectedDeviceIds.remove(deviceId);
    } else {
      selectedDeviceIds.add(deviceId);
    }
  }

  bool isDeviceSelected(String deviceId) => selectedDeviceIds.contains(deviceId);

  /// Select only the given device and deselect all others (nearby + IP)
  void selectOnlyDevice(String deviceId) {
    if (isSending.value) return;
    selectedDeviceIds.clear();
    selectedDeviceIds.add(deviceId);
  }

  /// Get all selected devices (matched from the favorite and discovered lists)
  List<ScanResult> get selectedDevices {
    final allDevices = <ScanResult>[];
    for (final fav in favorites) {
      allDevices.add(ScanResult(
        username: fav.name,
        deviceName: fav.deviceName,
        deviceId: fav.deviceId,
        host: fav.ip,
        port: fav.port,
        avatarUrl: fav.avatarUrl,
      ));
    }
    for (final sr in scanResults) {
      if (!allDevices.any((d) => d.deviceId == sr.deviceId)) {
        allDevices.add(sr);
      }
    }
    return allDevices.where((d) => selectedDeviceIds.contains(d.deviceId)).toList();
  }

  // =========================================================================
  // File operations (send page)
  // =========================================================================

  void _loadExternalFiles() {
    final externalFiles = NearbySendService.instance.consumeRequestFiles();
    if (externalFiles != null && externalFiles.isNotEmpty) {
      addXFiles(externalFiles);
    }
  }

  void _onRawDropEvent(DropEvent event) {
    if (currentNavIndex.value != 0) return;
    if (event is DropEnterEvent) {
      isDragging.value = true;
    } else if (event is DropExitEvent) {
      isDragging.value = false;
      isFileSectionDragHovered.value = false;
      dragHoveredDeviceId.value = null;
    } else if (event is DropDoneEvent) {
      isDragging.value = false;
      isFileSectionDragHovered.value = false;
      _logger.info('Raw drop received: ${event.files.length} item(s)');
      _handleDroppedFiles(event.files);
      final hoveredDevice = dragHoveredDeviceId.value;
      if (hoveredDevice != null) {
        selectOnlyDevice(hoveredDevice);
        dragHoveredDeviceId.value = null;
      }
    }
  }

  Future<void> _handleDroppedFiles(List<DropItem> items) async {
    for (final item in items) {
      final filePath = item.path;
      if (filePath.isEmpty) continue;
      if (item.extraAppleBookmark != null && item.extraAppleBookmark!.isNotEmpty) {
        try {
          await DesktopDrop.instance.startAccessingSecurityScopedResource(bookmark: item.extraAppleBookmark!);
        } catch (e) {
          _logger.warning('Failed to start security-scoped access for $filePath: $e');
        }
      }
    }
    await addXFiles(items.map((f) => f.path).where((p) => p.isNotEmpty).toList());
  }

  Future<void> addXFiles(List<String> paths) async {
    for (final filePath in paths) {
      try {
        final type = await FileSystemEntity.type(filePath);
        if (type == FileSystemEntityType.directory) {
          await _addDirectory(filePath);
        } else if (type == FileSystemEntityType.file) {
          final file = File(filePath);
          final stat = await file.stat();
          pendingFiles.add(PendingFile(
            path: filePath,
            name: p.basename(filePath),
            size: stat.size,
            isDirectory: false,
          ));
        } else if (type == FileSystemEntityType.link) {
          final resolved = await File(filePath).resolveSymbolicLinks();
          final resolvedType = await FileSystemEntity.type(resolved);
          if (resolvedType == FileSystemEntityType.directory) {
            await _addDirectory(resolved);
          } else if (resolvedType == FileSystemEntityType.file) {
            final stat = await File(resolved).stat();
            pendingFiles.add(PendingFile(
              path: resolved,
              name: p.basename(filePath),
              size: stat.size,
              isDirectory: false,
            ));
          }
        }
      } catch (e) {
        _logger.warning('Failed to add file "$filePath": $e');
      }
    }
  }

  Future<void> _addDirectory(String dirPath) async {
    final dir = Directory(dirPath);
    int totalSize = 0;
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) {
        totalSize += (await entity.stat()).size;
      }
    }
    pendingFiles.add(PendingFile(
      path: dirPath,
      name: p.basename(dirPath),
      size: totalSize,
      isDirectory: true,
    ));
  }

  Future<void> pickFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      dialogTitle: 'nearbyAddFiles'.tr,
    );
    if (result == null) return;
    for (final pf in result.files) {
      if (pf.path == null) continue;
      await addXFiles([pf.path!]);
    }
  }

  Future<void> pickFolder() async {
    final result = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'nearbyAddFolder'.tr,
    );
    if (result == null) return;
    await _addDirectory(result);
  }

  void removeFile(int index) {
    if (isSending.value) return;
    pendingFiles.removeAt(index);
  }

  void clearFiles() {
    if (isSending.value) return;
    pendingFiles.clear();
  }

  // =========================================================================
  // Multi-device sequential send
  // =========================================================================

  /// Prepare the list of TransferFileInfo to send
  Future<List<TransferFileInfo>> _buildTransferFiles() async {
    final filesToSend = <TransferFileInfo>[];
    for (final pf in pendingFiles) {
      final actualType = await FileSystemEntity.type(pf.path);
      final isDir = pf.isDirectory || actualType == FileSystemEntityType.directory;
      if (isDir) {
        final dir = Directory(pf.path);
        await for (final entity in dir.list(recursive: true)) {
          if (entity is File) {
            final stat = await entity.stat();
            filesToSend.add(TransferFileInfo(
              fileName: p.relative(entity.path, from: p.dirname(pf.path)),
              size: stat.size,
              filePath: entity.path,
            ));
          }
        }
      } else {
        filesToSend.add(TransferFileInfo(
          fileName: pf.name,
          size: pf.size,
          filePath: pf.path,
        ));
      }
    }
    return filesToSend;
  }

  Future<void> startMultiDeviceSending() async {
    final devices = selectedDevices;
    if (pendingFiles.isEmpty || devices.isEmpty) return;

    isSending.value = true;
    currentSendingDeviceIndex.value = -1;
    activeSession.value = null;
    deviceSendStatuses.value = devices
        .map((d) => DeviceSendStatus(device: d))
        .toList();

    final filesToSend = await _buildTransferFiles();
    if (filesToSend.isEmpty) {
      isSending.value = false;
      return;
    }

    for (int i = 0; i < deviceSendStatuses.length; i++) {
      if (!isSending.value) break;

      currentSendingDeviceIndex.value = i;
      _updateDeviceStatus(i, DeviceSendState.connecting);

      try {
        await _sendToSingleDevice(i, deviceSendStatuses[i].device, filesToSend);
      } catch (e) {
        _logger.warning('Send to device ${deviceSendStatuses[i].device.deviceId} failed: $e');
        _updateDeviceStatus(i, DeviceSendState.failed, errorMessage: e.toString());
      }
    }

    currentSendingDeviceIndex.value = -1;
    isSending.value = false;
  }

  Future<void> _sendToSingleDevice(int index, ScanResult device, List<TransferFileInfo> files) async {
    _updateDeviceStatus(index, DeviceSendState.connecting);
    activeSession.value = null;

    // Determine if this is an IP-added favorite device.
    // If so, send directly using stored host/port instead of discoveredPeers.
    final matchingFav = favorites.cast<FavoriteDevice?>().firstWhere(
      (f) => f!.deviceId == device.deviceId,
      orElse: () => null,
    );

    _updateDeviceStatus(index, DeviceSendState.sending);

    final completer = Completer<TransferState>();
    _progressSub?.cancel();

    String? pendingTransferId;
    _progressSub = _locator.fileTransferProgressStream?.listen((session) {
      pendingTransferId ??= session.transferId;
      if (session.transferId != pendingTransferId) return;
      activeSession.value = session;
      activeSession.refresh();
      _updateDeviceStatus(index, DeviceSendState.sending, progress: session.progress);
      if (session.state == TransferState.completed ||
          session.state == TransferState.failed ||
          session.state == TransferState.cancelled) {
        if (!completer.isCompleted) {
          completer.complete(session.state);
        }
      }
    });

    try {
      await _locator.sendFiles(
        targetDeviceId: device.deviceId,
        bundleId: 'com.agentos.desktop',
        files: files,
        targetHost: matchingFav?.ip,
        targetPort: matchingFav?.port,
      );

      final result = await completer.future.timeout(
        const Duration(minutes: 30),
        onTimeout: () => TransferState.failed,
      );

      if (result == TransferState.completed) {
        _updateDeviceStatus(index, DeviceSendState.completed);
      } else if (result == TransferState.cancelled) {
        if (activeSession.value?.cancelSource == TransferCancelSource.peer) {
          // The receiver cancelled this receive on the peer device: this is neither a send failure nor a cancel on this device.
          _updateDeviceStatus(index, DeviceSendState.cancelled,
              errorMessage: 'nearbySendCancelledByReceiver'.tr);
        } else {
          _updateDeviceStatus(index, DeviceSendState.failed,
              errorMessage: 'nearbySendCancelled'.tr);
        }
      } else {
        final errorMsg = activeSession.value?.errorMessage;
        _updateDeviceStatus(index, DeviceSendState.failed,
            errorMessage: errorMsg ?? 'nearbySendFailed'.tr);
      }
    } catch (e) {
      _updateDeviceStatus(index, DeviceSendState.failed,
          errorMessage: e.toString());
    } finally {
      _progressSub?.cancel();
      _progressSub = null;
      activeSession.value = null;
    }
  }

  void _updateDeviceStatus(int index, DeviceSendState state, {
    double? progress,
    String? errorMessage,
  }) {
    if (index < 0 || index >= deviceSendStatuses.length) return;
    deviceSendStatuses[index] = deviceSendStatuses[index].copyWith(
      state: state,
      progress: progress,
      errorMessage: errorMessage,
    );
  }

  Future<void> cancelMultiDeviceSending() async {
    // Update the state of all unfinished devices to cancelled first, then set isSending=false
    // To avoid the UI wrongly showing "Send complete" if it rebuilds before the state update
    for (int i = 0; i < deviceSendStatuses.length; i++) {
      if (deviceSendStatuses[i].state == DeviceSendState.pending ||
          deviceSendStatuses[i].state == DeviceSendState.connecting ||
          deviceSendStatuses[i].state == DeviceSendState.sending) {
        _updateDeviceStatus(i, DeviceSendState.cancelled,
            errorMessage: 'nearbySendCancelled'.tr);
      }
    }

    final session = activeSession.value;
    if (session != null) {
      await _locator.cancelFileTransfer(session.transferId);
    }
    _progressSub?.cancel();
    _progressSub = null;
    activeSession.value = null;
    isSending.value = false;
  }

  void clearSendResults() {
    deviceSendStatuses.clear();
    currentSendingDeviceIndex.value = -1;
    selectedDeviceIds.clear();
  }

  /// Whether there is a send result to show
  bool get hasSendResults => deviceSendStatuses.isNotEmpty && !isSending.value;

  /// Get the send result summary
  ({int total, int completed, int failed, int cancelled}) get sendResultsSummary {
    int completed = 0;
    int failed = 0;
    int cancelled = 0;
    for (final s in deviceSendStatuses) {
      if (s.state == DeviceSendState.completed) completed++;
      if (s.state == DeviceSendState.failed) failed++;
      if (s.state == DeviceSendState.cancelled) cancelled++;
    }
    return (total: deviceSendStatuses.length, completed: completed, failed: failed, cancelled: cancelled);
  }

  /// Get the transfer progress information of a single file
  ({double progress, FileTransferState? state}) getFileTransferInfo(PendingFile file) {
    final session = activeSession.value;
    if (session == null) return (progress: 0.0, state: null);

    if (!file.isDirectory) {
      return (
        progress: session.fileProgress[file.name] ?? 0.0,
        state: session.fileStates[file.name],
      );
    }

    final prefix = '${file.name}${Platform.pathSeparator}';
    final matchingKeys = session.fileProgress.keys
        .where((k) => k.startsWith(prefix) || k == file.name)
        .toList();

    if (matchingKeys.isEmpty) return (progress: 0.0, state: null);

    double totalProgress = 0.0;
    bool anyTransferring = false;
    bool anyFailed = false;
    bool allCompleted = true;
    for (final key in matchingKeys) {
      totalProgress += session.fileProgress[key] ?? 0.0;
      final s = session.fileStates[key];
      if (s == FileTransferState.transferring) anyTransferring = true;
      if (s == FileTransferState.failed) anyFailed = true;
      if (s != FileTransferState.completed) allCompleted = false;
    }

    final avgProgress = totalProgress / matchingKeys.length;
    final FileTransferState state;
    if (anyFailed) {
      state = FileTransferState.failed;
    } else if (allCompleted) {
      state = FileTransferState.completed;
    } else if (anyTransferring) {
      state = FileTransferState.transferring;
    } else {
      state = FileTransferState.pending;
    }
    return (progress: avgProgress, state: state);
  }

  // =========================================================================
  // Receive session management
  // =========================================================================

  // The sessions themselves are tracked by the app-lifetime [NearbyReceiveTracker] (fed by `BootController`),
  // so they keep being recorded while this window is closed. Finished sessions are not removed automatically;
  // the user removes them manually with the close button.

  /// Remove a finished receive session immediately
  void dismissReceiveSession(String sessionId) {
    _receiveTracker.dismiss(sessionId);
  }

  /// Cancel a receive session in progress
  Future<void> cancelReceiveSession(String sessionId) async {
    await _receiveTracker.cancel(sessionId);
  }

  /// Open the directory containing the received files
  Future<void> openReceiveSessionDir(String sessionId) async {
    await openSaveDirInExplorer();
  }

  // =========================================================================
  // History
  // =========================================================================

  List<TransferHistoryRecord> getTransferHistory() {
    return _locator.getTransferHistory();
  }

  Future<void> clearTransferHistory() async {
    await _locator.clearTransferHistory();
    historyVersion.value++;
  }

  Future<void> clearTransferHistoryByDirection(TransferDirection direction) async {
    final allHistory = _locator.getTransferHistory();
    final toDelete = allHistory.where((r) => r.direction == direction).toList();
    for (final record in toDelete) {
      await _locator.deleteTransferHistory(record.id);
    }
    historyVersion.value++;
  }

  // =========================================================================
  // Open in the file manager
  // =========================================================================

  Future<void> openSaveDirInExplorer() async {
    final dir = Directory(_currentSaveDir);
    if (!await dir.exists()) return;
    try {
      if (Platform.isMacOS) {
        await Process.run('open', [_currentSaveDir]);
      } else if (Platform.isWindows) {
        await Process.run('explorer', [_currentSaveDir]);
      } else {
        await Process.run('xdg-open', [_currentSaveDir]);
      }
    } catch (_) {}
  }

  Future<void> revealInExplorer(String path) async {
    final isDir = await FileSystemEntity.isDirectory(path);
    final exists = isDir
        ? await Directory(path).exists()
        : await File(path).exists();
    if (!exists) {
      NotificationService.instance.warning(
        'nearbyHistory'.tr,
        'nearbyHistoryFileNotExist'.tr,
      );
      return;
    }
    try {
      if (Platform.isMacOS) {
        if (isDir) {
          await Process.run('open', [path]);
        } else {
          await Process.run('open', ['-R', path]);
        }
      } else if (Platform.isWindows) {
        if (isDir) {
          await Process.run('explorer', [path]);
        } else {
          await Process.run('explorer', ['/select,', path]);
        }
      } else {
        final parent = isDir ? path : p.dirname(path);
        await Process.run('xdg-open', [parent]);
      }
    } catch (_) {}
  }
}
