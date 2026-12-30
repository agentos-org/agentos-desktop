import 'package:agentos_desktop/services/notification/native_notification_channel.dart';
import 'package:agentos_desktop/services/notification/native_notification_models.dart';
import 'package:agentos_desktop/services/notification/native_notification_presenter.dart';
import 'package:agentos_desktop/services/notification/received_file_opener.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NativeNotificationEvent.fromMap', () {
    test('reads a Map payload (macOS)', () {
      final event = NativeNotificationEvent.fromMap(<String, Object?>{
        'type': 'action',
        'id': 'lp-decision-s1',
        'actionId': 'accept',
        'payload': <String, Object?>{'kind': 'live_prompt'},
      });
      expect(event, isNotNull);
      expect(event!.type, NativeNotificationEventType.action);
      expect(event.actionId, 'accept');
      expect(event.payloadKind, 'live_prompt');
    });

    test('reads a JSON string payload (Windows)', () {
      final event = NativeNotificationEvent.fromMap(<String, Object?>{
        'type': 'activated',
        'id': 'nk-1',
        'payloadJSON': '{"kind":"notifykit","source":"com.litevar.bretBrowser"}',
      });
      expect(event, isNotNull);
      expect(event!.type, NativeNotificationEventType.activated);
      expect(event.payloadKind, 'notifykit');
      expect(event.payload['source'], 'com.litevar.bretBrowser');
    });

    test('tolerates a malformed JSON payload', () {
      final event = NativeNotificationEvent.fromMap(<String, Object?>{
        'type': 'activated',
        'id': 'nk-2',
        'payloadJSON': '{not json',
      });
      expect(event, isNotNull);
      expect(event!.payload, isEmpty);
    });

    test('rejects unknown types and missing ids', () {
      expect(
        NativeNotificationEvent.fromMap(<String, Object?>{
          'type': 'explode',
          'id': 'x',
        }),
        isNull,
      );
      expect(
        NativeNotificationEvent.fromMap(<String, Object?>{'type': 'action'}),
        isNull,
      );
      expect(NativeNotificationEvent.fromMap('nope'), isNull);
    });
  });

  group('NativeNotificationRequest.toMap', () {
    const request = NativeNotificationRequest(
      id: 'lp-decision-s1',
      title: 'Alice wants to send photo.png',
      body: '2.4 MB',
      redactedTitle: 'AgentOS',
      redactedBody: 'New notification',
      subtitle: 'Nearby Transfer',
      groupId: 'nearby_transfer',
      kind: NativeNotificationKind.decision,
      iconPath: '/tmp/avatar.png',
      progress: 1.5,
      actions: <NativeNotificationAction>[
        NativeNotificationAction(id: 'accept', title: 'Accept', foreground: true),
        NativeNotificationAction(
          id: 'decline',
          title: 'Decline',
          destructive: true,
        ),
      ],
      payload: <String, Object?>{'kind': 'live_prompt'},
      ttl: Duration(seconds: 60),
    );

    test('keeps content by default', () {
      final map = request.toMap(redact: false);
      expect(map['title'], 'Alice wants to send photo.png');
      expect(map['body'], '2.4 MB');
      expect(map['subtitle'], 'Nearby Transfer');
      expect(map['iconPath'], '/tmp/avatar.png');
      expect(map['kind'], 'decision');
      expect(map['progress'], 1.0);
      expect(map['ttlMs'], 60000);
      expect((map['actions'] as List).length, 2);
    });

    test('redacts title, body, subtitle and avatar in privacy mode', () {
      final map = request.toMap(redact: true);
      expect(map['title'], 'AgentOS');
      expect(map['body'], 'New notification');
      expect(map.containsKey('subtitle'), isFalse);
      expect(map.containsKey('iconPath'), isFalse);
      // Actions and payload are still delivered so the buttons keep working.
      expect((map['actions'] as List).length, 2);
      expect(map['payload'], <String, Object?>{'kind': 'live_prompt'});
    });
  });

  group('ReceivedFileOpener.extractTopLevelName', () {
    test('returns the shared top-level folder', () {
      expect(
        ReceivedFileOpener.extractTopLevelName(<String>[
          'folder/a.txt',
          'folder/b.txt',
        ]),
        'folder',
      );
    });

    test('returns a single plain file name', () {
      expect(ReceivedFileOpener.extractTopLevelName(<String>['photo.png']),
          'photo.png');
    });

    test('returns null for unrelated top-level entries and empty input', () {
      expect(
        ReceivedFileOpener.extractTopLevelName(<String>['a.txt', 'b.txt']),
        isNull,
      );
      expect(ReceivedFileOpener.extractTopLevelName(<String>[]), isNull);
    });
  });

  group('NativePresentResult.inAppFallback', () {
    test('native delivery needs no in-app fallback', () {
      expect(NativePresentResult.delivered.inAppFallback, InAppFallback.none);
    });

    test('foreground suppression only needs the card (window already visible)',
        () {
      expect(
        NativePresentResult.suppressedForeground.inAppFallback,
        InAppFallback.cardOnly,
      );
    });

    test('policy suppression and delivery failures fall back to window + card',
        () {
      expect(
        NativePresentResult.suppressedByPolicy.inAppFallback,
        InAppFallback.windowAndCard,
      );
      expect(
        NativePresentResult.failed.inAppFallback,
        InAppFallback.windowAndCard,
      );
    });
  });

  group('NativeNotificationChannel.failureReason', () {
    test('extracts the reason after the failed: prefix', () {
      expect(
        NativeNotificationChannel.failureReason(
          'failed: authorization request error: UNErrorDomain code=1',
        ),
        'authorization request error: UNErrorDomain code=1',
      );
      expect(NativeNotificationChannel.failureReason('failed:no space'),
          'no space');
    });

    test('handles a bare failed (Windows) and empty / unexpected results', () {
      expect(NativeNotificationChannel.failureReason('failed'),
          'unknown reason');
      expect(NativeNotificationChannel.failureReason(null),
          'no result from native bridge');
      expect(NativeNotificationChannel.failureReason('  '),
          'no result from native bridge');
      expect(NativeNotificationChannel.failureReason('weird'),
          'unexpected result "weird"');
    });
  });
}
