import 'dart:async';
import 'dart:convert';

import 'package:agentos_api/agentos_api.dart';

import 'app_open_tool_http_session.dart';
import 'app_open_tool_models.dart';
import 'app_open_tool_store.dart';

class AppOpenToolView {
  const AppOpenToolView({required this.record, required this.online});
  final AppOpenToolRecord record;
  final bool online;
}

class AppOpenToolConnection {
  AppOpenToolConnection({
    required this.declaration,
    required this.session,
    required this.schema,
    required this.appKitSubscription,
    required this.appKitBinding,
  });
  final AppOpenToolDeclaration declaration;
  final AppOpenToolHttpSession session;
  final AppKitSubscription appKitSubscription;
  final AppKitOpenToolBinding appKitBinding;
  Map<String, dynamic> schema;
}

/// Owns local registrations and the persisted, user-controlled function grants.
class AppOpenToolManager implements AppOpenToolProvider, AppOpenToolRegistrar {
  AppOpenToolManager({
    required this.store,
    this.healthInterval = const Duration(seconds: 5),
  });
  final Duration healthInterval;
  static const maxRegisteredApps = 128;
  static final AppOpenToolManager instance = AppOpenToolManager(
    store: HiveAppOpenToolStore(),
  );

  final AppOpenToolStore store;
  final Map<String, AppOpenToolRecord> _records = {};
  final Map<String, AppOpenToolConnection> _connections = {};
  final _changes = StreamController<void>.broadcast(sync: true);
  Future<void> _mutation = Future.value();
  final _registering =
      <
        String,
        ({AppKitSubscription subscription, AppOpenToolHttpSession session})
      >{};
  AppKitService? _appKitService;
  StreamSubscription<AppKitSubscription>? _appKitClosed;
  bool _initialized = false;
  bool _stopping = false;

  Stream<void> get changes => _changes.stream;

  List<AppOpenToolView> get apps {
    final views = _records.values
        .map(
          (record) => AppOpenToolView(
            record: record,
            online: _connections[record.bundleId]?.session.isClosed == false,
          ),
        )
        .toList();
    views.sort(
      (a, b) =>
          a.record.name.toLowerCase().compareTo(b.record.name.toLowerCase()),
    );
    return views;
  }

  void initialize({required AppKitService? appKitService}) {
    if (_initialized) return;
    _initialized = true;
    _stopping = false;
    replaceAppKitService(appKitService);
    _records
      ..clear()
      ..addAll(store.read());
    _notify();
  }

  /// Rebind after the in-process Gateway replaces its AppKit service. A host
  /// stopping that Gateway must also close its detached SSE sockets.
  void replaceAppKitService(
    AppKitService? service, {
    bool closePreviousSubscriptions = false,
  }) {
    final previous = _appKitService;
    if (identical(previous, service)) return;
    for (final pending in _registering.values) {
      pending.session.close();
    }
    for (final connection in _connections.values.toList()) {
      connection.session.close();
    }
    unawaited(_appKitClosed?.cancel());
    _appKitClosed = null;
    if (closePreviousSubscriptions) previous?.closeSubscriptions();
    _appKitService = service;
    _appKitClosed = service?.subscriptionClosed.listen((subscription) {
      final pending = _registering[subscription.bundleId];
      if (pending != null && identical(pending.subscription, subscription)) {
        pending.session.close();
      }
      final connection = _connections[subscription.bundleId];
      if (connection != null &&
          identical(connection.appKitSubscription, subscription)) {
        connection.session.close();
      }
    });
  }

