import 'dart:async';

import 'package:agentos_api/agentos_api.dart';
import 'package:agentos_desktop/services/authkit/authkit_callback_dispatcher.dart';
import 'package:agentos_desktop/services/authkit/authkit_models.dart';
import 'package:agentos_desktop/services/authkit/authkit_remote.dart';
import 'package:agentos_desktop/services/authkit/authkit_authorization_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String _launchUri = 'agentos://oauth2/authorize?request_id=ar_83d94c';

void main() {
  late _FakeRemote remote;
  late _FakePresenter presenter;
  late List<Uri> dispatchedCallbacks;

  /// Reconfigure the singleton for each test case, to avoid state leaking between cases.
  void configure() {
    dispatchedCallbacks = <Uri>[];
    AuthKitAuthorizationService.instance.configure(
      remote: remote,
      presenter: presenter,
      callbackDispatcher: AuthKitCallbackDispatcher(
        client: MockClient((request) async {
          dispatchedCallbacks.add(request.url);
          return http.Response('', 200);
        }),
      ),
    );
  }

  setUp(() {
    remote = _FakeRemote();
    presenter = _FakePresenter();
  });

  AuthKitDelivery delivery() => const AuthKitDelivery(
        launchUri: _launchUri,
        requestId: 'ar_83d94c',
      );

  group('前置检查', () {
    test('未登录时不拉取授权请求，也不展示授权页', () async {
      presenter.loggedIn = false;
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());

      expect(handle.presentation.status, AuthKitPresentationStatus.failed);
      expect(
        handle.presentation.errorCode,
        AuthKitErrorCodes.desktopNotLoggedIn,
      );
      expect(remote.fetchCount, 0);
      expect(presenter.confirmCount, 0);
    });

    test('拉取失败时透传错误码并提示用户', () async {
      remote.fetchError = const AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
      );
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());

      expect(
        handle.presentation.errorCode,
        AuthKitErrorCodes.serverUnavailable,
      );
      expect(presenter.notifiedErrors, [
        AuthKitErrorCodes.serverUnavailable,
      ]);
      expect(presenter.confirmCount, 0);
    });

    test('授权请求已过期时不展示授权页', () async {
      remote.details = _details(
        expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());

      expect(
        handle.presentation.errorCode,
        AuthKitErrorCodes.authorizationExpired,
      );
      expect(presenter.confirmCount, 0);
    });
  });

  group('用户决定', () {
    test('展示成功即返回 opened，不等待用户操作', () async {
      presenter.blockConfirm = true;
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());

      expect(handle.presentation.status, AuthKitPresentationStatus.opened);
      expect(presenter.confirmCount, 1);
      expect(remote.submitCount, 0);

      presenter.releaseConfirm(AuthKitDecision.approved);
      await handle.decision;
    });

    test('同意后提交 approved=true 并打开 Server 给的 callback', () async {
      presenter.decision = AuthKitDecision.approved;
      remote.callbackUrl =
          'https://third-party.example/auth/agentos/callback?code=ac_1&state=st_1';
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());
      final result = await handle.decision;

      expect(result?.status, AuthKitPresentationStatus.submitted);
      expect(remote.lastApproved, isTrue);
      expect(dispatchedCallbacks.single.toString(), remote.callbackUrl);
      expect(presenter.activatedBundleIds, ['com.demo.app']);
    });

    test('拒绝后仍提交决定，让第三方拿到 access_denied', () async {
      presenter.decision = AuthKitDecision.denied;
      remote.callbackUrl =
          'https://third-party.example/auth/agentos/callback?error=access_denied&state=st_1';
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());
      final result = await handle.decision;

      expect(result?.status, AuthKitPresentationStatus.denied);
      expect(remote.lastApproved, isFalse);
      expect(dispatchedCallbacks, hasLength(1));
      // Do not bring the third-party app back to the foreground on rejection
      expect(presenter.activatedBundleIds, isEmpty);
    });

    test('弹窗被关闭且未选择时不向 Server 提交', () async {
      presenter.decision = AuthKitDecision.dismissed;
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());
      final result = await handle.decision;

      expect(result?.status, AuthKitPresentationStatus.failed);
      expect(remote.submitCount, 0);
      expect(dispatchedCallbacks, isEmpty);
    });

    test('Server 未返回 callback 时不发出站请求，也不阻塞结果', () async {
      presenter.decision = AuthKitDecision.approved;
      remote.callbackUrl = null;
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());
      final result = await handle.decision;

      expect(result?.status, AuthKitPresentationStatus.submitted);
      expect(dispatchedCallbacks, isEmpty);
    });

    test('提交失败时返回错误码而不是假装成功', () async {
      presenter.decision = AuthKitDecision.approved;
      remote.submitError = const AuthKitException(
        AuthKitErrorCodes.authorizationExpired,
      );
      configure();

      final handle =
          await AuthKitAuthorizationService.instance.handleDelivery(delivery());
      final result = await handle.decision;

      expect(result?.status, AuthKitPresentationStatus.failed);
      expect(
        result?.errorCode,
        AuthKitErrorCodes.authorizationExpired,
      );
      expect(dispatchedCallbacks, isEmpty);
    });
  });

  group('深链入口', () {
    test('非法 launchUri 直接忽略，不触碰远端与 UI', () async {
      configure();

      await AuthKitAuthorizationService.instance
          .handleLaunchUri('https://evil.example/authorize?request_id=ar_1');

      expect(remote.fetchCount, 0);
      expect(presenter.confirmCount, 0);
    });

    test('合法 launchUri 走完整流程', () async {
      presenter.decision = AuthKitDecision.approved;
      remote.callbackUrl = 'https://third-party.example/cb?code=c&state=s';
      configure();

      await AuthKitAuthorizationService.instance.handleLaunchUri(_launchUri);

      expect(remote.lastRequestId, 'ar_83d94c');
      expect(dispatchedCallbacks, hasLength(1));
    });
  });

  group('AuthKitRequestDetails.fromJson', () {
    test('把 expiresIn 折算成过期时刻', () {
      final details = AuthKitRequestDetails.fromJson('ar_1', {
        'clientId': 'c1',
        'appName': 'Demo',
        'scopes': ['openid'],
        'expiresIn': 180,
      });

      expect(details.isExpired, isFalse);
      expect(
        details.expiresAt!.difference(DateTime.now()).inSeconds,
        closeTo(180, 2),
      );
    });

    test('expiresIn 非正数时不猜测过期时刻', () {
      final details = AuthKitRequestDetails.fromJson('ar_1', {
        'clientId': 'c1',
        'appName': 'Demo',
        'expiresIn': 0,
      });

      // When there is no expiry field, do not guess; leave it to the Server's later validation as a fallback
      expect(details.expiresAt, isNull);
      expect(details.scopes, isEmpty);
    });

    test('接受 appIcon 与 appIconUrl 两种字段名', () {
      expect(
        AuthKitRequestDetails.fromJson('ar_1', {
          'appIcon': 'https://cdn.example/a.png',
        }).appIconUrl,
        'https://cdn.example/a.png',
      );
      expect(
        AuthKitRequestDetails.fromJson('ar_1', {
          'appIconUrl': 'https://cdn.example/b.png',
        }).appIconUrl,
        'https://cdn.example/b.png',
      );
    });
  });
}

