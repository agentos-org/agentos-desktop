import 'package:agentos_desktop/apps/opentool/opentool_error_localization.dart';
import 'package:agentos_desktop/services/opentool/opentool_daemon_facade.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  setUpAll(() {
    Get.addTranslations(AppTranslations().keys);
  });

  test('localizes concise Tool deletion errors in Chinese', () async {
    await Get.updateLocale(const Locale('zh', 'CN'));

    expect(
      localizedOpenToolError(
        const OpenToolOperationError(
          code: 'TOOL_STOP_TIMEOUT',
          message: 'technical detail',
        ),
      ),
      'Tool 停止超时，请重试',
    );
    expect(
      localizedOpenToolError(
        const OpenToolOperationError(
          code: 'TOOL_DELETE_LOCKED',
          message: 'technical detail',
        ),
      ),
      'Tool 文件被占用，请关闭相关进程后重试',
    );
  });

  test('localizes concise Tool deletion errors in English', () async {
    await Get.updateLocale(const Locale('en', 'US'));

    expect(
      localizedOpenToolError(
        const OpenToolOperationError(
          code: 'TOOL_STOP_TIMEOUT',
          message: 'technical detail',
        ),
      ),
      'Tool stop timed out. Retry.',
    );
    expect(
      localizedOpenToolError(
        const OpenToolOperationError(
          code: 'TOOL_DELETE_LOCKED',
          message: 'technical detail',
        ),
      ),
      'Tool files are in use. Close the related process and retry.',
    );
  });

  test('uses a safe generic message for unknown errors', () async {
    await Get.updateLocale(const Locale('en', 'US'));

    expect(
      localizedOpenToolError(
        const OpenToolOperationError(
          code: 'UNKNOWN_ERROR',
          message: 'sensitive technical detail',
        ),
      ),
      'OpenTool operation failed',
    );
  });
}
