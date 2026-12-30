import 'dart:io';

import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    show
        HiveStorage,
        ModelRepository,
        RuntimeEnv,
        RuntimeHost,
        RuntimeNotification,
        RuntimeProfile;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

class _TestHost implements RuntimeHost {
  _TestHost(this.dataDir);

  @override
  final String dataDir;

  @override
  List<String> get binSearchPaths => const [];

  @override
  RuntimeProfile get profile => RuntimeProfile.desktop;

  @override
  String? serviceLogDir(String serviceName) => null;

  @override
  Future<String> loadAsset(String key) => throw UnimplementedError();

  @override
  void notify(RuntimeNotification notification) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late String defaultDir;
  late ModelManagerController controller;

  Future<Object?> setting(String key) async =>
      HiveStorage.modelManagerSettingsBox.get(key);

  /// Simulate "a custom cache directory was already persisted before the last launch", and keep the in-memory state consistent with the post-launch state.
  Future<void> seedCustomDir(String dir) async {
    await HiveStorage.modelManagerSettingsBox.putAll(<String, dynamic>{
      'customCacheDirEnabled': true,
      'customCacheDir': dir,
    });
    controller.customCacheDirEnabled.value = true;
    controller.customCacheDir.value = dir;
    ModelRepository.instance.setCustomModelsDirectory(dir);
  }

  /// Dismiss the success notification (snackbar) to avoid leaving a Ticker that is still animating when the test ends
  Future<void> settleSnackbars(WidgetTester tester) async {
    Get.closeAllSnackbars();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  setUpAll(() async {
    tempRoot = await Directory.systemTemp.createTemp('restore_cache_dir_');
    RuntimeEnv.bind(_TestHost(tempRoot.path));
    await HiveStorage.init(tempRoot.path);
    defaultDir = p.join(tempRoot.path, 'models');
  });

  tearDownAll(() async {
    await HiveStorage.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  setUp(() {
    Get.testMode = true;
    controller = ModelManagerController();
    ModelRepository.instance.setCustomModelsDirectory(null);
  });

  tearDown(() async {
    // ignore: invalid_use_of_protected_member
    controller.onClose();
    ModelRepository.instance.setCustomModelsDirectory(null);
    await HiveStorage.modelManagerSettingsBox.clear();
  });

  group('inspectCacheDirForRestore', () {
    test('使用默认目录时返回 null（无需弹窗确认）', () async {
      expect(await controller.inspectCacheDirForRestore(), isNull);
    });

    test('自定义目录恰好等于默认目录时返回 null', () async {
      ModelRepository.instance.setCustomModelsDirectory(defaultDir);
      expect(await controller.inspectCacheDirForRestore(), isNull);
    });

    test('外置存储已断开（目录不可访问）时返回 accessible=false', () async {
      final missing = p.join(tempRoot.path, 'Volumes', 'macos_ex', 'llm_models');
      await seedCustomDir(missing);

      final info = await controller.inspectCacheDirForRestore();

      expect(info, isNotNull);
      expect(info!.currentDir, missing);
      expect(info.defaultDir, defaultDir);
      expect(info.accessible, isFalse);
    });

    test('自定义目录可访问时返回 accessible=true', () async {
      final external = await Directory(p.join(tempRoot.path, 'external_ok'))
          .create(recursive: true);
      await seedCustomDir(external.path);

      final info = await controller.inspectCacheDirForRestore();

      expect(info, isNotNull);
      expect(info!.accessible, isTrue);
    });

    test('UI 上仅是待选目标（未提交）的目录不会被当作当前自定义目录', () async {
      controller.customCacheDir.value = p.join(tempRoot.path, 'only_pending');
      expect(await controller.inspectCacheDirForRestore(), isNull);
    });
  });

  group('restoreDefaultCacheDir', () {
    testWidgets('外置存储已断开时恢复默认：清除持久化配置，重启后不再读取旧目录', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
      final missing = p.join(tempRoot.path, 'Volumes', 'macos_ex', 'llm_models');

      await tester.runAsync(() async {
        await seedCustomDir(missing);
        controller.cacheDirNotAccessible.value = true;

        await controller.restoreDefaultCacheDir();

        // Persistence: what _loadSettings reads on the next launch is exactly this data
        expect(await setting('customCacheDirEnabled'), isFalse);
        expect(await setting('customCacheDir'), '');
        // In-memory and Repository state
        expect(controller.customCacheDirEnabled.value, isFalse);
        expect(controller.customCacheDir.value, '');
        expect(controller.currentCacheDir.value, defaultDir);
        expect(controller.cacheDirNotAccessible.value, isFalse);
        expect(ModelRepository.instance.customModelsDir, isNull);
        expect(await controller.inspectCacheDirForRestore(), isNull);
      });

      await settleSnackbars(tester);
    });

    testWidgets('已是默认目录时只清理残留的旧配置并保存', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));

      await tester.runAsync(() async {
        // Leftover: enabled=false but customCacheDir is still the old path (shown in the UI as the pending target directory)
        await HiveStorage.modelManagerSettingsBox.putAll(<String, dynamic>{
          'customCacheDirEnabled': false,
          'customCacheDir': '/Volumes/stale/llm_models',
        });
        controller.customCacheDir.value = '/Volumes/stale/llm_models';

        await controller.restoreDefaultCacheDir();

        expect(await setting('customCacheDirEnabled'), isFalse);
        expect(await setting('customCacheDir'), '');
        expect(controller.customCacheDir.value, '');
        expect(controller.currentCacheDir.value, defaultDir);
      });

      await settleSnackbars(tester);
    });

    testWidgets('自定义目录可访问且仅切换目录：回到默认目录并清除配置', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
      final external = p.join(tempRoot.path, 'external_switch');

      await tester.runAsync(() async {
        await Directory(external).create(recursive: true);
        await seedCustomDir(external);

        await controller.restoreDefaultCacheDir();

        expect(await setting('customCacheDirEnabled'), isFalse);
        expect(await setting('customCacheDir'), '');
        expect(ModelRepository.instance.customModelsDir, isNull);
        expect(controller.currentCacheDir.value, defaultDir);
        // Only switch the directory, without migrating or deleting the original directory
        expect(await Directory(external).exists(), isTrue);
      });

      await settleSnackbars(tester);
    });
  });
}
