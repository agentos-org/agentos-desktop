import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

/// Favorite device (formerly "manually added device")
class FavoriteDevice {
  final String ip;
  final String name;
  final String deviceName;
  final String deviceId;
  final int port;
  final String? avatarUrl;
  final String? alias;
  final DateTime addedAt;

  const FavoriteDevice({
    required this.ip,
    required this.name,
    required this.deviceName,
    required this.deviceId,
    required this.port,
    this.avatarUrl,
    this.alias,
    required this.addedAt,
  });

  Map<String, dynamic> toJson() => {
    'ip': ip,
    'name': name,
    'deviceName': deviceName,
    'deviceId': deviceId,
    'port': port,
    if (avatarUrl != null) 'avatarUrl': avatarUrl,
    if (alias != null && alias!.isNotEmpty) 'alias': alias,
    'addedAt': addedAt.toIso8601String(),
  };

  factory FavoriteDevice.fromJson(Map<String, dynamic> json) => FavoriteDevice(
    ip: json['ip'] as String? ?? '',
    name: json['name'] as String? ?? '',
    deviceName: json['deviceName'] as String? ?? '',
    deviceId: json['deviceId'] as String? ?? '',
    port: json['port'] as int? ?? 53417,
    avatarUrl: json['avatarUrl'] as String?,
    alias: json['alias'] as String?,
    addedAt: DateTime.tryParse(json['addedAt'] as String? ?? '') ?? DateTime.now(),
  );

  /// Display name: alias first, then name, and finally IP
  String get displayLabel => (alias != null && alias!.isNotEmpty)
      ? alias!
      : (name.isNotEmpty ? name : ip);

  FavoriteDevice copyWith({
    String? ip,
    String? name,
    String? deviceName,
    String? deviceId,
    int? port,
    String? avatarUrl,
    String? alias,
    DateTime? addedAt,
  }) {
    return FavoriteDevice(
      ip: ip ?? this.ip,
      name: name ?? this.name,
      deviceName: deviceName ?? this.deviceName,
      deviceId: deviceId ?? this.deviceId,
      port: port ?? this.port,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      alias: alias ?? this.alias,
      addedAt: addedAt ?? this.addedAt,
    );
  }
}

/// Device found by scanning
class ScanResult {
  final String username;
  final String deviceName;
  final String deviceId;
  final String host;
  final int port;
  final String? avatarUrl;

  const ScanResult({
    required this.username,
    required this.deviceName,
    required this.deviceId,
    required this.host,
    required this.port,
    this.avatarUrl,
  });

  String get peerAvatarUrl => 'https://$host:$port/api/localsend/v2/avatar';

  String get displayName => username.isNotEmpty ? username : host;
}

/// File pending to send
class PendingFile {
  final String path;
  final String name;
  final int size;
  final bool isDirectory;

  const PendingFile({
    required this.path,
    required this.name,
    required this.size,
    required this.isDirectory,
  });
}

/// Multi-device sequential send - send state of a single device
enum DeviceSendState { pending, connecting, sending, completed, failed, cancelled, skipped }

/// Multi-device sequential send - send result tracking of a single device
class DeviceSendStatus {
  final ScanResult device;
  final DeviceSendState state;
  final double progress;
  final String? errorMessage;

  const DeviceSendStatus({
    required this.device,
    this.state = DeviceSendState.pending,
    this.progress = 0.0,
    this.errorMessage,
  });

