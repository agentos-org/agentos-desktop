import 'package:agentos_api/agentos_api.dart' show AppBundleDto, AppKitService;
import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    show AppModelRecord, ModelStore;
import 'package:flutter_test/flutter_test.dart';

AppModelRecord _record(
  String bundleId,
  String id, {
  String name = '',
  String appName = '',
  bool isDisabled = false,
}) {
  return AppModelRecord(
    id: id,
    name: name.isEmpty ? '$id-name' : name,
    appBundleId: bundleId,
    appName: appName.isEmpty ? bundleId : appName,
    isDisabled: isDisabled,
  );
}

/// ModelStore's change events are an asynchronous broadcast stream; subscribers only finish executing after yielding one round of the microtask queue.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late ModelManagerController controller;
  late AppKitService appKit;

  String registerApp(String bundleId) =>
      appKit.registerBundle(AppBundleDto(bundleId: bundleId)).token;

  setUp(() async {
    final store = ModelStore.instance;
    await store.setAppModels(const []);
    appKit = AppKitService();
    store.watchAppModelSubscriptions(appKit);
    for (final bundleId in ['com.demo', 'com.a', 'com.b']) {
      appKit.subscribe(registerApp(bundleId)).listen((_) {});
    }
    controller = ModelManagerController()..startAppModelsAutoRefresh();
    await _settle();
  });

  tearDown(() async {
    // ignore: invalid_use_of_protected_member
    controller.onClose();
    appKit.closeSubscriptions();
    ModelStore.instance.watchAppModelSubscriptions(null);
    await ModelStore.instance.setAppModels(const []);
  });

  group('外部 App 请求触发应用模型页自动刷新', () {
    test('外部注册模型后，appModels 立即出现该模型', () async {
      expect(controller.appModels, isEmpty);

      await ModelStore.instance.addAppModel(
        _record('com.demo', 'chat-1', appName: 'Demo App'),
      );
      await _settle();

      expect(controller.appModels, hasLength(1));
      final model = controller.appModels.single;
      expect(model.id, 'chat-1');
      expect(model.appName, 'Demo App');
      expect(model.isAppModel, isTrue);
    });

    test('外部修改模型后，appModels 反映最新内容', () async {
      await ModelStore.instance.addAppModel(_record('com.demo', 'chat-1'));
      await _settle();
      expect(controller.appModels.single.name, 'chat-1-name');

      final updated = await ModelStore.instance.updateAppModel(
        'chat-1',
        _record('com.demo', 'chat-1', name: 'renamed'),
      );
      await _settle();

      expect(updated, isTrue);
      expect(controller.appModels, hasLength(1));
      expect(controller.appModels.single.name, 'renamed');
    });

    test('外部启停模型后，appModels 的禁用状态同步', () async {
      await ModelStore.instance.addAppModel(_record('com.demo', 'chat-1'));
      await _settle();
      expect(controller.appModels.single.isDisabled, isFalse);

      await ModelStore.instance.toggleAppModelDisabled('chat-1');
      await _settle();
      expect(controller.appModels.single.isDisabled, isTrue);

      await ModelStore.instance.toggleAppModelDisabled('chat-1');
      await _settle();
      expect(controller.appModels.single.isDisabled, isFalse);
    });

    test('外部注销单个模型后，appModels 移除该模型', () async {
      await ModelStore.instance.addAppModel(_record('com.demo', 'a'));
      await ModelStore.instance.addAppModel(_record('com.demo', 'b'));
      await _settle();
      expect(controller.appModels, hasLength(2));

      await ModelStore.instance.deleteAppModel('a');
      await _settle();

      expect(controller.appModels.map((m) => m.id), ['b']);
    });

    test('按 bundleId 批量清理时，只移除该应用的模型', () async {
      await ModelStore.instance.addAppModel(_record('com.a', 'x'));
      await ModelStore.instance.addAppModel(_record('com.a', 'y'));
      await ModelStore.instance.addAppModel(_record('com.b', 'z'));
      await _settle();
      expect(controller.appModels, hasLength(3));

      final removed = await ModelStore.instance.removeAppModelsByBundleId(
        'com.a',
      );
      await _settle();

      expect(removed, 2);
      expect(controller.appModels.map((m) => m.id), ['z']);
    });

    test('不同应用的模型互不串扰', () async {
      await ModelStore.instance.addAppModel(_record('com.a', 'id-a'));
      await ModelStore.instance.addAppModel(_record('com.b', 'id-b'));
      await _settle();

      await ModelStore.instance.updateAppModel(
        'id-b',
        _record('com.b', 'id-b', name: 'b-renamed'),
      );
      await _settle();

      String nameOf(String id) =>
          controller.appModels.firstWhere((m) => m.id == id).name;
      expect(nameOf('id-a'), 'id-a-name');
      expect(nameOf('id-b'), 'b-renamed');
    });

    test('控制器自身写入（用户切换开关）触发的事件不会造成回环或丢数据', () async {
      await ModelStore.instance.addAppModel(_record('com.demo', 'chat-1'));
      await _settle();

      await controller.toggleAppModelDisabled('chat-1');
      await _settle();

      expect(controller.appModels, hasLength(1));
      expect(controller.appModels.single.isDisabled, isTrue);
      expect(ModelStore.instance.appModels.single.isDisabled, isTrue);
    });
  });

  group('订阅生命周期', () {
    test('only the current App subscription controls model visibility', () async {
      final store = ModelStore.instance;
      final token = registerApp('com.example.app');
      await store.addAppModel(
        _record('com.example.app', 'owned', isDisabled: true),
      );
      await store.addAppModel(_record('com.demo', 'other'));
      await _settle();

      expect(controller.visibleAppModels.map((model) => model.id), ['other']);
      expect(store.availableAppModels.map((model) => model.id), ['other']);

      final first = appKit.subscribe(token).listen((_) {});
      await _settle();
      expect(controller.visibleAppModels.map((model) => model.id), [
        'owned',
        'other',
      ]);

      final current = appKit.subscribe(token).listen((_) {});
      await first.cancel();
      await _settle();
      expect(controller.visibleAppModels.map((model) => model.id), [
        'owned',
        'other',
      ]);

      await current.cancel();
      await _settle();
      expect(controller.visibleAppModels.map((model) => model.id), ['other']);
      expect(store.availableAppModels.map((model) => model.id), ['other']);
      expect(store.appModels.first.id, 'owned');

      final reconnected = appKit.subscribe(token).listen((_) {});
      await _settle();
      final restored = controller.visibleAppModels.first;
      expect(restored.id, 'owned');
      expect(restored.isDisabled, isTrue);
      await reconnected.cancel();
    });

    test('重复调用 startAppModelsAutoRefresh 只保留一个订阅，onClose 后不再响应', () async {
      controller.startAppModelsAutoRefresh();
      controller.startAppModelsAutoRefresh();

      // ignore: invalid_use_of_protected_member
      controller.onClose();

      await ModelStore.instance.addAppModel(_record('com.demo', 'late'));
      await _settle();

      expect(controller.appModels, isEmpty);
    });
  });
}
