import 'dart:async';

import 'package:agentos_api/agentos_api.dart';

import '../../shared/logging/app_logger.dart';
import 'authkit_callback_dispatcher.dart';
import 'authkit_models.dart';
import 'authkit_remote.dart';

/// Orchestration entry point of the new AuthKit flow on the Desktop side.
///
/// Both entry points share the same processing chain:
/// - SDK delivery: gateway `/authkit/open` -> [AuthKitBridge] -> [handleDelivery]
/// - deep link: `agentos://oauth2/authorize?request_id=...` -> [handleLaunchUri]
///
/// Processing chain: validate launchUri -> confirm logged in -> fetch request details from the authority -> show the authorization page ->
/// submit the user's decision -> open the callback returned by the Server.
///
/// This class holds no OAuth credentials and does not return credentials to the caller.
class AuthKitAuthorizationService {
  AuthKitAuthorizationService._();

  static final AuthKitAuthorizationService instance = AuthKitAuthorizationService._();

  static final _logger = AppLogger.getLogger('AuthKitAuthorizationService');

  AuthKitRemote? _remote;
  AuthKitPresenter? _presenter;
  AuthKitCallbackDispatcher _callbackDispatcher =
      AuthKitCallbackDispatcher();

  /// Description of the remote implementation currently in effect, for logs/settings page display.
  String get remoteDescription => _remote?.description ?? 'unconfigured';

  bool get isConfigured => _remote != null && _presenter != null;

  /// Configured by BootController once the UI is ready.
  void configure({
    required AuthKitRemote remote,
    required AuthKitPresenter presenter,
    AuthKitCallbackDispatcher? callbackDispatcher,
  }) {
    _remote?.dispose();
    _remote = remote;
    _presenter = presenter;
    if (callbackDispatcher != null) {
      _callbackDispatcher.dispose();
      _callbackDispatcher = callbackDispatcher;
    }
    _logger.info('AuthKitAuthorizationService configured remote=${remote.description}');
  }

  /// Query the third-party apps that the current user has authorized on the Server side (S7).
  Future<List<AuthKitGrant>> listAuthorizedApps() async {
    final remote = _remote;
    if (remote == null) return const [];
    return remote.listGrants();
  }

