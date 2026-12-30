import 'dart:io';

import 'package:agentos_desktop/services/apps_catalog/catalog_install_directory_swap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late Logger logger;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('catalog_swap_');
    logger = Logger('catalog_install_directory_swap_test');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Future<({String liveRoot, String stagingRoot, String backupRoot})> _layout() async {
    final liveRoot = p.join(tempRoot.path, 'app');
    final stagingRoot = p.join(tempRoot.path, 'app.catalog_staging');
    final backupRoot = p.join(tempRoot.path, 'app.catalog_prev');
    await Directory(liveRoot).create(recursive: true);
    await Directory(stagingRoot).create(recursive: true);
    await File(p.join(liveRoot, 'app.json')).writeAsString('{"id":"old"}');
    return (liveRoot: liveRoot, stagingRoot: stagingRoot, backupRoot: backupRoot);
  }

  test('commitCatalogStagingSwap accepts macOS .app directory as staged binary', () async {
    final dirs = await _layout();
    const relative = 'darwin-arm64/Free Models.app';
    final stagedApp = Directory(p.join(dirs.stagingRoot, relative));
    await stagedApp.create(recursive: true);
    await File(p.join(stagedApp.path, 'Contents')).writeAsString('bundle');
    await File(p.join(dirs.stagingRoot, 'app.json')).writeAsString(
      '{"platforms":{"darwin-arm64":"$relative"}}',
    );

    final installed = await commitCatalogStagingSwap(
      logger: logger,
      liveRoot: dirs.liveRoot,
      stagingRoot: dirs.stagingRoot,
      backupRoot: dirs.backupRoot,
      expectedInstalledRelative: relative,
    );

    expect(installed, p.join(dirs.liveRoot, relative));
    expect(await catalogInstallPathExists(installed!), isTrue);
    expect(await Directory(dirs.liveRoot).exists(), isTrue);
    expect(await Directory(dirs.stagingRoot).exists(), isFalse);
  });

  test('commitCatalogStagingSwap accepts a regular file binary', () async {
    final dirs = await _layout();
    const relative = 'linux-x64/demo';
    final stagedFile = File(p.join(dirs.stagingRoot, relative));
    await stagedFile.parent.create(recursive: true);
    await stagedFile.writeAsString('elf');

    final installed = await commitCatalogStagingSwap(
      logger: logger,
      liveRoot: dirs.liveRoot,
      stagingRoot: dirs.stagingRoot,
      backupRoot: dirs.backupRoot,
      expectedInstalledRelative: relative,
    );

    expect(installed, p.join(dirs.liveRoot, relative));
    expect(await File(installed!).exists(), isTrue);
  });

  test('commitCatalogStagingSwap fails when staged binary is missing', () async {
    final dirs = await _layout();

    final installed = await commitCatalogStagingSwap(
      logger: logger,
      liveRoot: dirs.liveRoot,
      stagingRoot: dirs.stagingRoot,
      backupRoot: dirs.backupRoot,
      expectedInstalledRelative: 'darwin-arm64/Free Models.app',
    );

    expect(installed, isNull);
    expect(await Directory(dirs.liveRoot).exists(), isTrue);
    expect(await File(p.join(dirs.liveRoot, 'app.json')).readAsString(), '{"id":"old"}');
  });

  test('resolveCatalogBinaryRelativeInRoot reads .app from app.json', () async {
    final installRoot = p.join(tempRoot.path, 'staging');
    const relative = 'darwin-arm64/Free Models.app';
    await Directory(p.join(installRoot, relative)).create(recursive: true);
    await File(p.join(installRoot, 'app.json')).writeAsString(
      '{"platforms":{"darwin-arm64":"$relative"}}',
    );

    final resolved = await resolveCatalogBinaryRelativeInRoot(
      installRoot: installRoot,
      platformKey: 'darwin-arm64',
      logger: logger,
    );

    expect(p.normalize(resolved!), p.normalize(relative));
  });
}
