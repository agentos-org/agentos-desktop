import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agentos_api/agentos_api.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_manager.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_models.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_store.dart';
import 'package:agentos_runtime/agentos_runtime.dart' as runtime;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liteagent_sdk_dart/liteagent_sdk_dart.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

const bundle = 'com.example.vitul';
const toolId = 'app:com.example.vitul';

class _MemoryStore implements AppOpenToolStore {
  Map<String, AppOpenToolRecord> records = {};
  @override
  Map<String, AppOpenToolRecord> read() => Map.of(records);
  @override
  Future<void> write(Map<String, AppOpenToolRecord> next) async =>
      records = Map.of(next);
}

class _Locator extends DefaultServiceLocator {
  _Locator(this.appOpenToolProvider);
  AppOpenToolProvider? appOpenToolProvider;
}

class _RuntimeGatewayLocator extends runtime.RuntimeServiceLocator {
  _RuntimeGatewayLocator(this.daemonPort);

  final int daemonPort;

  @override
  Future<int?> getServicePort(String serviceKey, {String? modelId}) async =>
      serviceKey == ApiConfig.serviceOpentool ? daemonPort : null;
}

class _FailingProvider implements AppOpenToolProvider {
  @override
  bool get loopbackOnly => true;

  @override
  bool get internalOnly => true;

  @override
  Future<List<Map<String, Object?>>> listTools({required bool all}) async =>
      throw StateError('provider unavailable');

  @override
  Future<AppOpenToolBackend> resolve(String bundleId) async =>
      throw const AppOpenToolBackendException('provider unavailable');
}

class _LoopbackConnectionInfo implements HttpConnectionInfo {
  @override
  InternetAddress get remoteAddress => InternetAddress.loopbackIPv4;
  @override
  int get remotePort => 12345;
  @override
  int get localPort => 8888;
}

class _Daemon extends OpenToolClient {
  bool available = true;
  final paths = <String>[];

  @override
  Future<OpenToolClientResponse> send({
    required String method,
    required String path,
    Map<String, String>? headers,
    Map<String, String>? queryParameters,
    List<int>? body,
    bool streamResponse = false,
  }) async {
    paths.add(path);
    if (!available) {
      return OpenToolClientResponse(
        statusCode: 503,
        headers: {},
        bodyBytes: utf8.encode('{}'),
      );
    }
    final value = switch (path) {
      '/list' => [
        {'id': 'daemon-tool', 'status': 'running', 'serverId': 'daemon-server'},
      ],
      '/daemon-tool/load' => {
        'opentool': '1.1.0',
        'info': {'title': 'Daemon Test', 'version': '1.0.0'},
        'functions': <Object>[],
      },
      '/daemon-tool/call' => {
        'id': 'daemon-call',
        'result': {'ok': true},
      },
      _ => {'error': 'not found'},
    };
    return OpenToolClientResponse(
      statusCode: 200,
      headers: {'content-type': 'application/json'},
      bodyBytes: utf8.encode(jsonEncode(value)),
    );
  }
}

class _FakeApp {
  _FakeApp(this.server);
  final HttpServer server;
  final received = <Map<String, dynamic>>[];
  final key = 'a' * 64;
  bool holdStream = false;
  bool invalidResponseId = false;
  bool streamCancelled = false;
  bool closed = false;
  bool endProofConnection = false;
  int proofStatus = 204;
  Map<String, Object?>? schemaOverride;
  String? heldStreamId;
  final loadStarted = Completer<void>();
  Completer<void>? heldLoad;
  late Future<void> registration;

  static Future<_FakeApp> connect(
    int gatewayPort, {
    required String appKitToken,
    String bundleId = bundle,
    String version = '1.0.0',
    Map<String, Object?>? schemaOverride,
    bool holdLoad = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final app = _FakeApp(server)..schemaOverride = schemaOverride;
    if (holdLoad) app.heldLoad = Completer<void>();
    server.listen((req) async {
      try {
        await app.serve(req);
      } on IOException {
        // Revocation or teardown can close a pending response.
      }
    });
    app.registration = app.register(
      gatewayPort,
      appKitToken,
      bundleId,
      version,
    );
    if (holdLoad) {
      app.registration.ignore();
      await app.loadStarted.future.timeout(const Duration(seconds: 5));
    } else {
      try {
        await app.registration;
      } catch (_) {
        await app.close();
        rethrow;
      }
    }
    return app;
  }

  Future<void> register(
    int gatewayPort,
    String token,
    String bundleId,
    String version,
  ) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:$gatewayPort/appkit/opentool/register'),
      );
      req.headers.set('authorization', 'Bearer $token');
      req.headers.set('content-type', 'application/json');
      req.write(
        jsonEncode({
          'bundleId': bundleId,
          'name': 'Vitul Test',
          'version': version,
          'port': server.port,
          'callbackKey': key,
          'rpc': {
            'protocol': 'opentool',
            'version': 2,
            'basePath': '/opentool',
            'discovery': 'runtime',
          },
        }),
      );
      final response = await req.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw StateError('Registration ${response.statusCode}: $text');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> serve(HttpRequest req) async {
    final res = req.response;
    if (req.method == 'HEAD' && req.uri.path == '/opentool/version') {
      final nonce = req.headers.value('x-agentos-challenge')!;
      expect(req.headers.value('authorization'), isNull);
      res.statusCode = proofStatus;
      if (endProofConnection) res.persistentConnection = false;
      if (proofStatus == 307) res.headers.set('location', '/redirected');
      res.headers.set(
        'x-agentos-proof',
        Hmac(sha256, ascii.encode(key)).convert(ascii.encode(nonce)).toString(),
      );
      await res.close();
      return;
    }
    expect(req.headers.value('authorization'), 'Bearer $key');
    final op = req.uri.pathSegments.last;
    expect(req.uri.path, '/opentool/$op');
    final Map? body = req.method == 'POST'
        ? jsonDecode(await utf8.decoder.bind(req).join()) as Map
        : null;
    received.add({
      'operation': op,
      'body': body,
      'authorization': req.headers.value('authorization'),
    });
    res.headers.set('content-type', 'application/json');
    switch (op) {
      case 'version':
        res.write(jsonEncode({'version': '1.0.0'}));
      case 'load':
        if (!loadStarted.isCompleted) loadStarted.complete();
        await heldLoad?.future;
        res.write(jsonEncode(schemaOverride ?? schema));
      case 'call':
        res.write(
          jsonEncode({
            'jsonrpc': '2.0.0',
            'id': invalidResponseId ? 'wrong' : body!['id'],
            'result': {'value': 42},
          }),
        );
      case 'streamCall':
        res.headers.set('content-type', 'text/event-stream');
        if (holdStream) {
          res.persistentConnection = false;
          res.headers.chunkedTransferEncoding = false;
          final socket = await res.detachSocket();
          socket.write('event: START\ndata: {"START":"watch"}\n\n');
          await socket.flush();
          heldStreamId = body!['id'] as String;
          try {
            await socket.drain<void>();
          } finally {
            streamCancelled = true;
            socket.destroy();
          }
          return;
        } else {
          res.write('event: START\ndata: {"START":"watch"}\n\n');
          res.write(
            'event: DATA\ndata: ${jsonEncode({
              'jsonrpc': '2.0.0',
              'id': body!['id'],
              'result': {'value': 42},
            })}\n\n',
          );
          res.write('event: DONE\ndata: {"DONE":"watch"}\n\n');
        }
    }
    await res.close();
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    if (heldLoad?.isCompleted == false) heldLoad!.complete();
    await server.close(force: true);
  }

  static Map<String, Object?> get schema => {
    'opentool': '1.1.0',
    'info': {'title': 'Vitul Test', 'version': '1.0.0'},
    'server': {'url': 'http://127.0.0.1:1234/private'},
    'functions': [
      {'name': 'get', 'description': 'Read a value', 'parameters': <Object>[]},
      {
        'name': 'watch',
        'description': 'Stream values',
        'parameters': <Object>[],
      },
    ],
  };
}

