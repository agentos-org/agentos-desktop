import 'dart:async';

import 'package:agentos_api/agentos_api.dart'
    show FileTransferState, PeerDevice, TransferSession, TransferState;
import 'package:agentos_runtime/agentos_runtime.dart'
    show PendingTransferRequest;
import 'package:get/get.dart';
import 'package:logging/logging.dart';

import 'nearby_transfer_models.dart';

/// Snapshot of the currently discovered peers (used to resolve the sender display name / avatar).
typedef NearbyPeerSnapshot = List<PeerDevice> Function();

/// App-lifetime owner of the nearby transfer receive sessions.
///
/// The runtime event streams are broadcast streams without replay, so a receive that happens while the nearby transfer
/// window is closed (or minimized, which also unmounts it) would be lost if the sessions were only tracked by the
/// window-scoped `NearbyTransferController`. This tracker is fed for the whole app lifetime (by `BootController`), and
/// the controller / UI only read from it. When the window is opened later, the sidebar counters and the "Receive" page
/// therefore show everything received in the meantime.
///
/// Semantics (kept identical to the previous controller implementation):
/// - a request that needs confirmation is added only after the user accepts it;
/// - finished sessions are never removed automatically, the user dismisses them manually
///   (only the number of retained finished sessions is bounded, see [maxRetainedFinished]).
class NearbyReceiveTracker {
  NearbyReceiveTracker();

  static final NearbyReceiveTracker instance = NearbyReceiveTracker();

  static final Logger _logger = Logger('NearbyReceiveTracker');

  /// Upper bound of retained finished (completed / failed / cancelled) sessions.
  ///
  /// The user may never open the nearby transfer app, so the list must not grow without limit.
  static const int maxRetainedFinished = 50;

  /// Receive sessions, newest first.
  final sessions = <ActiveReceiveSession>[].obs;

  /// Number of sessions currently receiving (shown live on the sidebar "Receive" item).
  final receivingCount = 0.obs;

  /// Number of sessions that completed successfully (failed / cancelled are not counted).
  final completedCount = 0.obs;

  final Set<String> _trackedIds = <String>{};
  StreamSubscription<TransferSession>? _progressSub;
  NearbyPeerSnapshot _peers = () => const <PeerDevice>[];
  Future<bool> Function(String sessionId)? _cancelReceive;

  /// Connect the tracker to the runtime.
  ///
  /// Idempotent: a previous progress subscription is replaced, already tracked sessions are kept.
  void attach({
    required Stream<TransferSession>? progressStream,
    required NearbyPeerSnapshot peers,
    required Future<bool> Function(String sessionId) cancelReceive,
  }) {
    unawaited(_progressSub?.cancel());
    _peers = peers;
    _cancelReceive = cancelReceive;
    _progressSub = progressStream?.listen(
      _onProgress,
      onError: (Object error, StackTrace stackTrace) {
        _logger.warning('Receive progress stream error: $error');
      },
    );
  }

  /// Stop listening to the runtime. Already tracked sessions are kept.
  Future<void> detach() async {
    final sub = _progressSub;
    _progressSub = null;
    await sub?.cancel();
  }

  /// Start tracking an incoming transfer request.
  ///
  /// Must be called for every request event of the runtime, no matter whether the nearby transfer window is open.
  void track(PendingTransferRequest request) {
    // Avoid tracking the same request twice.
    if (!_trackedIds.add(request.sessionId)) return;

    final session = _buildSession(request);

    if (request.autoAccepted) {
      _insert(session);
      return;
    }

    // Requests that need confirmation: "receiving" starts only after the user agrees, and requests that are
    // rejected / time out must not leave behind a card that stays "receiving" forever.
    request.accepted.then((accepted) {
      if (accepted) {
        _insert(session);
      } else {
        _trackedIds.remove(request.sessionId);
      }
    }).catchError((Object error) {
      _trackedIds.remove(request.sessionId);
      _logger.warning('Failed to resolve transfer decision: $error');
    });
  }

  /// Remove a session immediately (used for the close button of finished cards).
  void dismiss(String sessionId) {
    sessions.removeWhere((s) => s.sessionId == sessionId);
    _trackedIds.remove(sessionId);
    _syncCounts();
  }

