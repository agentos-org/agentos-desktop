import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agentos_desktop/services/opentool/opentool_builtin_sync.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

void main() {
  test('validates and reconciles canonical manifest', () async {
    final root = await Directory.systemTemp.createTemp('opentool-builtin-');
    addTearDown(() => root.delete(recursive: true));
    final ots = File(p.join(root.path, 'demo', 'darwin-arm64', 'server.ots'));
    await ots.parent.create(recursive: true);
    await ots.writeAsBytes([1, 2, 3, 4]);
    final digest = 'sha256:${sha256.convert(await ots.readAsBytes())}';
    await File(p.join(root.path, 'manifest.json')).writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'bundleFamily': 'agentos-desktop',
        'bundleId': 'agentos-desktop@test-darwin-arm64',
        'items': [
          {
            'key': 'demo',
            'path': 'demo/darwin-arm64/server.ots',
            'digest': digest,
            'size': 4,
          },
        ],
      }),
    );
    final transport = _ReconcileClient();
    final sync = OpenToolBuiltinSync(
      dataDir: root.path,
      manifestDirFinder: () async => root.path,
      clientFactory: () => transport,
    );

    expect(await sync.sync(), isTrue);
    final body = jsonDecode(transport.body!) as Map<String, dynamic>;
    expect(body['items'], hasLength(1));
    expect(body['items'][0]['expectedDigest'], digest);
    expect(
      File(p.join(root.path, 'opentool', 'host-token')).existsSync(),
      isTrue,
    );
  });

  test('accepts an empty desired state', () async {
    final root = await Directory.systemTemp.createTemp('opentool-empty-');
    addTearDown(() => root.delete(recursive: true));
    await File(p.join(root.path, 'manifest.json')).writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'bundleFamily': 'agentos-desktop',
        'bundleId': 'agentos-desktop@test-darwin-arm64',
        'items': <Object>[],
      }),
    );
    final transport = _ReconcileClient();
    final sync = OpenToolBuiltinSync(
      dataDir: root.path,
      manifestDirFinder: () async => root.path,
      clientFactory: () => transport,
    );
    expect(await sync.sync(), isTrue);
    expect((jsonDecode(transport.body!) as Map)['items'], isEmpty);
  });

  test('prefers the manifest for the current bundle platform', () async {
    final root = await Directory.systemTemp.createTemp('opentool-platform-');
    addTearDown(() => root.delete(recursive: true));
    final ots = File(p.join(root.path, 'demo', 'windows-x64', 'server.ots'));
    await ots.parent.create(recursive: true);
    await ots.writeAsBytes([1, 2, 3, 4]);
    final digest = 'sha256:${sha256.convert(await ots.readAsBytes())}';
    await File(p.join(root.path, 'manifest.json')).writeAsString('{invalid');
    await File(p.join(root.path, 'manifest.windows-x64.json')).writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'bundleFamily': 'agentos-desktop',
        'bundleId': 'agentos-desktop@test-windows-x64',
        'items': [
          {
            'key': 'demo',
            'path': 'demo/windows-x64/server.ots',
            'digest': digest,
            'size': 4,
          },
        ],
      }),
    );
    final transport = _ReconcileClient();
    final sync = OpenToolBuiltinSync(
      dataDir: root.path,
      manifestDirFinder: () async => root.path,
      clientFactory: () => transport,
      platformKey: 'windows-x64',
    );

    expect(await sync.sync(), isTrue);
    final body = jsonDecode(transport.body!) as Map<String, dynamic>;
    expect(body['bundleId'], 'agentos-desktop@test-windows-x64');
    expect(body['items'][0]['path'], ots.path);
  });

  test('rejects a legacy manifest for another platform', () async {
    final root = await Directory.systemTemp.createTemp(
      'opentool-wrong-platform-',
    );
    addTearDown(() => root.delete(recursive: true));
    await File(p.join(root.path, 'manifest.json')).writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'bundleFamily': 'agentos-desktop',
        'bundleId': 'agentos-desktop@test-darwin-arm64',
        'items': <Object>[],
      }),
    );
    final transport = _ReconcileClient();
    final sync = OpenToolBuiltinSync(
      dataDir: root.path,
      manifestDirFinder: () async => root.path,
      clientFactory: () => transport,
      platformKey: 'windows-x64',
    );

    expect(await sync.sync(), isFalse);
    expect(transport.body, isNull);
  });

  test(
    'reuses validated digests while bundle file stats are unchanged',
    () async {
      final root = await Directory.systemTemp.createTemp('opentool-cache-');
      addTearDown(() => root.delete(recursive: true));
      final ots = File(p.join(root.path, 'demo', 'darwin-arm64', 'server.ots'));
      await ots.parent.create(recursive: true);
      await ots.writeAsBytes([1, 2, 3, 4]);
      final digest = 'sha256:${sha256.convert(await ots.readAsBytes())}';
      await File(p.join(root.path, 'manifest.json')).writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'bundleFamily': 'agentos-desktop',
          'bundleId': 'agentos-desktop@test-darwin-arm64',
          'items': [
            {
              'key': 'demo',
              'path': 'demo/darwin-arm64/server.ots',
              'digest': digest,
              'size': 4,
            },
          ],
        }),
      );
      var digestReads = 0;
      final sync = OpenToolBuiltinSync(
        dataDir: root.path,
        manifestDirFinder: () async => root.path,
        clientFactory: _ReconcileClient.new,
        digestReader: (file) async {
          digestReads++;
          return 'sha256:${sha256.convert(await file.readAsBytes())}';
        },
      );

      expect(await sync.sync(), isTrue);
      expect(await sync.sync(), isTrue);
      expect(digestReads, 1);

      await ots.setLastModified(
        (await ots.lastModified()).add(const Duration(seconds: 1)),
      );
      expect(await sync.sync(), isTrue);
      expect(digestReads, 2);
    },
  );

  test('rejects traversal and mismatched artifact metadata', () async {
    final root = await Directory.systemTemp.createTemp('opentool-invalid-');
    addTearDown(() => root.delete(recursive: true));
    await File(p.join(root.path, 'manifest.json')).writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'bundleFamily': 'agentos-desktop',
        'bundleId': 'agentos-desktop@test-darwin-arm64',
        'items': [
          {
            'key': 'escape',
            'path': '../server.ots',
            'digest':
                'sha256:0000000000000000000000000000000000000000000000000000000000000000',
            'size': 1,
          },
        ],
      }),
    );
    final transport = _ReconcileClient();
    final sync = OpenToolBuiltinSync(
      dataDir: root.path,
      manifestDirFinder: () async => root.path,
      clientFactory: () => transport,
    );
    expect(await sync.sync(), isFalse);
    expect(transport.body, isNull);
  });

  test('coordinates concurrent calls and retries failure', () async {
    var runs = 0;
    final first = Completer<bool>();
    final coordinator = OpenToolBuiltinSyncCoordinator(() {
      runs++;
      return runs == 1 ? first.future : Future.value(true);
    });
    final a = coordinator.ensure();
    final b = coordinator.ensure();
    expect(runs, 1);
    first.complete(false);
    await Future.wait([a, b]);
    await coordinator.ensure();
    expect(runs, 2);
  });
}

class _ReconcileClient extends http.BaseClient {
  String? body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    body = await request.finalize().bytesToString();
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"failed":[],"servers":[]}')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}