  @override
  Future<void> registerHttp(
    AppKitSubscription subscription,
    AppOpenToolDeclaration declaration, {
    required int port,
    required String callbackKey,
  }) async {
    final appKit = _appKitService;
    final bundle = declaration.bundleId;
    if (!_initialized ||
        _stopping ||
        subscription.bundleId != bundle ||
        !subscription.localConnection ||
        appKit == null ||
        !appKit.isCurrentSubscription(subscription)) {
      throw const AppOpenToolBackendException(
        'A current local AppKit subscription is required.',
      );
    }
    if (_registering.length >= 32 ||
        (!_records.containsKey(bundle) &&
            _records.length >= maxRegisteredApps)) {
      throw const AppOpenToolBackendException('Too many App registrations.');
    }
    final session = AppOpenToolHttpSession(
      port: port,
      basePath: declaration.basePath,
      callbackKey: callbackKey,
      onDisconnected: (session) => _disconnected(bundle, session),
    );
    _registering[bundle]?.session.close();
    _registering[bundle] = (subscription: subscription, session: session);
    bool isCurrent() =>
        !_stopping &&
        !session.isClosed &&
        identical(appKit, _appKitService) &&
        appKit.isCurrentSubscription(subscription) &&
        identical(_registering[bundle]?.session, session);
    try {
      await session.checkVersion();
      final loaded = await session.request(
        'load',
        timeout: const Duration(seconds: 5),
      );
      if (loaded.status != 200 || loaded.body is! Map<String, dynamic>) {
        throw const FormatException('Invalid OpenTool schema.');
      }
      final schema = loaded.body as Map<String, dynamic>;
      final functions = parseAppOpenToolSchema(schema, declaration);
      await _synchronized(() async {
        if (!isCurrent()) {
          throw const AppOpenToolBackendException('Registration expired.');
        }
        final previous = _records[bundle];
        if (previous == null && _records.length >= maxRegisteredApps) {
          throw const AppOpenToolBackendException(
            'Too many App registrations.',
          );
        }
        final record = AppOpenToolRecord(
          bundleId: bundle,
          name: declaration.name,
          version: declaration.version,
          trusted: previous?.trusted ?? false,
          enabledMethods: (previous?.enabledMethods ?? <String>{}).intersection(
            functions.map((f) => f.name).toSet(),
          ),
          functions: functions,
        );
        await store.write({..._records, bundle: record});
        final binding = isCurrent()
            ? appKit.claimAppOpenToolSubscription(subscription)
            : null;
        if (binding == null) {
          await store.write(Map.of(_records));
          throw const AppOpenToolBackendException('App subscription changed.');
        }
        final old = _connections[bundle];
        final wasAvailable =
            previous != null &&
            old != null &&
            _hasAvailableFunctions(previous, old);
        final connection = AppOpenToolConnection(
          declaration: declaration,
          session: session,
          schema: schema,
          appKitSubscription: subscription,
          appKitBinding: binding,
        );
        _records[bundle] = record;
        _connections[bundle] = connection;
        old?.session.close();
        session.watchHealth(healthInterval);
        _notify();
        final available = _hasAvailableFunctions(record, connection);
        if (available || wasAvailable) {
          _publishAvailability(
            bundle,
            available: available,
            reason: available ? 'registered' : 'functionsChanged',
          );
        }
      });
    } catch (_) {
      session.close();
      rethrow;
    } finally {
      if (identical(_registering[bundle]?.session, session)) {
        _registering.remove(bundle);
      }
    }
  }

  void _disconnected(String bundleId, AppOpenToolHttpSession session) {
    final current = _connections[bundleId];
    if (current == null || !identical(current.session, session)) return;
    final record = _records[bundleId];
    if (record != null && _hasEnabledFunctions(record, current)) {
      _publishAvailability(bundleId, available: false, reason: 'disconnected');
    }
    _connections.remove(bundleId);
    _appKitService?.releaseAppOpenToolSubscription(current.appKitBinding);
    _notify();
  }

  Future<void> approveIdentity(String bundleId) => _synchronized(() async {
    final record = _records[bundleId];
    final connection = connectionFor(bundleId);
    if (record == null || connection == null) {
      throw StateError('The App must be online to approve its identity.');
    }
    await _saveRecord(record.copyWith(trusted: true));
  });

  Future<void> setMethodEnabled(String bundleId, String method, bool enabled) =>
      _synchronized(() async {
        final record = _records[bundleId];
        if (record == null || !AppOpenToolDeclaration.validMethod(method)) {
          throw StateError('Unknown App or method.');
        }
        final connection = _connections[bundleId];
        if (enabled &&
            (!record.trusted ||
                connection == null ||
                connection.session.isClosed ||
                !record.functions.any((function) => function.name == method) ||
                !connection.declaration.allowsMethod(method))) {
          throw StateError(
            'The App and its current function must be available and approved.',
          );
        }
        final methods = Set<String>.from(record.enabledMethods);
        final wasEnabled = methods.contains(method);
        if (enabled) {
          methods.add(method);
        } else {
          methods.remove(method);
          connection?.session.cancelMethod(method);
        }
        await _saveRecord(record.copyWith(enabledMethods: methods));
        if (wasEnabled != enabled) _publishFunctionsChanged(bundleId);
      });

