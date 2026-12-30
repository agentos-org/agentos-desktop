import 'dart:async';

import 'package:logging/logging.dart';

import '../../shared/logging/app_logger.dart';

/// Holds the file paths pending to send from the system context menu, and manages the lifecycle of external send requests.
///
/// When a system extension (macOS Finder Sync / Windows context menu / Linux Nautilus extension)
/// passes in file paths through the `agentos://nearby-send?files=...` deep link,
/// [DeepLinkService] writes the path list into this service.
///
/// An external request has a clear lifecycle:
/// 1. create (enqueueFiles) - marked as an active external send request
/// 2. consume (consumeRequestFiles) - the user chose the target device and the files are taken
/// 3. cancel (cancelRequest) - the user leaves the panel or closes the window
class NearbySendService {
  NearbySendService._();

  static final NearbySendService instance = NearbySendService._();

  static final Logger _logger = AppLogger.getLogger('NearbySendService');

  final _filesController = StreamController<List<String>>.broadcast();
  final _requestStateController = StreamController<bool>.broadcast();

  List<String>? _pendingFiles;

  /// Stream of file paths pending to send received from system extensions (compatible with the old logic).
  Stream<List<String>> get onFilesReceived => _filesController.stream;

  /// External request state change stream: true = a new request, false = the request was consumed or cancelled.
  Stream<bool> get onRequestStateChanged => _requestStateController.stream;

  /// Whether there is currently an active external send request.
  bool get hasActiveRequest => _pendingFiles != null && _pendingFiles!.isNotEmpty;

  /// File paths currently queued (read-only, not consumed).
  List<String>? get pendingFiles => _pendingFiles;

  /// Enqueue the file path list (called by [DeepLinkService]).
  void enqueueFiles(List<String> paths) {
    if (paths.isEmpty) return;
    _logger.info('Queued ${paths.length} file(s) for nearby transfer');
    _pendingFiles = List.unmodifiable(paths);
    _filesController.add(_pendingFiles!);
    _requestStateController.add(true);
  }

  /// Consume the file paths of the current external request (called after the user chose the target device).
  List<String>? consumeRequestFiles() {
    final files = _pendingFiles;
    _pendingFiles = null;
    if (files != null) {
      _logger.info('External send request consumed, ${files.length} file(s)');
      _requestStateController.add(false);
    }
    return files;
  }

  /// Cancel the current external request (called when the user leaves the panel, switches panels or closes the window).
  void cancelRequest() {
    if (_pendingFiles == null) return;
    _logger.info('External send request cancelled');
    _pendingFiles = null;
    _requestStateController.add(false);
  }

  /// Compatible with the old logic: consume the currently queued file paths (cleared after the UI layer calls it).
  @Deprecated('Use consumeRequestFiles() instead')
  List<String>? consumePendingFiles() {
    return consumeRequestFiles();
  }
}
