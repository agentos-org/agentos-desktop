import 'dart:convert';
import 'dart:io';

import 'package:agentos_desktop/services/opentool/opentool_daemon_facade.dart';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opentool_daemon/opentool_daemon_client.dart' show ToolDto;

void main() {
  ToolDto tool(String id, {String status = 'running'}) => ToolDto(
    id: id,
    alias: id,
    host: '127.0.0.1',
    port: 3000,
    status: status,
    serverId: 'server-1',
  );

  group('selectReadyToolCandidate', () {
    test('accepts the running Tool reused by the daemon', () {
      final reused = tool('existing-tool');

      expect(
        OpenToolDaemonFacade.selectReadyToolCandidate(
          tools: [reused],
          serverId: 'server-1',
          existingToolIds: {'existing-tool'},
        ),
        same(reused),
      );
    });

    test('prefers a newly-created running Tool', () {
      final reused = tool('existing-tool');
      final created = tool('new-tool');

      expect(
        OpenToolDaemonFacade.selectReadyToolCandidate(
          tools: [reused, created],
          serverId: 'server-1',
          existingToolIds: {'existing-tool'},
        ),
        same(created),
      );
    });

    test('does not accept a Tool that is not running', () {
      expect(
        OpenToolDaemonFacade.selectReadyToolCandidate(
          tools: [tool('stopped-tool', status: 'stopped')],
          serverId: 'server-1',
          existingToolIds: {'stopped-tool'},
        ),
        isNull,
      );
    });
  });

  group('validateImportPlatform', () {
    test('reports an actionable error for a Windows bundle on macOS', () async {
      final temp = await Directory.systemTemp.createTemp(
        'opentool_platform_test_',
      );
      addTearDown(() => temp.delete(recursive: true));
      final bundle = File('${temp.path}/windows-server.ots');
      final manifest = utf8.encode(
        jsonEncode({
          'name': 'windows-server',
          'os': 'windows',
          'cpuArch': 'x64',
        }),
      );
      final archive = Archive()
        ..addFile(ArchiveFile('Opentoolfile.json', manifest.length, manifest));
      await bundle.writeAsBytes(ZipEncoder().encode(archive));

      await expectLater(
        OpenToolDaemonFacade.validateImportPlatform(
          bundle.path,
          operatingSystem: 'macos',
          cpuArchitecture: 'arm64',
        ),
        throwsA(
          isA<OpenToolOperationError>()
              .having((error) => error.code, 'code', 'PLATFORM_MISMATCH')
              .having(
                (error) => error.message,
                'message',
                contains('windows-x64'),
              ),
        ),
      );
    });

    test('allows a bundle built for the current platform', () async {
      final temp = await Directory.systemTemp.createTemp(
        'opentool_platform_test_',
      );
      addTearDown(() => temp.delete(recursive: true));
      final bundle = File('${temp.path}/macos-server.ots');
      final manifest = utf8.encode(
        jsonEncode({'name': 'macos-server', 'os': 'macos', 'cpuArch': 'arm64'}),
      );
      final archive = Archive()
        ..addFile(ArchiveFile('Opentoolfile.json', manifest.length, manifest));
      await bundle.writeAsBytes(ZipEncoder().encode(archive));

      await OpenToolDaemonFacade.validateImportPlatform(
        bundle.path,
        operatingSystem: 'macos',
        cpuArchitecture: 'arm64',
      );
    });
  });
}