  /// Changes the current App's function grants in one persisted update.
  Future<void> setAllMethodsEnabled(String bundleId, bool enabled) =>
      _synchronized(() async {
        final record = _records[bundleId];
        if (record == null) throw StateError('Unknown App.');
        final connection = connectionFor(bundleId);
        if (enabled &&
            (!record.trusted ||
                connection == null ||
                record.functions.isEmpty ||
                record.functions.any(
                  (function) =>
                      !AppOpenToolDeclaration.validMethod(function.name) ||
                      !connection.declaration.allowsMethod(function.name),
                ))) {
          throw StateError(
            'The App and its current functions must be available and approved.',
          );
        }
        final methods = enabled
            ? record.functions.map((function) => function.name).toSet()
            : <String>{};
        if (methods.length == record.enabledMethods.length &&
            methods.containsAll(record.enabledMethods)) {
          return;
        }
        if (!enabled) {
          for (final method in record.enabledMethods) {
            connection?.session.cancelMethod(method);
          }
        }
        await _saveRecord(record.copyWith(enabledMethods: methods));
        _publishFunctionsChanged(bundleId);
      });

  Future<void> forget(String bundleId) => _synchronized(() async {
    _registering.remove(bundleId)?.session.close();
    final record = _records[bundleId];
    final previousConnection = _connections[bundleId];
    final wasAvailable =
        record != null &&
        previousConnection != null &&
        _hasAvailableFunctions(record, previousConnection);
    final next = Map<String, AppOpenToolRecord>.from(_records)
      ..remove(bundleId);
    await store.write(next);
    if (wasAvailable) {
      _publishAvailability(bundleId, available: false, reason: 'removed');
    }
    _records.remove(bundleId);
    final connection = _connections.remove(bundleId);
    if (connection != null) {
      _appKitService?.releaseAppOpenToolSubscription(connection.appKitBinding);
      connection.session.close();
    }
    _notify();
  });

  Future<void> refresh(String bundleId) async {
    final connection = connectionFor(bundleId);
    if (connection == null) throw StateError('The App is not running.');
    await load(bundleId, connection, notifyChanges: false);
    _publishFunctionsChanged(bundleId);
  }

