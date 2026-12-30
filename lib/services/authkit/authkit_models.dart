/// Authorization request details returned by AgentOS Server.
///
/// All information shown to the user comes from here - the app name, icon
/// or permission description self-reported by the third-party Client / SDK is not used (see migration plan section 8).
class AuthKitRequestDetails {
  const AuthKitRequestDetails({
    required this.requestId,
    required this.clientId,
    required this.appName,
    required this.scopes,
    this.appDescription,
    this.appIconUrl,
    this.bundleId,
    this.expiresAt,
    this.scopeDescriptions = const {},
  });

  factory AuthKitRequestDetails.fromJson(
    String requestId,
    Map<String, dynamic> json,
  ) {
    final parsedScopes = _parseScopes(json['scopes']);
    final descriptions = _parseScopeDescriptions(
      json,
      scopes: parsedScopes,
    );

    return AuthKitRequestDetails(
      requestId: (json['requestId'] as String?)?.trim().isNotEmpty == true
          ? json['requestId'] as String
          : requestId,
      clientId: (json['clientId'] as String?) ?? '',
      appName: (json['appName'] as String?) ?? (json['name'] as String?) ?? '',
      appDescription:
          (json['appDescription'] as String?) ?? (json['description'] as String?),
      appIconUrl:
          (json['appIconUrl'] as String?) ?? (json['appIcon'] as String?),
      bundleId: json['bundleId'] as String?,
      scopes: parsedScopes,
      scopeDescriptions: descriptions,
      expiresAt: _parseExpiry(json),
    );
  }

  /// Authorization request identifier, an opaque value to this machine.
  final String requestId;

  /// OAuth2 `client_id` - the real authorization subject.
  final String clientId;

  /// App name registered on the Server.
  final String appName;

  /// App description registered on the Server (optional).
  final String? appDescription;

  /// App icon registered on the Server, a **remote URL** (may fail to load and needs degrading).
  final String? appIconUrl;

  /// App identifier, used only for local recognition (such as bringing the App back to the foreground after authorization), not the authorization subject.
  final String? bundleId;

  /// List of requested scopes.
  final List<String> scopes;

  /// Human-readable description of scopes returned by the Server; takes precedence over the local mapping.
  final Map<String, String> scopeDescriptions;

  /// Expiry time of the authorization request (the guide section 12 example is 3 minutes).
  final DateTime? expiresAt;

  bool get isExpired {
    final deadline = expiresAt;
    return deadline != null && DateTime.now().isAfter(deadline);
  }

  static List<String> _parseScopes(dynamic rawScopes) {
    if (rawScopes is! List) return const <String>[];

    final scopes = <String>[];
    for (final entry in rawScopes) {
      if (entry is String && entry.trim().isNotEmpty) {
        scopes.add(entry.trim());
        continue;
      }
      if (entry is Map) {
        final scope = (entry['scope'] as String?) ?? (entry['name'] as String?);
        if (scope != null && scope.trim().isNotEmpty) {
          scopes.add(scope.trim());
        }
      }
    }
    return scopes;
  }

  static Map<String, String> _parseScopeDescriptions(
    Map<String, dynamic> json, {
    required List<String> scopes,
  }) {
    final descriptions = <String, String>{};

    final rawDescriptions = json['scopeDescriptions'] ?? json['scopeDisplay'];
    if (rawDescriptions is Map) {
      for (final entry in rawDescriptions.entries) {
        final key = '${entry.key}'.trim();
        final value = '${entry.value}'.trim();
        if (key.isNotEmpty && value.isNotEmpty) {
          descriptions[key] = value;
        }
      }
    }

    final rawScopes = json['scopes'];
    if (rawScopes is List) {
      for (final entry in rawScopes) {
        if (entry is! Map) continue;
        final scope = (entry['scope'] as String?) ?? (entry['name'] as String?);
        final description = (entry['description'] as String?) ??
            (entry['displayName'] as String?) ??
            (entry['label'] as String?);
        if (scope != null &&
            scope.trim().isNotEmpty &&
            description != null &&
            description.trim().isNotEmpty) {
          descriptions[scope.trim()] = description.trim();
        }
      }
    }

    return descriptions;
  }

  static DateTime? _parseExpiry(Map<String, dynamic> json) {
    final expiresAt = json['expiresAt'];
    if (expiresAt is String && expiresAt.trim().isNotEmpty) {
      return DateTime.tryParse(expiresAt)?.toLocal();
    }
    final expiresIn = json['expiresIn'];
    final seconds = expiresIn is int ? expiresIn : int.tryParse('$expiresIn');
    if (seconds != null && seconds > 0) {
      return DateTime.now().add(Duration(seconds: seconds));
    }
    return null;
  }
}

/// The Server's response after submitting the authorization decision.
class AuthKitSubmission {
  const AuthKitSubmission({this.callbackUrl});

  factory AuthKitSubmission.fromJson(Map<String, dynamic> json) {
    final url = (json['callbackUrl'] as String?) ??
        (json['redirectUri'] as String?) ??
        (json['callbackUri'] as String?);
    return AuthKitSubmission(
      callbackUrl: url != null && url.trim().isNotEmpty ? url.trim() : null,
    );
  }

  /// Callback address returned by the Server (already containing `code`+`state` or `error`+`state`).
  ///
  /// Outbound requests must **only** use the value here; the `redirect_uri` specified by the Client / SDK is not accepted,
  /// otherwise it amounts to opening up SSRF and code leakage holes to the caller.
  final String? callbackUrl;
}

/// Attributable failure in the authorization flow; `code` is taken from `AuthKitErrorCodes`.
class AuthKitException implements Exception {
  const AuthKitException(this.code, [this.message]);

  final String code;
  final String? message;

  @override
  String toString() =>
      'AuthKitException($code${message != null ? ': $message' : ''})';
}

/// The user's choice on the authorization page.
enum AuthKitDecision {
  approved,
  denied,

  /// The popup was closed without a choice (treated as unhandled, not submitted to the Server).
  dismissed,
}

/// Third-party app authorized on the Server side (S7 `app-grants` list item).
class AuthKitGrant {
  const AuthKitGrant({
    required this.clientId,
    required this.appName,
    this.bundleId,
    this.appIconUrl,
    this.grantedAt,
  });

  factory AuthKitGrant.fromJson(Map<String, dynamic> json) {
    final clientId = (json['clientId'] as String?) ??
        (json['thirdPartyClientId'] as String?) ??
        '';
    final grantedAtRaw = (json['grantedAt'] as String?) ??
        (json['authorizedAt'] as String?) ??
        (json['createdAt'] as String?);

    return AuthKitGrant(
      clientId: clientId,
      appName: (json['appName'] as String?) ?? (json['name'] as String?) ?? '',
      bundleId: json['bundleId'] as String?,
      appIconUrl:
          (json['appIconUrl'] as String?) ?? (json['appIcon'] as String?),
      grantedAt: grantedAtRaw != null && grantedAtRaw.trim().isNotEmpty
          ? DateTime.tryParse(grantedAtRaw)?.toLocal()
          : null,
    );
  }

  /// OAuth2 `client_id`, used when revoking the authorization.
  final String clientId;

  final String appName;
  final String? bundleId;
  final String? appIconUrl;
  final DateTime? grantedAt;

  String get displayName =>
      appName.trim().isNotEmpty ? appName.trim() : clientId;
}