  /// Revoke the authorization of the given third-party OAuth client (S7).
  Future<void> revokeAuthorizedApp(String thirdPartyClientId) async {
    final remote = _remote;
    if (remote == null) {
      throw const AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        'AuthKitAuthorizationService not configured',
      );
    }
    await remote.revokeGrant(thirdPartyClientId);
  }

  /// Deep link entry point. The authorization result is only reflected in the UI and the callback, with nothing returned to the caller.
  Future<void> handleLaunchUri(String rawLaunchUri) async {
    final parsed = AuthKitLaunchUri.tryParse(rawLaunchUri);
    if (parsed == null) {
      _logger.warning('Invalid authorization deep link, ignored');
      return;
    }
    final handle = await handleDelivery(
      AuthKitDelivery(
        launchUri: parsed.raw,
        requestId: parsed.requestId,
      ),
    );
    await handle.decision;
  }

  /// SDK delivery entry point, for use by [AuthKitBridge.registerHandler].
  ///
  /// The return value only describes "whether it has been shown"; the user's decision is given
  /// asynchronously through [AuthKitPresentationHandle.decision], and the caller may choose not to wait.
  Future<AuthKitPresentationHandle> handleDelivery(
    AuthKitDelivery delivery,
  ) async {
    final remote = _remote;
    final presenter = _presenter;
    if (remote == null || presenter == null) {
      _logger.warning('AuthKitAuthorizationService is not configured, cannot handle the authorization request');
      return AuthKitPresentationHandle(
        presentation: const AuthKitPresentation.failed(
          errorCode: AuthKitErrorCodes.desktopNotReady,
        ),
      );
    }

    await presenter.bringToForeground();

    if (!await presenter.ensureLoggedIn()) {
      _logger.info('Desktop is not logged in, authorization request aborted requestId=${delivery.requestId}');
      return AuthKitPresentationHandle(
        presentation: const AuthKitPresentation.failed(
          errorCode: AuthKitErrorCodes.desktopNotLoggedIn,
        ),
      );
    }

    AuthKitRequestDetails details;
    try {
      details = await remote.fetchRequest(delivery.requestId);
    } on AuthKitException catch (e) {
      _logger.warning('Failed to fetch authorization request: $e');
      presenter.notifyFailure(e.code);
      return AuthKitPresentationHandle(
        presentation: AuthKitPresentation.failed(
          errorCode: e.code,
          message: e.message,
        ),
      );
    } catch (e, s) {
      _logger.severe('Error while fetching authorization request: $e', e, s);
      presenter.notifyFailure(AuthKitErrorCodes.serverUnavailable);
      return AuthKitPresentationHandle(
        presentation: const AuthKitPresentation.failed(
          errorCode: AuthKitErrorCodes.serverUnavailable,
        ),
      );
    }

    if (details.isExpired) {
      _logger.info('Authorization request expired requestId=${delivery.requestId}');
      presenter.notifyFailure(AuthKitErrorCodes.authorizationExpired);
      return AuthKitPresentationHandle(
        presentation: const AuthKitPresentation.failed(
          errorCode: AuthKitErrorCodes.authorizationExpired,
        ),
      );
    }

    final decision = Completer<AuthKitPresentation>();
    unawaited(_runDecisionFlow(
      remote: remote,
      presenter: presenter,
      details: details,
      completer: decision,
    ));

    return AuthKitPresentationHandle.opened(
      decision: decision.future,
    );
  }

  Future<void> _runDecisionFlow({
    required AuthKitRemote remote,
    required AuthKitPresenter presenter,
    required AuthKitRequestDetails details,
    required Completer<AuthKitPresentation> completer,
  }) async {
    void complete(AuthKitPresentation result) {
      if (!completer.isCompleted) completer.complete(result);
    }

    try {
      final decision = await presenter.confirm(details);
      if (decision == AuthKitDecision.dismissed) {
        _logger.info('Authorization page closed without a choice, not submitting to the Server');
        complete(const AuthKitPresentation.failed(
          errorCode: AuthKitErrorCodes.timeout,
          message: 'Authorization dialog dismissed without a decision',
        ));
        return;
      }

      final approved = decision == AuthKitDecision.approved;
      final submission = await remote.submitDecision(
        requestId: details.requestId,
        approved: approved,
      );

      final callbackUrl = submission.callbackUrl;
      if (callbackUrl != null) {
        await _callbackDispatcher.dispatch(callbackUrl);
      } else {
        _logger.warning('Server did not return a callback address, skipping outbound delivery');
      }

      if (approved) {
        final bundleId = details.bundleId;
        if (bundleId != null && bundleId.isNotEmpty) {
          await presenter.activateApp(bundleId);
        }
      }

      complete(AuthKitPresentation(
        status: approved
            ? AuthKitPresentationStatus.submitted
            : AuthKitPresentationStatus.denied,
      ));
    } on AuthKitException catch (e) {
      _logger.warning('Failed to submit authorization decision: $e');
      presenter.notifyFailure(e.code);
      complete(AuthKitPresentation.failed(
        errorCode: e.code,
        message: e.message,
      ));
    } catch (e, s) {
      _logger.severe('Error in the authorization decision flow: $e', e, s);
      presenter.notifyFailure(AuthKitErrorCodes.deliveryFailed);
      complete(const AuthKitPresentation.failed(
        errorCode: AuthKitErrorCodes.deliveryFailed,
      ));
    }
  }

  void dispose() {
    _remote?.dispose();
    _remote = null;
    _presenter = null;
    _callbackDispatcher.dispose();
  }
}

/// UI capabilities required by the authorization flow, implemented by the Desktop UI layer.
///
/// The interface is extracted so that [AuthKitAuthorizationService] does not depend directly on Flutter widgets,
/// allowing the orchestration logic to be tested in a UI-less environment.
abstract class AuthKitPresenter {
  /// Bring the Desktop window to the foreground.
  Future<void> bringToForeground();

  /// Confirm that Desktop is logged in to an AgentOS account; guide the login when not logged in.
  ///
  /// Returning false means the user did not finish logging in, and the authorization flow should terminate.
  Future<bool> ensureLoggedIn();

  /// Show the authorization confirmation page and return the user's choice.
  Future<AuthKitDecision> confirm(
    AuthKitRequestDetails details,
  );

  /// Tell the user the failure reason.
  void notifyFailure(String errorCode);

  /// After authorization is granted, try to bring the initiating App back to the foreground.
  Future<void> activateApp(String bundleId);
}
