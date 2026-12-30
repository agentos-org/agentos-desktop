import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    show AppModelRecord, ModelStore;
import 'package:flutter_test/flutter_test.dart';

AppModelRecord _record(
  String bundleId,
  String id, {
  String appName = '',
  bool isDisabled = false,
}) {
  return AppModelRecord(
    id: id,
    name: '$id-name',
    appBundleId: bundleId,
    appName: appName.isEmpty ? bundleId : appName,
    isDisabled: isDisabled,
  );
}

/// ModelStore's change events are an asynchronous broadcast stream; subscribers only finish executing after yielding one round of the microtask queue.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ModelManagerController controller;

  Future<void> seed(List<AppModelRecord> records) async {
    await ModelStore.instance.setAppModels(records);
    await _settle();
  }

  setUp(() async {
    await ModelStore.instance.setAppModels(const []);
    controller = ModelManagerController()..startAppModelsAutoRefresh();
    await _settle();
  });

  tearDown(() async {
    // ignore: invalid_use_of_protected_member
    controller.onClose();
    await ModelStore.instance.setAppModels(const []);
  });

  group('deleteAppModel', () {
    test('只删除指定 id 的模型，并持久化到 ModelStore', () async {
      await seed([
        _record('com.a', 'a1'),
        _record('com.a', 'a2'),
        _record('com.b', 'b1'),
      ]);

      final removed = await controller.deleteAppModel('a1');
      await _settle();

      expect(removed?.id, 'a1');
      expect(controller.appModels.map((m) => m.id), ['a2', 'b1']);
      expect(ModelStore.instance.appModels.map((m) => m.id), ['a2', 'b1']);
    });

    test('id 不存在时返回 null 且不做任何改动', () async {
      await seed([_record('com.a', 'a1')]);

      final removed = await controller.deleteAppModel('missing');
      await _settle();

      expect(removed, isNull);
      expect(controller.appModels.map((m) => m.id), ['a1']);
      expect(ModelStore.instance.appModels.map((m) => m.id), ['a1']);
    });
  });

  group('deleteAppModelsOfApp', () {
    test('删除整个应用的全部模型，其他应用不受影响', () async {
      await seed([
        _record('com.a', 'a1'),
        _record('com.a', 'a2', isDisabled: true),
        _record('com.b', 'b1'),
      ]);

      final removed = await controller.deleteAppModelsOfApp('com.a');
      await _settle();

      expect(removed.map((m) => m.id), ['a1', 'a2']);
      expect(controller.appModels.map((m) => m.id), ['b1']);
      expect(ModelStore.instance.appModels.map((m) => m.id), ['b1']);
    });

    test('同名但 bundleId 不同的应用按 bundleId 区分，不会被误删', () async {
      await seed([
        _record('com.vendor.one', 'x1', appName: 'Same Name'),
        _record('com.vendor.two', 'y1', appName: 'Same Name'),
      ]);

      await controller.deleteAppModelsOfApp('com.vendor.one');
      await _settle();

      expect(controller.appModels.map((m) => m.id), ['y1']);
    });

    test('应用不存在时返回空列表且不做任何改动', () async {
      await seed([_record('com.a', 'a1')]);

      final removed = await controller.deleteAppModelsOfApp('com.missing');
      await _settle();

      expect(removed, isEmpty);
      expect(controller.appModels.map((m) => m.id), ['a1']);
    });
  });

  group('setAppModelsDisabledOfApp', () {
    test('整体禁用 / 启用指定应用，其他应用不受影响', () async {
      await seed([
        _record('com.a', 'a1'),
        _record('com.a', 'a2', isDisabled: true),
        _record('com.b', 'b1'),
      ]);

      await controller.setAppModelsDisabledOfApp('com.a', true);
      await _settle();

      Map<String, bool> disabledById() => {
            for (final m in ModelStore.instance.appModels) m.id: m.isDisabled,
          };
      expect(disabledById(), {'a1': true, 'a2': true, 'b1': false});
      expect(
        {for (final m in controller.appModels) m.id: m.isDisabled},
        {'a1': true, 'a2': true, 'b1': false},
      );

      await controller.setAppModelsDisabledOfApp('com.a', false);
      await _settle();

      expect(disabledById(), {'a1': false, 'a2': false, 'b1': false});
    });

    test('状态本来就一致时不会触发多余的写入事件', () async {
      await seed([_record('com.a', 'a1')]);

      var events = 0;
      final sub = ModelStore.instance.remoteModelsChanged.listen((_) => events++);
      addTearDown(sub.cancel);

      await controller.setAppModelsDisabledOfApp('com.a', false);
      await _settle();

      expect(events, 0);
    });
  });

  group('折叠状态', () {
    test('toggleAppCollapsed 在折叠 / 展开之间切换，且按应用独立', () {
      expect(controller.isAppCollapsed('com.a'), isFalse);

      controller.toggleAppCollapsed('com.a');
      expect(controller.isAppCollapsed('com.a'), isTrue);
      expect(controller.isAppCollapsed('com.b'), isFalse);

      controller.toggleAppCollapsed('com.a');
      expect(controller.isAppCollapsed('com.a'), isFalse);
    });

    test('外部同步刷新列表不会丢失折叠状态', () async {
      await seed([_record('com.a', 'a1')]);
      controller.toggleAppCollapsed('com.a');

      await ModelStore.instance.addAppModel(_record('com.a', 'a2'));
      await _settle();

      expect(controller.appModels, hasLength(2));
      expect(controller.isAppCollapsed('com.a'), isTrue);
    });
  });

  group('ModelInfo 应用分组', () {
    test('appGroupKey 优先 bundleId，缺失时退回应用名；appLabel 反之', () async {
      await seed([
        _record('com.a', 'a1', appName: 'App A'),
        AppModelRecord(id: 'n1', name: 'n1-name', appBundleId: '', appName: 'Only Name'),
        AppModelRecord(id: 'b1', name: 'b1-name', appBundleId: 'com.only.bundle', appName: ''),
      ]);

      final byId = {for (final m in controller.appModels) m.id: m};
      expect(byId['a1']!.appGroupKey, 'com.a');
      expect(byId['a1']!.appLabel, 'App A');
      expect(byId['n1']!.appGroupKey, 'Only Name');
      expect(byId['n1']!.appLabel, 'Only Name');
      expect(byId['b1']!.appGroupKey, 'com.only.bundle');
      expect(byId['b1']!.appLabel, 'com.only.bundle');
    });
  });
}