AuthKitRequestDetails _details({DateTime? expiresAt}) {
  return AuthKitRequestDetails(
    requestId: 'ar_83d94c',
    clientId: 'mock-client',
    appName: 'Demo App',
    bundleId: 'com.demo.app',
    scopes: const ['openid', 'profile'],
    expiresAt: expiresAt ?? DateTime.now().add(const Duration(minutes: 3)),
  );
}

class _FakeRemote implements AuthKitRemote {
  AuthKitRequestDetails? details;
  AuthKitException? fetchError;
  AuthKitException? submitError;
  String? callbackUrl;

  int fetchCount = 0;
  int submitCount = 0;
  String? lastRequestId;
  bool? lastApproved;

  @override
  String get description => 'fake';

  @override
  Future<AuthKitRequestDetails> fetchRequest(String requestId) async {
    fetchCount++;
    lastRequestId = requestId;
    final error = fetchError;
    if (error != null) throw error;
    return details ?? _details();
  }

  @override
  Future<AuthKitSubmission> submitDecision({
    required String requestId,
    required bool approved,
  }) async {
    submitCount++;
    lastApproved = approved;
    final error = submitError;
    if (error != null) throw error;
    return AuthKitSubmission(callbackUrl: callbackUrl);
  }

  @override
  Future<List<AuthKitGrant>> listGrants() async => const [];

  @override
  Future<void> revokeGrant(String thirdPartyClientId) async {}

  @override
  void dispose() {}
}

class _FakePresenter implements AuthKitPresenter {
  bool loggedIn = true;
  AuthKitDecision decision = AuthKitDecision.approved;
  bool blockConfirm = false;

  int confirmCount = 0;
  final List<String> notifiedErrors = <String>[];
  final List<String> activatedBundleIds = <String>[];

  Completer<AuthKitDecision>? _pendingConfirm;

  void releaseConfirm(AuthKitDecision result) {
    _pendingConfirm?.complete(result);
  }

  @override
  Future<void> bringToForeground() async {}

  @override
  Future<bool> ensureLoggedIn() async => loggedIn;

  @override
  Future<AuthKitDecision> confirm(
    AuthKitRequestDetails details,
  ) {
    confirmCount++;
    if (!blockConfirm) return Future.value(decision);
    final completer = Completer<AuthKitDecision>();
    _pendingConfirm = completer;
    return completer.future;
  }

  @override
  void notifyFailure(String errorCode) => notifiedErrors.add(errorCode);

  @override
  Future<void> activateApp(String bundleId) async {
    activatedBundleIds.add(bundleId);
  }
}