  /// Cancel a session in progress (initiated by the receiver).
  Future<void> cancel(String sessionId) async {
    final idx = sessions.indexWhere((s) => s.sessionId == sessionId);
    if (idx < 0) return;
    final session = sessions[idx];
    if (session.isTerminal) return;

    session.state = ReceiveSessionState.cancelled;
    sessions.refresh();
    _syncCounts();

    await _cancelReceive?.call(sessionId);
  }

  ActiveReceiveSession _buildSession(PendingTransferRequest request) {
    var displayName = request.senderAlias;
    String? avatarUrl;
    for (final peer in _peers()) {
      if (peer.deviceId == request.senderDeviceId) {
        displayName = peer.name.isNotEmpty ? peer.name : request.senderHost;
        if (peer.avatarUrl != null && peer.avatarUrl!.isNotEmpty) {
          avatarUrl =
              'https://${peer.host}:${peer.port}/api/localsend/v2/avatar';
        }
        break;
      }
    }
    if (displayName.isEmpty) displayName = request.senderHost;

    return ActiveReceiveSession(
      sessionId: request.sessionId,
      senderAlias: displayName,
      senderDeviceId: request.senderDeviceId,
      senderHost: request.senderHost,
      senderAvatarUrl: avatarUrl,
      files: request.files
          .map((f) => ReceiveFileEntry(
                fileId: f.fileId,
                fileName: f.fileName,
                size: f.size,
              ))
          .toList(),
      totalSize: request.files.fold(0, (sum, f) => sum + f.size),
      state: ReceiveSessionState.receiving,
    );
  }

  void _insert(ActiveReceiveSession session) {
    sessions.insert(0, session);
    _pruneFinished();
    _syncCounts();
  }

  /// Drop the oldest finished sessions beyond [maxRetainedFinished] (the list is newest first).
  void _pruneFinished() {
    var finished = sessions.where((s) => s.isTerminal).length;
    if (finished <= maxRetainedFinished) return;
    for (var i = sessions.length - 1;
        i >= 0 && finished > maxRetainedFinished;
        i--) {
      final s = sessions[i];
      if (!s.isTerminal) continue;
      sessions.removeAt(i);
      _trackedIds.remove(s.sessionId);
      finished--;
    }
  }

  void _onProgress(TransferSession transfer) {
    final idx = sessions.indexWhere((s) => s.sessionId == transfer.transferId);
    if (idx < 0) return;

    final session = sessions[idx];
    // A finished session (including one the user just cancelled on this device) is no longer rewritten by later events,
    // otherwise leftover progress events after the cancel would change it back to "receiving".
    if (session.isTerminal) return;
    session.progress = transfer.progress;

    // Sync the per-file state
    for (final entry in transfer.fileProgress.entries) {
      session.fileProgress[entry.key] = entry.value;
    }
    for (final entry in transfer.fileStates.entries) {
      session.fileStates[entry.key] = _mapFileState(entry.value);
    }

    // Sync the overall state
    switch (transfer.state) {
      case TransferState.completed:
        session.state = ReceiveSessionState.completed;
      case TransferState.failed:
        session.state = ReceiveSessionState.failed;
        session.errorMessage = transfer.errorMessage;
      case TransferState.cancelled:
        session.state = ReceiveSessionState.cancelled;
      default:
        session.state = ReceiveSessionState.receiving;
    }

    // Trigger the reactive update
    sessions.refresh();
    _syncCounts();
  }

  /// Recount the sessions that are "receiving" and "receive complete" (failed / cancelled are not counted).
  /// RxInt notifies only when the value changes.
  void _syncCounts() {
    var receiving = 0;
    var completed = 0;
    for (final s in sessions) {
      if (s.state == ReceiveSessionState.receiving) {
        receiving++;
      } else if (s.state == ReceiveSessionState.completed) {
        completed++;
      }
    }
    receivingCount.value = receiving;
    completedCount.value = completed;
  }

  static ReceiveFileState _mapFileState(FileTransferState state) {
    switch (state) {
      case FileTransferState.pending:
        return ReceiveFileState.pending;
      case FileTransferState.transferring:
        return ReceiveFileState.transferring;
      case FileTransferState.completed:
        return ReceiveFileState.completed;
      case FileTransferState.failed:
        return ReceiveFileState.failed;
    }
  }
}
