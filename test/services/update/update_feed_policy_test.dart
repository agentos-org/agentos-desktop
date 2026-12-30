import 'package:agentos_desktop/services/update/update_config.dart';
import 'package:flutter_test/flutter_test.dart';

bool _enabled({
  bool debugMode = false,
  bool officialBuild = false,
  bool customServer = false,
  String? editionServerBase,
}) {
  return UpdateConfig.resolveFeedEnabled(
    debugMode: debugMode,
    officialBuild: officialBuild,
    customServer: customServer,
    editionServerBase: editionServerBase,
  );
}

void main() {
  group('是否启用更新源 (官方更新源只给官方构建)', () {
    test('fork / 贡献者自己构建的 release 包：不启用', () {
      expect(_enabled(), isFalse);
    });

    test('官方发布构建：启用', () {
      expect(_enabled(officialBuild: true), isTrue);
    });

    test('Debug 构建：即使带官方标记也不启用', () {
      expect(_enabled(debugMode: true), isFalse);
      expect(_enabled(debugMode: true, officialBuild: true), isFalse);
    });

    test('用户显式配置的自定义更新服务器：任何构建都启用', () {
      expect(_enabled(customServer: true), isTrue);
      expect(_enabled(customServer: true, debugMode: true), isTrue);
    });

    test('下游 edition 自带更新源：release 构建启用, Debug 构建不启用', () {
      expect(_enabled(editionServerBase: 'https://example.com/update'), isTrue);
      expect(
        _enabled(editionServerBase: 'https://example.com/update', debugMode: true),
        isFalse,
      );
    });

    test('edition 的更新源为空串：视为未配置', () {
      expect(_enabled(editionServerBase: ''), isFalse);
    });
  });

  test('未带 AGENTOS_OFFICIAL_BUILD 编译参数时, 测试进程不是官方构建', () {
    // The flag is a compile-time constant, only the release scripts pass it
    expect(UpdateConfig.officialBuild, isFalse);
  });
}