  Future<void> _saveRecord(AppOpenToolRecord record) async {
    final next = Map<String, AppOpenToolRecord>.from(_records)
      ..[record.bundleId] = record;
    await store.write(next);
    _records[record.bundleId] = record;
    _notify();
  }

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final result = Completer<T>();
    _mutation = _mutation.then((_) async {
      try {
        result.complete(await action());
      } on Object catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void _publishFunctionsChanged(String bundleId) {
    final service = _appKitService;
    final record = _records[bundleId];
    final connection = connectionFor(bundleId);
    if (service == null || record == null || connection == null) return;
    final available = _hasAvailableFunctions(record, connection);
    _publishAvailability(
      bundleId,
      available: available,
      reason: 'functionsChanged',
    );
  }

  void _publishAvailability(
    String bundleId, {
    required bool available,
    required String reason,
  }) {
    final service = _appKitService;
    final record = _records[bundleId];
    if (service == null || record == null) return;
    service.publishToolLifecycleEvent(
      type: available
          ? AppEventType.toolkitToolAvailable
          : AppEventType.toolkitToolUnavailable,
      toolId: 'app:$bundleId',
      status: available ? 'available' : 'unavailable',
      reason: reason,
      tool: _toolMetadata(record),
      localOnly: true,
    );
  }

  bool _hasAvailableFunctions(
    AppOpenToolRecord record,
    AppOpenToolConnection connection,
  ) =>
      !connection.session.isClosed &&
      _appKitService?.isCurrentSubscription(connection.appKitSubscription) ==
          true &&
      _hasEnabledFunctions(record, connection);

  bool _hasEnabledFunctions(
    AppOpenToolRecord record,
    AppOpenToolConnection connection,
  ) =>
      record.trusted &&
      record.functions.any(
        (function) =>
            record.enabledMethods.contains(function.name) &&
            connection.declaration.allowsMethod(function.name),
      );

  Map<String, Object?> _toolMetadata(AppOpenToolRecord record) {
    final id = 'app:${record.bundleId}';
    return {
      'id': id,
      'alias': record.name,
      'status': 'running',
      'serverId': id,
      'server': {
        'namespace': record.bundleId,
        'name': record.name,
        'version': record.version,
      },
      'source': 'app-opentool',
    };
  }

  @override
  bool get loopbackOnly => true;

  @override
  bool get internalOnly => false;

  @override
  Future<AppOpenToolBackend> resolve(String bundleId) async {
    final connection = connectionFor(bundleId);
    if (connection == null) {
      throw const AppOpenToolBackendException('App backend is not running.');
    }
    return _DesktopAppOpenToolBackend(this, bundleId, connection);
  }

  @override
  Future<List<Map<String, Object?>>> listTools({required bool all}) async {
    final result = <Map<String, Object?>>[];
    for (final entry in _connections.entries) {
      final record = _records[entry.key];
      final connection = entry.value;
      if (record == null || !_hasAvailableFunctions(record, connection)) {
        continue;
      }
      result.add(_toolMetadata(record));
    }
    return result;
  }

  AppOpenToolConnection? connectionFor(String bundleId) {
    final connection = _connections[bundleId];
    return connection?.session.isClosed == false &&
            _appKitService?.isCurrentSubscription(
                  connection!.appKitSubscription,
                ) ==
                true
        ? connection
        : null;
  }

  bool isMethodAllowed(
    String bundleId,
    String method,
    AppOpenToolConnection connection,
  ) {
    final record = _records[bundleId];
    return record != null &&
        record.trusted &&
        identical(_connections[bundleId], connection) &&
        !connection.session.isClosed &&
        _appKitService?.isCurrentSubscription(connection.appKitSubscription) ==
            true &&
        connection.declaration.allowsMethod(method) &&
        record.enabledMethods.contains(method) &&
        record.functions.any((item) => item.name == method);
  }

  Future<Map<String, dynamic>> load(
    String bundleId,
    AppOpenToolConnection connection, {
    bool notifyChanges = true,
  }) async {
    final response = await connection.session.request(
      'load',
      timeout: const Duration(seconds: 5),
    );
    if (response.status != 200 || response.body is! Map) {
      throw const AppOpenToolBackendException(
        'App OpenTool schema could not be loaded.',
      );
    }
    final schema = Map<String, dynamic>.from(response.body as Map);
    final functions = parseAppOpenToolSchema(schema, connection.declaration);
    await _synchronized(() async {
      if (!identical(_connections[bundleId], connection) ||
          connection.session.isClosed) {
        throw const AppOpenToolBackendException(
          'App OpenTool backend changed.',
        );
      }
      final record = _records[bundleId];
      if (record == null) {
        throw const AppOpenToolBackendException('App OpenTool was removed.');
      }
      final methods = functions.map((function) => function.name).toSet();
      final enabled = record.enabledMethods.intersection(methods);
      final schemaChanged = jsonEncode(connection.schema) != jsonEncode(schema);
      for (final removed in record.enabledMethods.difference(enabled)) {
        connection.session.cancelMethod(removed);
      }
      await _saveRecord(
        record.copyWith(functions: functions, enabledMethods: enabled),
      );
      connection.schema = Map<String, dynamic>.from(schema);
      if (notifyChanges && schemaChanged) {
        _publishFunctionsChanged(bundleId);
      }
    });
    final record = _records[bundleId]!;
    final allowed = record.trusted ? record.enabledMethods : <String>{};
    schema['functions'] = (schema['functions'] as List)
        .where(
          (raw) =>
              raw is Map &&
              raw['name'] is String &&
              allowed.contains(raw['name']) &&
              connection.declaration.allowsMethod(raw['name'] as String),
        )
        .toList();
    return schema;
  }

  Future<void> dispose() async {
    _stopping = true;
    for (final pending in _registering.values) {
      pending.session.close();
    }
    _registering.clear();
    await _appKitClosed?.cancel();
    _appKitClosed = null;
    final connections = _connections.values.toList();
    _connections.clear();
    for (final connection in connections) {
      _appKitService?.releaseAppOpenToolSubscription(connection.appKitBinding);
      connection.session.close();
    }
    _appKitService = null;
    await _mutation;
    _initialized = false;
    _notify();
  }
}

class _DesktopAppOpenToolBackend implements AppOpenToolBackend {
  _DesktopAppOpenToolBackend(this.manager, this.bundleId, this.connection);

  final AppOpenToolManager manager;
  final String bundleId;
  final AppOpenToolConnection connection;

  @override
  Future<AppOpenToolBackendResponse> load({
    required Map<String, String> query,
  }) async => AppOpenToolBackendResponse(
    status: 200,
    body: await manager.load(bundleId, connection),
  );

  void _checkPermission(AppOpenToolCall call) {
    if (!manager.isMethodAllowed(bundleId, call.method, connection)) {
      throw const AppOpenToolPermissionDenied();
    }
  }

  @override
  Future<AppOpenToolBackendResponse> call(AppOpenToolCall call) {
    _checkPermission(call);
    return connection.session.request(
      'call',
      body: call.toJsonRpc(),
      method: call.method,
    );
  }

  @override
  Future<AppOpenToolBackendStream> streamCall(AppOpenToolCall call) {
    _checkPermission(call);
    return connection.session.streamRequest(
      call.toJsonRpc(),
      method: call.method,
    );
  }
}
