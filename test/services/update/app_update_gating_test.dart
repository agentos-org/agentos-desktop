import 'package:agentos_desktop/services/update/app_update_service.dart';
import 'package:agentos_updater/agentos_updater.dart' as updater;
import 'package:flutter_test/flutter_test.dart';

bool _shouldCheck({
  bool serviceReady = true,
  bool autoCheck = true,
  bool userCheckInFlight = false,
  updater.UpdateStatus status = updater.UpdateStatus.idle,
  bool hasUpdateInfo = false,
}) {
  return AppUpdateService.shouldCheckWhenEnteringAbout(
    serviceReady: serviceReady,
    autoCheck: autoCheck,
    userCheckInFlight: userCheckInFlight,
    status: status,
    hasUpdateInfo: hasUpdateInfo,
  );
}

void main() {
  group('进入「关于」页是否静默检查更新', () {
    test('空闲且开启自动检查：检查', () {
      expect(_shouldCheck(), isTrue);
    });

    test('更新器不可用或关闭了自动检查：不检查', () {
      expect(_shouldCheck(serviceReady: false), isFalse);
      expect(_shouldCheck(autoCheck: false), isFalse);
    });

    test('用户正在手动检查：不重复检查', () {
      expect(_shouldCheck(userCheckInFlight: true), isFalse);
    });

    test('检查本身失败（没有新版本信息）：重新检查', () {
      expect(_shouldCheck(status: updater.UpdateStatus.error), isTrue);
    });

    test('下载阶段失败（已有新版本信息）：留给更新对话框，不检查', () {
      expect(
        _shouldCheck(status: updater.UpdateStatus.error, hasUpdateInfo: true),
        isFalse,
      );
    });

    test('页面已经能反映状态或流程进行中：不检查', () {
      for (final status in [
        updater.UpdateStatus.checking,
        updater.UpdateStatus.upToDate,
        updater.UpdateStatus.available,
        updater.UpdateStatus.downloading,
        updater.UpdateStatus.preparing,
        updater.UpdateStatus.downloaded,
        updater.UpdateStatus.installing,
      ]) {
        expect(_shouldCheck(status: status), isFalse, reason: status.name);
      }
    });

    test('覆盖全部状态：每个 UpdateStatus 都有明确结论（新增状态时需要同步）', () {
      for (final status in updater.UpdateStatus.values) {
        // Should not throw; apart from idle, only an "error without new-version info" triggers a check
        final result = _shouldCheck(status: status);
        expect(
          result,
          status == updater.UpdateStatus.idle ||
              status == updater.UpdateStatus.error,
          reason: status.name,
        );
      }
    });
  });
}
