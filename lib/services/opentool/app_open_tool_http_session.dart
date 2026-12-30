import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agentos_api/agentos_api.dart';
import 'package:crypto/crypto.dart';

/// A registration is bound to its AppKit subscription by the manager. Every
/// outbound TCP connection additionally proves possession of its callback key.
class AppOpenToolHttpSession {
  AppOpenToolHttpSession({
    required int port,
    required String basePath,
    required this._callbackKey,
    required this.onDisconnected,
  }) : _base = Uri(
         scheme: 'http',
         host: '127.0.0.1',
         port: port,
         path: basePath.endsWith('/') ? basePath : '$basePath/',
       );

  static const _maxClients = 32;
  final Uri _base;
  final String _callbackKey;
  final void Function(AppOpenToolHttpSession) onDisconnected;
  final _clients = <HttpClient, String?>{};
  final _streamDeadlines = <HttpClient, Timer>{};
  final _random = Random.secure();
  Timer? _heartbeat;
  bool _closed = false;
  bool get isClosed => _closed;

  void watchHealth(Duration interval) {
    // Schedule the next probe after this one completes.
    _heartbeat = Timer(interval, () async {
      try {
        if (_clients.length < _maxClients) await checkVersion();
        if (!isClosed) watchHealth(interval);
      } catch (_) {
        close();
      }
    });
  }

  Future<void> checkVersion() async {
    final result = await request(
      'version',
      timeout: const Duration(seconds: 5),
    );
    if (result.status != 200 ||
        result.body is! Map ||
        (result.body as Map)['version'] is! String) {
      throw const AppOpenToolBackendException('Invalid OpenTool version.');
    }
  }

  HttpClient _client(String? method) {
    if (isClosed || _clients.length >= _maxClients) {
      throw const AppOpenToolBackendException(
        'App backend is unavailable or busy.',
      );
    }
    var connected = false;
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = const Duration(seconds: 3);
    client.maxConnectionsPerHost = 1;
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      // Never let HttpClient reconnect between proof and dispatch. A new
      // listener at the same port must not see the bearer or request body.
      if (connected) {
        throw const SocketException('Callback connection changed.');
      }
      connected = true;
      return Socket.startConnect(InternetAddress.loopbackIPv4, _base.port);
    };
    _clients[client] = method;
    return client;
  }

  void _release(HttpClient client) {
    _streamDeadlines.remove(client)?.cancel();
    _clients.remove(client);
    client.close(force: true);
  }

  Future<HttpClientResponse> _send(
    HttpClient client,
    String operation,
    Map<String, Object?>? body,
  ) async {
    final nonce = List.generate(
      32,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final probe = await client.openUrl('HEAD', _base.resolve('version'));
    probe.followRedirects = false;
    probe.headers.set('x-agentos-challenge', nonce);
    final proof = await probe.close();
    final expected = Hmac(
      sha256,
      ascii.encode(_callbackKey),
    ).convert(ascii.encode(nonce)).toString();
    if (proof.statusCode != 204 ||
        proof.headers.value('x-agentos-proof') != expected ||
        !proof.persistentConnection) {
      throw const AppOpenToolBackendException(
        'App callback verification failed.',
      );
    }
    await proof.drain<void>();
    final request = await client.openUrl(
      body == null ? 'GET' : 'POST',
      _base.resolve(operation),
    );
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer $_callbackKey',
    );
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    return request.close();
  }

  Future<AppOpenToolBackendResponse> request(
    String operation, {
    Map<String, Object?>? body,
    String? method,
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final client = _client(method);
    try {
      return await (() async {
        final response = await _send(client, operation, body);
        if (response.statusCode != 200) {
          return AppOpenToolBackendResponse(status: response.statusCode);
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 16 * 1024 * 1024) {
            throw const FormatException('Oversized OpenTool response.');
          }
          bytes.add(chunk);
        }
        return AppOpenToolBackendResponse(
          status: 200,
          body: jsonDecode(utf8.decode(bytes.takeBytes())),
        );
      })().timeout(timeout);
    } finally {
      _release(client);
    }
  }

  Future<AppOpenToolBackendStream> streamRequest(
    Map<String, Object?> body, {
    required String method,
  }) async {
    final client = _client(method);
    try {
      final response = await _send(
        client,
        'streamCall',
        body,
      ).timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) {
        _release(client);
        return AppOpenToolBackendStream(
          response: AppOpenToolBackendResponse(status: response.statusCode),
          events: const Stream.empty(),
        );
      }
      if (response.headers.contentType?.mimeType != 'text/event-stream') {
        throw const HttpException('Expected an OpenTool SSE response.');
      }
      _streamDeadlines[client] = Timer(
        const Duration(minutes: 30),
        () => _release(client),
      );
      return AppOpenToolBackendStream(
        response: AppOpenToolBackendResponse(status: 200),
        events: _events(response, client),
      );
    } catch (_) {
      _release(client);
      rethrow;
    }
  }

  Stream<Map<String, dynamic>> _events(
    HttpClientResponse response,
    HttpClient client,
  ) async* {
    final line = BytesBuilder();
    var event = '';
    final data = <String>[];
    var eventSize = 0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 90))) {
        var start = 0;
        for (var i = 0; i < chunk.length; i++) {
          if (++eventSize > 1024 * 1024) {
            throw const FormatException('Oversized OpenTool event.');
          }
          if (chunk[i] != 10) continue;
          line.add(chunk.sublist(start, i));
          start = i + 1;
          final value = utf8
              .decode(line.takeBytes())
              .replaceFirst(RegExp(r'\r$'), '');
          if (value.isEmpty) {
            if (data.isNotEmpty) {
              final payload = jsonDecode(data.join('\n'));
              if (payload is! Map<String, dynamic>) {
                throw const FormatException('Invalid OpenTool event.');
              }
              yield {'event': event, 'data': payload};
            }
            eventSize = 0;
            event = '';
            data.clear();
          } else if (value.startsWith('event:')) {
            event = value.substring(6).trim();
          } else if (value.startsWith('data:')) {
            data.add(value.substring(5).trimLeft());
          }
        }
        line.add(chunk.sublist(start));
      }
    } finally {
      _release(client);
    }
  }

  void cancelMethod(String method) {
    for (final entry in _clients.entries.toList()) {
      if (entry.value == method) _release(entry.key);
    }
  }

  void close() {
    if (isClosed) return;
    _closed = true;
    _heartbeat?.cancel();
    for (final client in _clients.keys.toList()) {
      _release(client);
    }
    onDisconnected(this);
  }
}