  DeviceSendStatus copyWith({
    DeviceSendState? state,
    double? progress,
    String? errorMessage,
  }) {
    return DeviceSendStatus(
      device: device,
      state: state ?? this.state,
      progress: progress ?? this.progress,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// Receive session state
enum ReceiveSessionState { receiving, completed, failed, cancelled }

/// Active receive session - tracks a transfer from one sender
class ActiveReceiveSession {
  final String sessionId;
  final String senderAlias;
  final String senderDeviceId;
  final String senderHost;
  final String? senderAvatarUrl;
  final List<ReceiveFileEntry> files;
  final int totalSize;
  final DateTime startTime;
  ReceiveSessionState state;
  double progress;
  String? errorMessage;

  /// Progress of each file (0.0~1.0), key = fileId
  final Map<String, double> fileProgress;

  /// State of each file, key = fileId
  final Map<String, ReceiveFileState> fileStates;

  ActiveReceiveSession({
    required this.sessionId,
    required this.senderAlias,
    required this.senderDeviceId,
    required this.senderHost,
    this.senderAvatarUrl,
    required this.files,
    required this.totalSize,
    DateTime? startTime,
    this.state = ReceiveSessionState.receiving,
    this.progress = 0.0,
    this.errorMessage,
    Map<String, double>? fileProgress,
    Map<String, ReceiveFileState>? fileStates,
  })  : startTime = startTime ?? DateTime.now(),
        fileProgress = fileProgress ?? {},
        fileStates = fileStates ?? {};

  /// Number of completed files
  int get completedFileCount =>
      fileStates.values.where((s) => s == ReceiveFileState.completed).length;

  /// Whether all files have finished (completed/failed)
  bool get isTerminal =>
      state == ReceiveSessionState.completed ||
      state == ReceiveSessionState.failed ||
      state == ReceiveSessionState.cancelled;
}

/// Received file entry
class ReceiveFileEntry {
  final String fileId;
  final String fileName;
  final int size;

  const ReceiveFileEntry({
    required this.fileId,
    required this.fileName,
    required this.size,
  });
}

/// Received file state
enum ReceiveFileState { pending, transferring, completed, failed }

/// Widget that loads the avatar of a nearby device over a P2P HTTPS connection.
class PeerAvatarImage extends StatefulWidget {
  final String peerAvatarUrl;
  final double size;
  final Widget fallback;

  const PeerAvatarImage({
    super.key,
    required this.peerAvatarUrl,
    required this.size,
    required this.fallback,
  });

  /// Clear the negative cache of the given URL so it is requested again on the next load
  static void clearCacheForUrl(String url) {
    _PeerAvatarImageState._noAvatarUrls.remove(url);
  }

  /// Clear all caches (positive + negative), used to force a refresh
  static void clearAllCache() {
    _PeerAvatarImageState._avatarCache.clear();
    _PeerAvatarImageState._noAvatarUrls.clear();
  }

  @override
  State<PeerAvatarImage> createState() => _PeerAvatarImageState();
}

class _PeerAvatarImageState extends State<PeerAvatarImage> {
  static final Logger _logger = Logger('PeerAvatarImage');

  static const _cacheMaxAge = Duration(minutes: 2);
  static final Map<String, ({Uint8List data, DateTime time})> _avatarCache = {};
  static final Map<String, DateTime> _noAvatarUrls = {};

  Uint8List? _imageBytes;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadAvatar();
  }

  @override
  void didUpdateWidget(PeerAvatarImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.peerAvatarUrl != widget.peerAvatarUrl) {
      _loadAvatar();
    }
  }

  Future<void> _loadAvatar() async {
    final url = widget.peerAvatarUrl;
    final now = DateTime.now();

    final cached = _avatarCache[url];
    if (cached != null && now.difference(cached.time) < _cacheMaxAge) {
      if (mounted) setState(() { _imageBytes = cached.data; _loading = false; _failed = false; });
      return;
    }

    final noAvatarTime = _noAvatarUrls[url];
    if (noAvatarTime != null && now.difference(noAvatarTime) < _cacheMaxAge) {
      if (mounted) setState(() { _loading = false; _failed = true; });
      return;
    }

    setState(() { _loading = true; _failed = false; });

    _logger.fine('Loading P2P avatar: $url');
    try {
      final client = HttpClient();
      client.badCertificateCallback = (_, __, ___) => true;
      client.connectionTimeout = const Duration(seconds: 5);
      try {
        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        if (response.statusCode != 200) {
          _noAvatarUrls[url] = now;
          if (mounted) setState(() { _loading = false; _failed = true; });
          return;
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          bytes.addAll(chunk);
        }
        if (bytes.length < 100) {
          _noAvatarUrls[url] = now;
          if (mounted) setState(() { _loading = false; _failed = true; });
          return;
        }
        final data = Uint8List.fromList(bytes);
        _avatarCache[url] = (data: data, time: now);
        _noAvatarUrls.remove(url);
        if (mounted) setState(() { _imageBytes = data; _loading = false; _failed = false; });
      } finally {
        client.close();
      }
    } catch (e) {
      _logger.fine('P2P avatar loading error: $e');
      _noAvatarUrls[url] = now;
      if (mounted) setState(() { _loading = false; _failed = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return SizedBox(width: widget.size, height: widget.size);
    if (_failed || _imageBytes == null) return widget.fallback;
    return Image.memory(
      _imageBytes!,
      width: widget.size,
      height: widget.size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => widget.fallback,
    );
  }
}
