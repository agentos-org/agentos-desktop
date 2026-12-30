import 'dart:async';

import 'package:agentos_api/agentos_api.dart'
    show FileTransferState, PeerDevice, TransferFileInfo, TransferSession, TransferState;
import 'package:agentos_desktop/apps/nearby_transfer/nearby_receive_tracker.dart';
import 'package:agentos_desktop/apps/nearby_transfer/nearby_transfer_models.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    show PendingFileEntry, PendingTransferRequest;
// ignore: implementation_imports
import 'package:agentos_runtime/src/nearby/transfer_http_server.dart'
    show TransferDecision;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late NearbyReceiveTracker tracker;
  late StreamController<TransferSession> progress;
  late List<PeerDevice> peers;
  late List<String> cancelledSessions;

  setUp(() {
    tracker = NearbyReceiveTracker();
    progress = StreamController<TransferSession>.broadcast();
    peers = <PeerDevice>[];
    cancelledSessions = <String>[];
    tracker.attach(
      progressStream: progress.stream,
      peers: () => peers,
      cancelReceive: (id) async {
        cancelledSessions.add(id);
        return true;
      },
    );
  });

  tearDown(() async {
    await tracker.detach();
    await progress.close();
  });

  PendingTransferRequest request(
    String id, {
    bool autoAccepted = true,
    Completer<TransferDecision>? decision,
    String alias = 'Alice',
    String deviceId = 'device-a',
  }) {
    return PendingTransferRequest(
      sessionId: id,
      senderAlias: alias,
      senderDeviceId: deviceId,
      senderHost: '192.168.1.8',
      files: const [
        PendingFileEntry(fileId: 'f1', fileName: 'a.txt', size: 10),
        PendingFileEntry(fileId: 'f2', fileName: 'b.txt', size: 20),
      ],
      autoAccepted: autoAccepted,
      decisionCompleter: decision,
    );
  }

  TransferSession session(
    String id,
    TransferState state, {
    double progressValue = 0,
    String? error,
  }) {
    return TransferSession(
      transferId: id,
      state: state,
      progress: progressValue,
      targetDeviceId: 'device-a',
      bundleId: '',
      files: const <TransferFileInfo>[],
      errorMessage: error,
      fileProgress: {'f1': progressValue},
      fileStates: {
        'f1': state == TransferState.completed
            ? FileTransferState.completed
            : FileTransferState.transferring,
      },
    );
  }

  test('auto accepted transfer is recorded without any nearby transfer window and survives until read later', () async {
    // The transfer starts and finishes while nobody (no controller / no UI) is looking.
    tracker.track(request('s1'));
    progress.add(session('s1', TransferState.transferring, progressValue: 0.4));
    await pumpEventQueue();

    expect(tracker.receivingCount.value, 1);
    expect(tracker.completedCount.value, 0);

    progress.add(session('s1', TransferState.completed, progressValue: 1));
    await pumpEventQueue();

    // "Opening the window later": the state is still there.
    expect(tracker.sessions, hasLength(1));
    expect(tracker.sessions.first.state, ReceiveSessionState.completed);
    expect(tracker.sessions.first.progress, 1.0);
    expect(tracker.sessions.first.totalSize, 30);
    expect(tracker.receivingCount.value, 0);
    expect(tracker.completedCount.value, 1);
  });

  test('a transfer still in progress keeps updating after being tracked in the background', () async {
    tracker.track(request('s1'));
    await pumpEventQueue();

    progress.add(session('s1', TransferState.transferring, progressValue: 0.25));
    await pumpEventQueue();
    expect(tracker.sessions.first.progress, 0.25);
    expect(tracker.sessions.first.fileProgress['f1'], 0.25);
    expect(tracker.sessions.first.fileStates['f1'], ReceiveFileState.transferring);

    progress.add(session('s1', TransferState.transferring, progressValue: 0.75));
    await pumpEventQueue();
    expect(tracker.sessions.first.progress, 0.75);
    expect(tracker.receivingCount.value, 1);
  });

  test('failed and cancelled transfers are kept but not counted as received', () async {
    tracker.track(request('s1'));
    tracker.track(request('s2'));
    await pumpEventQueue();
    expect(tracker.receivingCount.value, 2);

    progress.add(session('s1', TransferState.failed, error: 'boom'));
    progress.add(session('s2', TransferState.cancelled));
    await pumpEventQueue();

    expect(tracker.sessions, hasLength(2));
    expect(
      tracker.sessions.firstWhere((s) => s.sessionId == 's1').errorMessage,
      'boom',
    );
    expect(tracker.receivingCount.value, 0);
    expect(tracker.completedCount.value, 0);
  });

  test('a finished session is not rewritten by late events', () async {
    tracker.track(request('s1'));
    await pumpEventQueue();

    progress.add(session('s1', TransferState.completed, progressValue: 1));
    progress.add(session('s1', TransferState.transferring, progressValue: 0.5));
    await pumpEventQueue();

    expect(tracker.sessions.first.state, ReceiveSessionState.completed);
    expect(tracker.sessions.first.progress, 1.0);
  });

  test('a confirm-required request is added only after it is accepted', () async {
    final decision = Completer<TransferDecision>();
    final req = request('s1', autoAccepted: false, decision: decision);

    tracker.track(req);
    await pumpEventQueue();
    expect(tracker.sessions, isEmpty);
    expect(tracker.receivingCount.value, 0);

    req.accept();
    await pumpEventQueue();
    expect(tracker.sessions, hasLength(1));
    expect(tracker.receivingCount.value, 1);
  });

  test('a declined confirm-required request never leaves a session behind', () async {
    final decision = Completer<TransferDecision>();
    final req = request('s1', autoAccepted: false, decision: decision);

    tracker.track(req);
    req.decline();
    await pumpEventQueue();

    expect(tracker.sessions, isEmpty);
    expect(tracker.receivingCount.value, 0);
    expect(tracker.completedCount.value, 0);
  });

  test('the same request is not tracked twice', () async {
    final req = request('s1');
    tracker.track(req);
    tracker.track(req);
    await pumpEventQueue();

    expect(tracker.sessions, hasLength(1));
  });

  test('newest session comes first', () async {
    tracker.track(request('s1'));
    tracker.track(request('s2'));
    await pumpEventQueue();

    expect(tracker.sessions.map((s) => s.sessionId), ['s2', 's1']);
  });

  test('dismiss removes the session and updates the counters', () async {
    tracker.track(request('s1'));
    await pumpEventQueue();
    progress.add(session('s1', TransferState.completed, progressValue: 1));
    await pumpEventQueue();
    expect(tracker.completedCount.value, 1);

    tracker.dismiss('s1');

    expect(tracker.sessions, isEmpty);
    expect(tracker.completedCount.value, 0);
  });

  test('cancel marks the session cancelled locally and asks the runtime to cancel it', () async {
    tracker.track(request('s1'));
    await pumpEventQueue();

    await tracker.cancel('s1');

    expect(tracker.sessions.first.state, ReceiveSessionState.cancelled);
    expect(tracker.receivingCount.value, 0);
    expect(cancelledSessions, ['s1']);

    // Cancelling a finished session is a no-op.
    await tracker.cancel('s1');
    expect(cancelledSessions, ['s1']);
  });

  test('sender display name and avatar are resolved from the discovered peers', () async {
    peers = [
      const PeerDevice(
        deviceId: 'device-a',
        name: 'Alice Phone',
        avatarUrl: 'avatar',
        deviceName: 'Pixel',
        deviceType: 'mobile',
        host: '10.0.0.5',
        port: 53417,
      ),
    ];

    tracker.track(request('s1'));
    await pumpEventQueue();

    expect(tracker.sessions.first.senderAlias, 'Alice Phone');
    expect(
      tracker.sessions.first.senderAvatarUrl,
      'https://10.0.0.5:53417/api/localsend/v2/avatar',
    );
  });

  test('falls back to the host when the sender has no usable name', () async {
    tracker.track(request('s1', alias: ''));
    await pumpEventQueue();

    expect(tracker.sessions.first.senderAlias, '192.168.1.8');
    expect(tracker.sessions.first.senderAvatarUrl, isNull);
  });

  test('retained finished sessions are bounded, running ones are never dropped', () async {
    tracker.track(request('running'));
    for (var i = 0; i < NearbyReceiveTracker.maxRetainedFinished + 5; i++) {
      tracker.track(request('done-$i'));
      await pumpEventQueue();
      progress.add(session('done-$i', TransferState.completed, progressValue: 1));
      await pumpEventQueue();
    }
    // Pruning happens on insert: one more insert enforces the cap with the latest states.
    tracker.track(request('last'));
    await pumpEventQueue();

    final finished = tracker.sessions.where((s) => s.isTerminal).length;
    expect(finished, lessThanOrEqualTo(NearbyReceiveTracker.maxRetainedFinished));
    expect(tracker.sessions.any((s) => s.sessionId == 'running'), isTrue);
    expect(tracker.sessions.any((s) => s.sessionId == 'last'), isTrue);
    // The oldest finished sessions are the ones that were dropped.
    expect(tracker.sessions.any((s) => s.sessionId == 'done-0'), isFalse);
    expect(
      tracker.sessions.any(
        (s) => s.sessionId == 'done-${NearbyReceiveTracker.maxRetainedFinished + 4}',
      ),
      isTrue,
    );
  });

  test('re-attaching keeps existing sessions and switches to the new progress stream', () async {
    tracker.track(request('s1'));
    await pumpEventQueue();

    final newProgress = StreamController<TransferSession>.broadcast();
    addTearDown(newProgress.close);
    tracker.attach(
      progressStream: newProgress.stream,
      peers: () => peers,
      cancelReceive: (_) async => true,
    );

    // Events from the old stream are ignored, the existing session is still there.
    progress.add(session('s1', TransferState.completed, progressValue: 1));
    await pumpEventQueue();
    expect(tracker.sessions.first.state, ReceiveSessionState.receiving);

    newProgress.add(session('s1', TransferState.completed, progressValue: 1));
    await pumpEventQueue();
    expect(tracker.sessions.first.state, ReceiveSessionState.completed);
  });
}