Future<void> _until(bool Function() predicate) async {
  for (var i = 0; i < 250; i++) {
    if (predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Condition was not reached.');
}

void main() {
  late Directory directory;
  late _MemoryStore store;
  late AppOpenToolManager manager;
  late AppKitService appKit;
  late _Daemon daemon;
  late Handler toolkit;
  late String token;
  late String appKitToken;
  late StreamSubscription<EventDto> appKitSubscription;
  late HttpServer registrationServer;
  final apps = <_FakeApp>[];

  Future<HttpServer> appKitServer({
    int port = 0,
    AppOpenToolManager? provider,
  }) => shelf_io.serve(
    (request) => AppKitController(
      service: appKit,
      serviceLocator: _Locator(provider ?? manager),
    ).router.call(request.change(path: 'appkit')),
    InternetAddress.loopbackIPv4,
    port,
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('app-open-tool-test-');
    store = _MemoryStore();
    appKit = AppKitService();
    appKitToken = appKit.registerBundle(AppBundleDto(bundleId: bundle)).token;
    appKitSubscription = appKit.subscribe(appKitToken).listen((_) {});
    token = appKit
        .registerBundle(AppBundleDto(bundleId: 'com.example.agent'))
        .token;
    manager = AppOpenToolManager(
      store: store,
      healthInterval: const Duration(milliseconds: 200),
    );
    manager.initialize(appKitService: appKit);
    registrationServer = await appKitServer();
    daemon = _Daemon();
    toolkit = ToolKitController(
      client: daemon,
      appKitService: appKit,
      serviceLocator: _Locator(manager),
      gatewayPort: 8888,
    ).router.call;
  });

  tearDown(() async {
    for (final app in apps) {
      await app.close();
    }
    apps.clear();
    await appKitSubscription.cancel();
    await manager.dispose();
    await registrationServer.close(force: true);
    await directory.delete(recursive: true);
  });

  Future<Response> callToolkit(
    String method,
    String path, [
    Object? body,
  ]) async => await toolkit(
    Request(
      method,
      Uri.parse('http://127.0.0.1$path'),
      headers: {
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
      },
      context: {'shelf.io.connection_info': _LoopbackConnectionInfo()},
      body: body == null ? null : jsonEncode(body),
    ),
  );

  Future<_FakeApp> connect({
    String version = '1.0.0',
    Map<String, Object?>? schemaOverride,
  }) async {
    final app = await _FakeApp.connect(
      registrationServer.port,
      appKitToken: appKitToken,
      version: version,
      schemaOverride: schemaOverride,
    );
    apps.add(app);
    await _until(() => manager.apps.any((item) => item.online));
    return app;
  }

  // Exercise the same complete router and late locator injection as Desktop,
  // rather than mounting a ToolKitController directly in a test-only router.
  Future<void> withRuntimeGateway(
    Future<void> Function(Uri gateway, Uri control) exercise,
  ) async {
    final daemonServer = await shelf_io.serve(
      (request) {
        final value = switch (request.url.path) {
          'opentool-daemon/tools/list' => [
            {
              'id': 'daemon-tool',
              'alias': 'Daemon Test',
              'status': 'running',
              'serverId': 'daemon-server',
              'server': {'name': 'Daemon Test'},
            },
          ],
          'opentool-daemon/tools/daemon-tool/call' => {
            'id': 'daemon-call',
            'result': {'ok': true},
          },
          _ => null,
        };
        if (value == null) return Response.notFound('not found');
        return Response.ok(
          jsonEncode(value),
          headers: {'content-type': 'application/json'},
        );
      },
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => daemonServer.close(force: true));
    final locator = _RuntimeGatewayLocator(daemonServer.port);
    addTearDown(locator.dispose);
    final tracker = OpenToolAvailabilityService(
      serviceLocator: locator,
      appKitService: appKit,
    );
    addTearDown(tracker.dispose);
    final liteAgent = LiteAgentSDK(baseUrl: 'http://127.0.0.1:9527');
    addTearDown(() => liteAgent.dio.close(force: true));
    final handler = createGatewayHandler(
      serviceLocator: locator,
      kernelFuture: Future.value(null),
      liteAgentSdk: liteAgent,
      enableLogging: false,
      appKitServiceOverride: appKit,
      openToolAvailabilityTracker: tracker,
    );
    // Desktop creates the Gateway before its App OpenTool manager is ready.
    locator.appOpenToolProvider = manager;
    final gateway = await shelf_io.serve(
      handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => gateway.close(force: true));
    final control = await shelf_io.serve(
      (request) async {
        if (request.method != 'POST') return Response.notFound('not found');
        switch (request.url.path) {
          case 'enable':
            await manager.setMethodEnabled(bundle, 'get', true);
          case 'disable':
            await manager.setMethodEnabled(bundle, 'get', false);
          default:
            return Response.notFound('not found');
        }
        return Response.ok('ok');
      },
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => control.close(force: true));
    await exercise(
      Uri.parse('http://127.0.0.1:${gateway.port}'),
      Uri.parse('http://127.0.0.1:${control.port}'),
    );
  }

  Future<HttpClient> subscribeHttp(HttpServer server) async {
    final client = HttpClient();
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/appkit/subscribe'),
    );
    request.headers.set('authorization', 'Bearer $appKitToken');
    final response = await request.close();
    expect(response.statusCode, 200);
    final welcome = Completer<void>();
    var buffer = '';
    response.transform(utf8.decoder).listen((chunk) {
      buffer += chunk;
      if (!welcome.isCompleted && buffer.contains('event: welcome\n')) {
        welcome.complete();
      }
    });
    await welcome.future.timeout(const Duration(seconds: 3));
    return client;
  }

  test('real AppKit disconnect immediately revokes tools and active streams; reconnect revalidates', () async {
    await appKitSubscription.cancel();
    final server = await appKitServer();
    HttpClient? subscriber;
    try {
      subscriber = await subscribeHttp(server);
      final first = await connect();
      first.holdStream = true;
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      await manager.setMethodEnabled(bundle, 'watch', true);
      final response = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/streamCall',
        {'id': 'active', 'name': 'watch', 'arguments': <String, Object?>{}},
      );
      final output = response.readAsString();
      await _until(() => first.heldStreamId != null);
      final stopwatch = Stopwatch()..start();
      subscriber.close(force: true);
      subscriber = null;
      await _until(() => !manager.apps.single.online);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(await manager.listTools(all: true), isEmpty);
      expect(await output, contains('event: ERROR'));
      final list = jsonDecode(
        await (await callToolkit('GET', '/list')).readAsString(),
      ) as List;
      expect(list.map((item) => item['id']), contains('daemon-tool'));
      expect(list.map((item) => item['id']), isNot(contains(toolId)));

      appKitToken = appKit.registerBundle(AppBundleDto(bundleId: bundle)).token;
      await _until(() => appKit.canSubscribe(appKitToken));
      subscriber = await subscribeHttp(server);
      final changedSchema = Map<String, Object?>.from(_FakeApp.schema)
        ..['functions'] = [
          {'name': 'watch', 'description': 'Changed', 'parameters': <Object>[]},
          {'name': 'publish', 'description': 'New', 'parameters': <Object>[]},
        ];
      final second = await connect(
        version: '2.0.0',
        schemaOverride: changedSchema,
      );
      expect(
        second.received.where((frame) => frame['operation'] == 'version'),
        isNotEmpty,
      );
      expect(
        second.received.where((frame) => frame['operation'] == 'load'),
        isNotEmpty,
      );
      expect(manager.apps.single.record.enabledMethods, {'watch'});
      expect(manager.apps.single.record.trusted, isTrue);
      expect(manager.apps.single.record.version, '2.0.0');
      expect((await manager.listTools(all: true)).single['id'], toolId);
      final loaded = jsonDecode(
        await (await callToolkit(
          'GET',
          '/${Uri.encodeComponent(toolId)}/load',
        )).readAsString(),
      ) as Map;
      expect((loaded['functions'] as List).map((item) => item['name']), [
        'watch',
      ]);
    } finally {
      subscriber?.close(force: true);
      await server.close(force: true);
    }
  });

  test('another token cannot replace a bound AppKit subscription or register its tool', () async {
    await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    final previous = manager.connectionFor(bundle);
    final impostor = appKit
        .registerBundle(AppBundleDto(bundleId: bundle))
        .token;
    final response = await AppKitController(service: appKit).router.call(
      Request(
        'GET',
        Uri.parse('http://127.0.0.1/subscribe'),
        headers: {'authorization': 'Bearer $impostor'},
      ),
    );
    expect(response.statusCode, 409);
    await expectLater(
      _FakeApp.connect(registrationServer.port, appKitToken: impostor),
      throwsA(isA<StateError>()),
    );
    expect(manager.connectionFor(bundle), same(previous));
    expect((await manager.listTools(all: true)).single['id'], toolId);
  });

  test('a missing, remote or differently owned AppKit subscription cannot register', () async {
    await appKitSubscription.cancel();
    await expectLater(
      _FakeApp.connect(registrationServer.port, appKitToken: appKitToken),
      throwsA(isA<StateError>()),
    );
    expect(manager.apps, isEmpty);

    appKitSubscription = appKit
        .subscribe(appKitToken, localConnection: false)
        .listen((_) {});
    await expectLater(
      _FakeApp.connect(registrationServer.port, appKitToken: appKitToken),
      throwsA(isA<StateError>()),
    );
    await appKitSubscription.cancel();

    final otherToken = appKit
        .registerBundle(AppBundleDto(bundleId: 'com.example.other'))
        .token;
    appKitSubscription = appKit.subscribe(otherToken).listen((_) {});
    await expectLater(
      _FakeApp.connect(registrationServer.port, appKitToken: otherToken),
      throwsA(isA<StateError>()),
    );
    expect(manager.apps, isEmpty);
    expect(await manager.listTools(all: true), isEmpty);
  });

  test('gateway replacement closes old AppKit sessions and restores grants after revalidation', () async {
    await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    final oldService = appKit;
    final oldSubscription = appKitSubscription;
    manager.replaceAppKitService(null, closePreviousSubscriptions: true);
    expect(manager.apps.single.online, isFalse);
    expect(oldService.isAppOnline(bundle), isFalse);
    expect(await manager.listTools(all: true), isEmpty);

    appKit = AppKitService();
    appKitToken = appKit.registerBundle(AppBundleDto(bundleId: bundle)).token;
    appKitSubscription = appKit.subscribe(appKitToken).listen((_) {});
    manager.replaceAppKitService(appKit);
    final app = await connect();
    await oldSubscription.cancel();
    expect(
      app.received.where((frame) => frame['operation'] == 'version'),
      isNotEmpty,
    );
    expect(
      app.received.where((frame) => frame['operation'] == 'load'),
      isNotEmpty,
    );
    expect(manager.apps.single.record.enabledMethods, contains('get'));
    expect((await manager.listTools(all: true)).single['id'], toolId);
  });

  test('old subscription cancellation and unfinished handshake cannot replace a newer session', () async {
    final oldSubscription = appKitSubscription;
    final stale = await _FakeApp.connect(
      registrationServer.port,
      appKitToken: appKitToken,
      holdLoad: true,
    );
    apps.add(stale);

    appKitSubscription = appKit.subscribe(appKitToken).listen((_) {});
    await connect(version: '2.0.0');
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    final connection = manager.connectionFor(bundle);
    stale.heldLoad!.complete();
    await expectLater(stale.registration, throwsStateError);
    await oldSubscription.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(manager.connectionFor(bundle), same(connection));
    expect((await manager.listTools(all: true)).single['id'], toolId);
  });

  test('registers, authorizes, discovers, loads and invokes alongside daemon tools', () async {
    final app = await connect();
    expect((await manager.listTools(all: true)), isEmpty);
    await manager.approveIdentity(bundle);
    expect((await manager.listTools(all: true)), isEmpty);
    await manager.setMethodEnabled(bundle, 'get', true);

    final list = jsonDecode(
      await (await callToolkit('GET', '/list?all=1')).readAsString(),
    ) as List;
    expect(
      list.map((item) => item['id']),
      containsAll(['daemon-tool', toolId]),
    );
    final loaded = jsonDecode(
      await (await callToolkit(
        'GET',
        '/${Uri.encodeComponent(toolId)}/load',
      )).readAsString(),
    ) as Map;
    expect((loaded['functions'] as List).map((item) => item['name']), ['get']);
    expect(
      (loaded['server'] as Map)['url'],
      'http://127.0.0.1:8888/toolkit/app%3Acom.example.vitul',
    );
    final called = jsonDecode(
      await (await callToolkit('POST', '/${Uri.encodeComponent(toolId)}/call', {
        'id': 'one',
        'name': 'get',
        'arguments': <String, Object?>{},
      })).readAsString(),
    ) as Map;
    expect(called, {
      'id': 'one',
      'result': {'value': 42},
    });
    final sent = app.received.lastWhere(
      (frame) => frame['operation'] == 'call',
    );
    expect(sent['body'], {
      'jsonrpc': '2.0.0',
      'id': 'one',
      'method': 'get',
      'params': {},
    });
    expect(jsonEncode(sent), isNot(contains(token)));

    final daemonCall = await callToolkit('POST', '/daemon-tool/call', {
      'id': 'daemon-call',
    });
    expect(jsonDecode(await daemonCall.readAsString()), {
      'id': 'daemon-call',
      'result': {'ok': true},
    });
    expect(daemon.paths, contains('/daemon-tool/call'));
  });

  test(
    'ordinary local Apps can use granted functions and receive tool events',
    () async {
      final app = await connect();
      await manager.approveIdentity(bundle);
      final publicToken = appKit
          .registerBundle(AppBundleDto(bundleId: 'com.example.caller'))
          .token;
      final remoteToken = appKit
          .registerBundle(AppBundleDto(bundleId: 'com.example.remote'))
          .token;
      final localEvents = <EventDto>[];
      final remoteEvents = <EventDto>[];
      final subscription = appKit
          .subscribe(
            publicToken,
            toolEvents: AppKitToolEventSubscription(bundleId: '', all: true),
          )
          .listen(localEvents.add);
      final remoteSubscription = appKit
          .subscribe(
            remoteToken,
            localConnection: false,
            toolEvents: AppKitToolEventSubscription(bundleId: '', all: true),
          )
          .listen(remoteEvents.add);
      Future<Response> publicRequest(
        String method,
        String path, [
        Object? body,
      ]) async => toolkit(
        Request(
          method,
          Uri.parse('http://127.0.0.1$path'),
          headers: {
            'authorization': 'Bearer $publicToken',
            'content-type': 'application/json',
          },
          context: {'shelf.io.connection_info': _LoopbackConnectionInfo()},
          body: body == null ? null : jsonEncode(body),
        ),
      );
      try {
        await manager.setMethodEnabled(bundle, 'get', true);
        await _until(
          () => localEvents
              .where((event) => event.event == 'appEvent')
              .isNotEmpty,
        );
        final list = jsonDecode(
          await (await publicRequest('GET', '/list')).readAsString(),
        ) as List;
        expect(
          list.map((item) => item['id']),
          containsAll(['daemon-tool', toolId]),
        );
        final loaded = jsonDecode(
          await (await publicRequest(
            'GET',
            '/${Uri.encodeComponent(toolId)}/load',
          )).readAsString(),
        ) as Map;
        expect((loaded['functions'] as List).map((item) => item['name']), [
          'get',
        ]);
        final called = jsonDecode(
          await (await publicRequest(
            'POST',
            '/${Uri.encodeComponent(toolId)}/call',
            {'id': 'ordinary', 'name': 'get', 'arguments': <String, Object?>{}},
          )).readAsString(),
        ) as Map;
        expect(called, {
          'id': 'ordinary',
          'result': {'value': 42},
        });
        expect(jsonEncode(app.received), isNot(contains(publicToken)));

        final denied = await publicRequest(
          'POST',
          '/${Uri.encodeComponent(toolId)}/streamCall',
          {'id': 'denied', 'name': 'watch', 'arguments': <String, Object?>{}},
        );
        expect(await denied.readAsString(), contains('"code":-32003'));
        await manager.setMethodEnabled(bundle, 'watch', true);
        final streamed = await publicRequest(
          'POST',
          '/${Uri.encodeComponent(toolId)}/streamCall',
          {'id': 'stream', 'name': 'watch', 'arguments': <String, Object?>{}},
        );
        expect(
          await streamed.readAsString(),
          contains('event: DATA\ndata: {"value":42}'),
        );
        expect(
          (await publicRequest('POST', '/daemon-tool/call', {
            'id': 'daemon-call',
          })).statusCode,
          200,
        );
        daemon.available = false;
        final appOnly = jsonDecode(
          await (await publicRequest('GET', '/list')).readAsString(),
        ) as List;
        expect(appOnly.map((item) => item['id']), [toolId]);
        await manager.setMethodEnabled(bundle, 'get', false);
        await manager.setMethodEnabled(bundle, 'watch', false);
        await _until(
          () =>
              localEvents.where((event) => event.event == 'appEvent').length >=
              4,
        );
        expect(
          remoteEvents.where((event) => event.event == 'appEvent'),
          isEmpty,
        );
        expect(
          await (await publicRequest('GET', '/list')).readAsString(),
          '[]',
        );
        final revoked = await publicRequest(
          'POST',
          '/${Uri.encodeComponent(toolId)}/call',
          {'id': 'revoked', 'name': 'get', 'arguments': <String, Object?>{}},
        );
        expect(await revoked.readAsString(), contains('"code":-32003'));
      } finally {
        await subscription.cancel();
        await remoteSubscription.cancel();
      }
    },
  );

  test('runtime Gateway exposes App tools to a normal AppKit client', () async {
    await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    await withRuntimeGateway((gateway, _) async {
      final client = HttpClient();
      String? clientToken;
      Future<Object?> request(
        String method,
        String path, [
        Object? body,
      ]) async {
        final request = await client.openUrl(method, gateway.resolve(path));
        if (clientToken != null) {
          request.headers.set('authorization', 'Bearer $clientToken');
        }
        if (body != null) {
          request.headers.set('content-type', 'application/json');
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final responseBody = await response.transform(utf8.decoder).join();
        expect(
          response.statusCode,
          200,
          reason: '$method $path returned ${response.statusCode}',
        );
        return jsonDecode(responseBody);
      }

      try {
        final registration = await request('POST', '/appkit/register', {
          'bundleId': 'com.example.caller',
        }) as Map;
        clientToken = registration['token'] as String;
        var tools = await request('GET', '/toolkit/list?all=1') as List;
        expect(
          tools.map((item) => item['id']),
          containsAll(['daemon-tool', toolId]),
        );
        final schema = await request(
          'GET',
          '/toolkit/${Uri.encodeComponent(toolId)}/load',
        ) as Map;
        expect((schema['functions'] as List).map((item) => item['name']), [
          'get',
        ]);
        expect(
          await request(
            'POST',
            '/toolkit/${Uri.encodeComponent(toolId)}/call',
            {'id': 'app-call', 'name': 'get', 'arguments': <String, Object?>{}},
          ),
          {
            'id': 'app-call',
            'result': {'value': 42},
          },
        );
        expect(
          await request('POST', '/toolkit/daemon-tool/call', {
            'id': 'daemon-call',
          }),
          {
            'id': 'daemon-call',
            'result': {'ok': true},
          },
        );
        await manager.setMethodEnabled(bundle, 'get', false);
        tools = await request('GET', '/toolkit/list?all=1') as List;
        expect(tools.map((item) => item['id']), ['daemon-tool']);
        await manager.setMethodEnabled(bundle, 'get', true);
        tools = await request('GET', '/toolkit/list?all=1') as List;
        expect(
          tools.map((item) => item['id']),
          containsAll(['daemon-tool', toolId]),
        );
      } finally {
        client.close(force: true);
      }
    });
  });

  test(
    'Harness frontend SDK discovers App tools and receives changes',
    () async {
      final sdkEntry = File(
        'packages/agentos-harness/web/node_modules/agentos-sdk-ts/dist/index.js',
      ).absolute.uri.toString();
      await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      await withRuntimeGateway((gateway, control) async {
        final probe = File('${directory.path}/harness_frontend_probe.mjs');
        await probe.writeAsString(r'''
import assert from 'node:assert/strict';
const {AgentOSSDK, AgentOSEventHandler} = await import(process.env.AGENTOS_TEST_SDK_ENTRY);
const sdk = new AgentOSSDK({
  baseUrl: process.env.AGENTOS_TEST_GATEWAY,
  connectTimeout: 5000,
  receiveTimeout: 0,
});
const events = [];
const errors = [];
class Handler extends AgentOSEventHandler {
  async onWelcome() {}
  async onAppEvent(event) {
    if (event.source === 'toolkit' && event.subject === 'app:com.example.vitul') {
      events.push(event.type);
    }
  }
  async onDone() {}
  async onError(error) { errors.push(error.message); }
}
const watchdog = setTimeout(() => {
  console.error('Harness frontend probe timed out');
  process.exit(2);
}, 15000);
async function waitFor(predicate) {
  for (let i = 0; i < 250; i++) {
    if (predicate()) return;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  throw new Error(`tool event not received: ${JSON.stringify({events, errors})}`);
}
async function toggle(path) {
  const response = await fetch(`${process.env.AGENTOS_TEST_CONTROL}/${path}`, {method: 'POST'});
  assert.equal(response.status, 200);
}
try {
  await sdk.agentos.registerBundle({bundleId: 'com.litevar.agentosHarness'});
  await sdk.agentos.subscribe(new Handler(), {autoReconnect: false, toolEvents: {scope: 'all'}});
  let tools = await sdk.toolkit.listTool('1');
  assert.deepEqual(tools.map(tool => tool.id).sort(), ['app:com.example.vitul', 'daemon-tool']);
  assert.equal(tools.find(tool => tool.id === 'app:com.example.vitul').server.name, 'Vitul Test');
  const schema = await sdk.toolkit.loadTool('app:com.example.vitul');
  assert.deepEqual(schema.functions.map(fn => fn.name), ['get']);
  const result = await sdk.toolkit.callTool({
    toolId: 'app:com.example.vitul',
    functionCall: {id: 'frontend', name: 'get', arguments: {}},
  });
  assert.equal(result.result.value, 42);

  const downBefore = events.filter(event => event === 'toolkit.tool.unavailable').length;
  await toggle('disable');
  await waitFor(() => events.filter(event => event === 'toolkit.tool.unavailable').length > downBefore);
  tools = await sdk.toolkit.listTool('1');
  assert.deepEqual(tools.map(tool => tool.id), ['daemon-tool']);
  const upBefore = events.filter(event => event === 'toolkit.tool.available').length;
  await toggle('enable');
  await waitFor(() => events.filter(event => event === 'toolkit.tool.available').length > upBefore);
  tools = await sdk.toolkit.listTool('1');
  assert.deepEqual(tools.map(tool => tool.id).sort(), ['app:com.example.vitul', 'daemon-tool']);
  console.log('Harness frontend ToolKit succeeded');
} finally {
  await sdk.dispose();
  clearTimeout(watchdog);
}
''');
        final result = await Process.run(
          Platform.environment['AGENTOS_HARNESS_TEST_NODE']!,
          [probe.path],
          environment: {
            'AGENTOS_TEST_GATEWAY': gateway.toString(),
            'AGENTOS_TEST_CONTROL': control.toString(),
            'AGENTOS_TEST_SDK_ENTRY': sdkEntry,
          },
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stderr}\n${result.stdout}',
        );
        expect(result.stdout, contains('Harness frontend ToolKit succeeded'));
      });
    },
    skip:
        Platform.environment['AGENTOS_HARNESS_TEST_NODE'] == null ||
        !File(
          'packages/agentos-harness/web/node_modules/agentos-sdk-ts/dist/index.js',
        ).existsSync(),
  );

  test(
    'built-in Harness client discovers and invokes an authorized App tool',
    () async {
      await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      final gatewayRequests = <String>[];
      final server = await shelf_io.serve(
        (request) async {
          final response = request.url.path.startsWith('appkit/')
              ? await AppKitController(service: appKit).router
                    .call(request.change(path: 'appkit/'))
              : await toolkit(request.change(path: 'toolkit/'));
          gatewayRequests.add(
            '${request.method} ${request.url.path}: ${response.statusCode}',
          );
          return response;
        },
        InternetAddress.loopbackIPv4,
        0,
      );
      final probe = File('${directory.path}/harness_probe.dart');
      await probe.writeAsString(r'''
import 'dart:io';
import 'package:agentos_harness/src/tools/agentos_toolkit_adapters.dart';
import 'package:opentool_dart/opentool_client.dart' show FunctionCall;

Future<void> main() async {
  final client = AgentOSToolkitClient(
    baseUrl: Platform.environment['AGENTOS_TEST_GATEWAY'],
  );
  try {
    await client.initialize();
    if (client.lastError != null) throw StateError('Harness discovery failed');
    final tool = (await client.snapshot()).tools.firstWhere(
      (item) => item.toolId == 'app:com.example.vitul' && item.targetFunctionName == 'get',
    );
    final result = await client.call(tool.toolId, FunctionCall(
      id: 'harness-probe', name: tool.targetFunctionName, arguments: {},
    ));
    if (result.result['value'] != 42) throw StateError('Unexpected tool result');
    stdout.writeln('Harness discovery and call succeeded');
  } finally {
    client.close();
  }
}
''');
      try {
        final config = File(
          'packages/agentos-harness/.dart_tool/package_config.json',
        ).absolute.path;
        final result = await Process.run(
          Platform.environment['AGENTOS_HARNESS_TEST_DART']!,
          ['--packages=$config', probe.path],
          environment: {
            'AGENTOS_TEST_GATEWAY': 'http://127.0.0.1:${server.port}',
          },
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stderr}\n$gatewayRequests',
        );
        expect(result.stdout, contains('Harness discovery and call succeeded'));
        expect(gatewayRequests, contains('POST appkit/register: 200'));
      } finally {
        await server.close(force: true);
      }
    },
    skip:
        Platform.environment['AGENTOS_HARNESS_TEST_DART'] == null ||
        !File('packages/agentos-harness/.dart_tool/package_config.json')
            .existsSync(),
  );

  test(
    'streams, rejects disabled methods and handles app exit and reconnect',
    () async {
      final first = await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'watch', true);
      final response = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/streamCall',
        {'id': 'stream-1', 'name': 'watch', 'arguments': <String, Object?>{}},
      );
      final events = await response.readAsString();
      expect(events, contains('event: START'));
      expect(events, contains('event: DATA\ndata: {"value":42}'));
      expect(events, contains('event: DONE'));

      await manager.setMethodEnabled(bundle, 'watch', false);
      final denied = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/streamCall',
        {'id': 'stream-2', 'name': 'watch', 'arguments': <String, Object?>{}},
      );
      expect(await denied.readAsString(), contains('"code":-32003'));
      await manager.setMethodEnabled(bundle, 'watch', true);
      await first.close();
      await _until(() => manager.apps.single.online == false);
      expect(await manager.listTools(all: true), isEmpty);
      expect(
        (await callToolkit(
          'GET',
          '/${Uri.encodeComponent(toolId)}/load',
        )).statusCode,
        503,
      );

      final second = await connect();
      expect(second, isNotNull);
      expect(manager.apps.single.record.enabledMethods, contains('watch'));
      expect((await manager.listTools(all: true)).single['id'], toolId);
    },
  );

  test(
    'same-identity duplicate replaces the old session without losing grants',
    () async {
      await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      final previous = manager.connectionFor(bundle);
      await connect();
      await _until(() {
        final current = manager.connectionFor(bundle);
        return current != null && !identical(current, previous);
      });
      expect((await manager.listTools(all: true)).single['id'], toolId);
      expect(manager.apps.single.record.enabledMethods, contains('get'));
    },
  );

  test(
    'desktop restart restores grants only after the app reconnects',
    () async {
      await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      await manager.dispose();
      manager.initialize(appKitService: appKit);
      expect(manager.apps.single.online, isFalse);
      expect(await manager.listTools(all: true), isEmpty);
      await connect(version: '2.0.0');
      expect(manager.apps.single.record.trusted, isTrue);
      expect(manager.apps.single.record.version, '2.0.0');
      expect(manager.apps.single.record.enabledMethods, contains('get'));
      expect((await manager.listTools(all: true)).single['id'], toolId);
    },
  );

  test('function changes notify only matching toolkit subscribers', () async {
    await connect();
    await manager.approveIdentity(bundle);
    final events = <EventDto>[];
    final unrelated = <EventDto>[];
    final subscription = appKit
        .subscribe(
          token,
          toolEvents: AppKitToolEventSubscription(bundleId: '', all: true),
        )
        .listen(events.add);
    final otherToken = appKit
        .registerBundle(AppBundleDto(bundleId: 'com.example.other'))
        .token;
    final otherSubscription = appKit
        .subscribe(
          otherToken,
          toolEvents: AppKitToolEventSubscription(
            bundleId: '',
            all: false,
            toolIds: {'daemon-only'},
          ),
        )
        .listen(unrelated.add);
    try {
      await manager.setMethodEnabled(bundle, 'get', true);
      await manager.setMethodEnabled(bundle, 'watch', true);
      await manager.setMethodEnabled(bundle, 'get', false);
      await manager.setMethodEnabled(bundle, 'watch', false);
      await _until(
        () => events.where((event) => event.event == 'appEvent').length == 4,
      );
      final changes = events
          .where((event) => event.event == 'appEvent')
          .map((event) => jsonDecode(event.data) as Map)
          .toList();
      expect(changes.map((event) => event['type']), [
        AppEventType.toolkitToolAvailable,
        AppEventType.toolkitToolAvailable,
        AppEventType.toolkitToolAvailable,
        AppEventType.toolkitToolUnavailable,
      ]);
      expect(
        changes.every(
          (event) => (event['data'] as Map)['reason'] == 'functionsChanged',
        ),
        isTrue,
      );
      expect(unrelated.where((event) => event.event == 'appEvent'), isEmpty);
    } finally {
      await subscription.cancel();
      await otherSubscription.cancel();
    }
  });

  test('disconnect and reconnect publish availability changes', () async {
    final app = await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    final events = <EventDto>[];
    final subscription = appKit
        .subscribe(
          token,
          toolEvents: AppKitToolEventSubscription(bundleId: '', all: true),
        )
        .listen(events.add);
    try {
      await app.close();
      await _until(() => !manager.apps.single.online);
      await connect();
      await _until(
        () => events.where((event) => event.event == 'appEvent').length == 2,
      );
      final changes = events
          .where((event) => event.event == 'appEvent')
          .map((event) => jsonDecode(event.data) as Map)
          .toList();
      expect(changes.map((event) => event['type']), [
        AppEventType.toolkitToolUnavailable,
        AppEventType.toolkitToolAvailable,
      ]);
      expect(changes.map((event) => (event['data'] as Map)['reason']), [
        'disconnected',
        'registered',
      ]);
    } finally {
      await subscription.cancel();
    }
  });

  test('removing a function revokes its grant and any active stream', () async {
    final app = await connect();
    app.holdStream = true;
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'watch', true);
    final response = await callToolkit(
      'POST',
      '/${Uri.encodeComponent(toolId)}/streamCall',
      {'id': 'removed', 'name': 'watch', 'arguments': <String, Object?>{}},
    );
    final stream = response.readAsString();
    await _until(() => app.heldStreamId != null);
    app.schemaOverride = {
      ..._FakeApp.schema,
      'functions': [(_FakeApp.schema['functions'] as List).first],
    };
    await manager.refresh(bundle);
    expect(manager.apps.single.record.enabledMethods, isEmpty);
    expect(await manager.listTools(all: true), isEmpty);
    expect(await stream, contains('event: ERROR'));
    await _until(() => app.streamCancelled);

    // Reintroducing the function requires fresh user consent.
    app.schemaOverride = null;
    await manager.refresh(bundle);
    expect(manager.apps.single.record.enabledMethods, isEmpty);
    expect(await manager.listTools(all: true), isEmpty);
  });

  test(
    'reconnecting with a removed function does not preserve its grant',
    () async {
      final app = await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'watch', true);
      await app.close();
      await _until(() => !manager.apps.single.online);
      await connect(
        schemaOverride: {
          ..._FakeApp.schema,
          'functions': [(_FakeApp.schema['functions'] as List).first],
        },
      );
      expect(manager.apps.single.record.enabledMethods, isEmpty);
      expect(await manager.listTools(all: true), isEmpty);
    },
  );

  test(
    'loading a changed schema publishes its new availability once',
    () async {
      final app = await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      final events = <EventDto>[];
      final subscription = appKit
          .subscribe(
            token,
            toolEvents: AppKitToolEventSubscription(bundleId: '', all: true),
          )
          .listen(events.add);
      try {
        app.schemaOverride = {
          ..._FakeApp.schema,
          'functions': [(_FakeApp.schema['functions'] as List).last],
        };
        final path = '/${Uri.encodeComponent(toolId)}/load';
        expect((await callToolkit('GET', path)).statusCode, 200);
        await _until(
          () => events.where((event) => event.event == 'appEvent').isNotEmpty,
        );
        final change = jsonDecode(
          events.singleWhere((event) => event.event == 'appEvent').data,
        ) as Map;
        expect(change['type'], AppEventType.toolkitToolUnavailable);
        expect(manager.apps.single.record.enabledMethods, isEmpty);
        expect((await callToolkit('GET', path)).statusCode, 200);
        await Future<void>.delayed(Duration.zero);
        expect(
          events.where((event) => event.event == 'appEvent'),
          hasLength(1),
        );
      } finally {
        await subscription.cancel();
      }
    },
  );

  test(
    'an updated backend keeps grants by bundle id and disables new functions',
    () async {
      final first = await connect();
      await manager.approveIdentity(bundle);
      await manager.setAllMethodsEnabled(bundle, true);
      first.holdStream = true;
      final activeStream = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/streamCall',
        {'id': 'old-stream', 'name': 'watch', 'arguments': <String, Object?>{}},
      );
      final output = activeStream.readAsString();
      await _until(() => first.heldStreamId != null);
      final previous = manager.connectionFor(bundle);
      final schema = Map<String, Object?>.from(_FakeApp.schema)
        ..['functions'] = [
          {'name': 'get', 'description': 'Updated', 'parameters': <Object>[]},
          {'name': 'publish', 'description': 'New', 'parameters': <Object>[]},
        ];
      final updated = await connect(version: '2.0.0', schemaOverride: schema);
      await _until(() {
        final current = manager.connectionFor(bundle);
        return current != null && !identical(current, previous);
      });

      expect(await output, contains('event: ERROR'));
      final record = manager.apps.single.record;
      expect(record.trusted, isTrue);
      expect(record.version, '2.0.0');
      expect(record.enabledMethods, {'get'});
      expect(store.records[bundle]!.enabledMethods, {'get'});
      expect((await manager.listTools(all: true)).single['id'], toolId);

      final loaded = jsonDecode(
        await (await callToolkit(
          'GET',
          '/${Uri.encodeComponent(toolId)}/load',
        )).readAsString(),
      ) as Map;
      expect((loaded['functions'] as List).map((item) => item['name']), [
        'get',
      ]);
      final denied = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/call',
        {
          'id': 'new-function',
          'name': 'publish',
          'arguments': <String, Object?>{},
        },
      );
      expect(await denied.readAsString(), contains('"code":-32003'));
      await manager.setMethodEnabled(bundle, 'publish', true);
      final allowed = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/call',
        {
          'id': 'new-function',
          'name': 'publish',
          'arguments': <String, Object?>{},
        },
      );
      expect(jsonDecode(await allowed.readAsString()), {
        'id': 'new-function',
        'result': {'value': 42},
      });
      expect(manager.connectionFor(bundle)!.session.isClosed, isFalse);
      expect(
        updated.received.where((frame) => frame['operation'] == 'call'),
        isNotEmpty,
      );
    },
  );

  test(
    'an invalid update leaves the existing backend and grants intact',
    () async {
      await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      final previous = manager.connectionFor(bundle);
      await expectLater(
        connect(
          version: '2.0.0',
          schemaOverride: {..._FakeApp.schema, 'functions': 'invalid'},
        ),
        throwsStateError,
      );
      expect(manager.connectionFor(bundle), same(previous));
      expect(manager.apps.single.record.version, '1.0.0');
      expect(manager.apps.single.record.trusted, isTrue);
      expect(manager.apps.single.record.enabledMethods, {'get'});
      expect((await manager.listTools(all: true)).single['id'], toolId);
    },
  );

  test('a different bundle id does not inherit existing grants', () async {
    await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    const otherBundle = 'com.example.other';
    final otherToken = appKit
        .registerBundle(AppBundleDto(bundleId: otherBundle))
        .token;
    final otherSubscription = appKit.subscribe(otherToken).listen((_) {});
    try {
      final other = await _FakeApp.connect(
        registrationServer.port,
        appKitToken: otherToken,
        bundleId: otherBundle,
      );
      apps.add(other);
      await _until(
        () => manager.apps.any(
          (app) => app.record.bundleId == otherBundle && app.online,
        ),
      );
      final otherRecord = manager.apps
          .singleWhere((app) => app.record.bundleId == otherBundle)
          .record;
      expect(otherRecord.trusted, isFalse);
      expect(otherRecord.enabledMethods, isEmpty);
      expect((await manager.listTools(all: true)).map((tool) => tool['id']), [
        toolId,
      ]);
    } finally {
      await otherSubscription.cancel();
    }
  });

  test(
    'replacement reports unavailable when it removes every granted function',
    () async {
      await connect();
      await manager.approveIdentity(bundle);
      await manager.setMethodEnabled(bundle, 'get', true);
      final previous = manager.connectionFor(bundle);
      final events = <EventDto>[];
      final subscription = appKit
          .subscribe(
            token,
            toolEvents: AppKitToolEventSubscription(bundleId: '', all: true),
          )
          .listen(events.add);
      try {
        final schema = Map<String, Object?>.from(_FakeApp.schema)
          ..['functions'] = [
            {
              'name': 'watch',
              'description': 'Updated',
              'parameters': <Object>[],
            },
          ];
        await connect(version: '2.0.0', schemaOverride: schema);
        await _until(() {
          final current = manager.connectionFor(bundle);
          return current != null && !identical(current, previous);
        });
        await _until(() => events.any((event) => event.event == 'appEvent'));
        final event = jsonDecode(
          events.singleWhere((event) => event.event == 'appEvent').data,
        ) as Map;
        expect(event['type'], AppEventType.toolkitToolUnavailable);
        expect((event['data'] as Map)['reason'], 'functionsChanged');
        expect(manager.apps.single.record.trusted, isTrue);
        expect(manager.apps.single.record.enabledMethods, isEmpty);
        expect(await manager.listTools(all: true), isEmpty);
      } finally {
        await subscription.cancel();
      }
    },
  );

  test('a new listener at the registered port only receives an uncredentialed probe', () async {
    final app = await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    final port = app.server.port;
    await app.close();
    final replacement = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
    );
    addTearDown(() => replacement.close(force: true));
    final requests = <String>[];
    replacement.listen((req) async {
      requests.add(req.method);
      expect(req.headers.value('authorization'), isNull);
      expect(await utf8.decoder.bind(req).join(), isEmpty);
      req.response.statusCode = 204;
      req.response.headers.set('x-agentos-proof', 'incorrect');
      await req.response.close();
    });
    final response = await callToolkit(
      'POST',
      '/${Uri.encodeComponent(toolId)}/call',
      {
        'id': 'reuse',
        'name': 'get',
        'arguments': {'value': 'private argument'},
      },
    );
    expect(response.statusCode, 503);
    await _until(() => !manager.apps.single.online);
    expect(requests, isNotEmpty);
    expect(requests, everyElement('HEAD'));
  });

  test('a verified callback cannot redirect or close the connection before dispatch', () async {
    final app = await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    final requestsBefore = app.received
        .where((r) => r['operation'] == 'call')
        .length;
    for (final status in [307, 204]) {
      app.endProofConnection = true;
      app.proofStatus = status;
      final response = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/call',
        {
          'id': 'closed',
          'name': 'get',
          'arguments': {'value': 'private argument'},
        },
      );
      expect(response.statusCode, 503);
    }
    expect(
      app.received.where((r) => r['operation'] == 'call').length,
      requestsBefore,
    );
  });

  test('rejects invalid backend responses and oversized calls', () async {
    final app = await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    app.invalidResponseId = true;
    expect(
      (await callToolkit('POST', '/${Uri.encodeComponent(toolId)}/call', {
        'id': 'expected',
        'name': 'get',
        'arguments': <String, Object?>{},
      })).statusCode,
      502,
    );
    expect(
      (await callToolkit('POST', '/${Uri.encodeComponent(toolId)}/call', {
        'id': 'large',
        'name': 'get',
        'arguments': {'body': 'x' * (1024 * 1024)},
      })).statusCode,
      413,
    );
  });

  test('local transport uses actual connection information', () async {
    await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    final appKit = AppKitService();
    final localToken = appKit
        .registerBundle(AppBundleDto(bundleId: 'com.example.local'))
        .token;
    final handler = ToolKitController(
      client: daemon,
      appKitService: appKit,
      serviceLocator: _Locator(manager),
    ).router.call;
    final noConnection = await handler(
      Request(
        'GET',
        Uri.parse('http://127.0.0.1/${Uri.encodeComponent(toolId)}/load'),
        headers: {'authorization': 'Bearer $localToken'},
      ),
    );
    expect(noConnection.statusCode, 403);
    final server = await shelf_io.serve(
      handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/${Uri.encodeComponent(toolId)}/load',
        ),
      );
      request.headers.set('authorization', 'Bearer $localToken');
      final response = await request.close();
      expect(response.statusCode, 200);
      expect(
        jsonDecode(await utf8.decoder.bind(response).join())['functions'],
        isNotEmpty,
      );
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test(
    'bulk grants require approval and revoke every function and stream',
    () async {
      final app = await connect();
      await expectLater(
        manager.setAllMethodsEnabled(bundle, true),
        throwsA(isA<StateError>()),
      );
      await manager.approveIdentity(bundle);
      await manager.setAllMethodsEnabled(bundle, true);
      expect(manager.apps.single.record.enabledMethods, {'get', 'watch'});
      expect(store.records[bundle]!.enabledMethods, {'get', 'watch'});

      app.holdStream = true;
      final response = await callToolkit(
        'POST',
        '/${Uri.encodeComponent(toolId)}/streamCall',
        {
          'id': 'bulk-active',
          'name': 'watch',
          'arguments': <String, Object?>{},
        },
      );
      final output = response.readAsString();
      await _until(() => app.heldStreamId != null);
      await manager.setAllMethodsEnabled(bundle, false);
      expect(await output, contains('event: ERROR'));
      await _until(() => app.streamCancelled);
      expect(manager.apps.single.record.enabledMethods, isEmpty);
      expect(store.records[bundle]!.enabledMethods, isEmpty);
      expect(await manager.listTools(all: true), isEmpty);

      await manager.setAllMethodsEnabled(bundle, true);
      await app.close();
      await _until(() => !manager.apps.single.online);
      await expectLater(
        manager.setAllMethodsEnabled(bundle, true),
        throwsA(isA<StateError>()),
      );
      await manager.setAllMethodsEnabled(bundle, false);
      expect(manager.apps.single.record.enabledMethods, isEmpty);
    },
  );

  test('revoking a function cancels its active stream', () async {
    final app = await connect();
    app.holdStream = true;
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'watch', true);
    final response = await callToolkit(
      'POST',
      '/${Uri.encodeComponent(toolId)}/streamCall',
      {'id': 'active', 'name': 'watch', 'arguments': <String, Object?>{}},
    );
    final output = response.readAsString();
    await _until(() => app.heldStreamId != null);
    await manager.setMethodEnabled(bundle, 'watch', false);
    expect(await output, contains('event: ERROR'));
    await _until(() => app.streamCancelled);
  });

  test('daemon failure does not hide a currently available app tool', () async {
    await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    daemon.available = false;
    final response = await callToolkit('GET', '/list');
    expect(response.statusCode, 200);
    expect(
      (jsonDecode(await response.readAsString()) as List).single['id'],
      toolId,
    );
  });

  test('disconnected app disappears when daemon is unavailable', () async {
    final app = await connect();
    await manager.approveIdentity(bundle);
    await manager.setMethodEnabled(bundle, 'get', true);
    daemon.available = false;
    expect((await callToolkit('GET', '/list')).statusCode, 200);

    await app.close();
    await _until(() => !manager.apps.single.online);
    final response = await callToolkit('GET', '/list');
    expect(response.statusCode, 200);
    expect(jsonDecode(await response.readAsString()), isEmpty);
  });

  test(
    'a failed provider does not hide daemon tools and preserves daemon failure',
    () async {
      final appKit = AppKitService();
      final localToken = appKit
          .registerInternalToolClient(
            AppBundleDto(bundleId: 'com.example.local'),
          )
          .token;
      final handler = ToolKitController(
        client: daemon,
        appKitService: appKit,
        serviceLocator: _Locator(_FailingProvider()),
      ).router.call;
      Future<Response> list() async => handler(
        Request(
          'GET',
          Uri.parse('http://127.0.0.1/list'),
          headers: {'authorization': 'Bearer $localToken'},
          context: {'shelf.io.connection_info': _LoopbackConnectionInfo()},
        ),
      );
      var response = await list();
      expect(response.statusCode, 200);
      expect(
        (jsonDecode(await response.readAsString()) as List).single['id'],
        'daemon-tool',
      );
      daemon.available = false;
      response = await list();
      expect(response.statusCode, 503);
      expect(await response.readAsString(), '{}');
    },
  );

  test(
    'Rust OpenTool example registers and is callable through ToolKit',
    () async {
      final binary = Platform.environment['AGENTOS_APP_OPENTOOL_TEST_EXAMPLE']!;
      final real = AppOpenToolManager(store: _MemoryStore());
      real.initialize(appKitService: appKit);
      var server = await appKitServer(provider: real);
      final gatewayPort = server.port;
      final process = await Process.start(
        binary,
        const [],
        environment: {'AGENTOS_API_URL': 'http://127.0.0.1:${server.port}'},
      );
      final stderr = <int>[];
      final stderrSub = process.stderr.listen(stderr.addAll);
      final stdoutSub = process.stdout.listen((_) {});
      try {
        try {
          await _until(() => real.apps.any((item) => item.online));
        } on TestFailure {
          fail(
            'Rust App did not register: ${utf8.decode(stderr, allowMalformed: true)}',
          );
        }
        expect(real.apps.single.record.bundleId, bundle);
        await real.approveIdentity(bundle);
        await real.setMethodEnabled(bundle, 'greet', true);
        final toolkitAuth = AppKitService();
        final appToken = toolkitAuth
            .registerBundle(AppBundleDto(bundleId: 'com.example.agent'))
            .token;
        final handler = ToolKitController(
          client: _Daemon(),
          appKitService: toolkitAuth,
          serviceLocator: _Locator(real),
          gatewayPort: 8888,
        ).router.call;
        Future<Response> invoke(String operation) async => await handler(
          Request(
            'POST',
            Uri.parse(
              'http://127.0.0.1/${Uri.encodeComponent(toolId)}/$operation',
            ),
            headers: {
              'authorization': 'Bearer $appToken',
              'content-type': 'application/json',
            },
            context: {'shelf.io.connection_info': _LoopbackConnectionInfo()},
            body: jsonEncode({
              'id': 'rust-call',
              'name': 'greet',
              'arguments': {'name': 'Vitul'},
            }),
          ),
        );
        final call =
            jsonDecode(await (await invoke('call')).readAsString()) as Map;
        expect(call['result'], {'message': 'Hello, Vitul!'});
        final stream = await (await invoke('streamCall')).readAsString();
        expect(
          stream,
          contains('event: DATA\ndata: {"message":"Hello, Vitul!"}'),
        );
        expect(stream, contains('event: DONE'));

        // Restart the real HTTP endpoint without restarting the App process.
        // The App must acquire a fresh subscription and register its HTTP listener again.
        real.replaceAppKitService(null, closePreviousSubscriptions: true);
        await server.close(force: true);
        expect(real.apps.single.online, isFalse);
        expect(await real.listTools(all: true), isEmpty);
        appKit = AppKitService();
        real.replaceAppKitService(appKit);
        server = await appKitServer(port: gatewayPort, provider: real);
        await _until(() => real.apps.single.online);
        expect(real.apps.single.record.enabledMethods, contains('greet'));
        expect((await real.listTools(all: true)).single['id'], toolId);
        final recovered =
            jsonDecode(await (await invoke('call')).readAsString()) as Map;
        expect(recovered['result'], {'message': 'Hello, Vitul!'});

        process.kill();
        await process.exitCode;
        await _until(() => real.apps.single.online == false);
        expect(await real.listTools(all: true), isEmpty);
      } finally {
        process.kill();
        await process.exitCode;
        await stderrSub.cancel();
        await stdoutSub.cancel();
        await server.close(force: true);
        await real.dispose();
        if (stderr.isNotEmpty) {
          // The example logs connection failures but never logs request bodies.
          final log = utf8.decode(stderr, allowMalformed: true);
          expect(log, isNot(contains('Vitul!')));
        }
      }
    },
    skip: Platform.environment['AGENTOS_APP_OPENTOOL_TEST_EXAMPLE'] == null
        ? 'Build and supply the Rust example to run this cross-process test.'
        : false,
  );
}
