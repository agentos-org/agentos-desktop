import 'package:agentos_desktop/apps/model_manager/widgets/dialogs.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

const _currentDir = '/Volumes/macos_ex/llm_models';
const _defaultDir =
    '/Users/example/Library/Application Support/com.litevar.agentos/models';

/// The opened dialog; [result] completes after the user makes a choice (or closes the dialog).
///
/// It is wrapped in a separate layer because `Future<Future<T>>` gets flattened by await,
/// and returning it directly would make `await _openDialog(...)` wait until the dialog is closed.
class _OpenedDialog {
  _OpenedDialog(this.result);
  final Future<RestoreDefaultCacheDirAction> result;
}

/// Open the "restore default cache directory" dialog.
Future<_OpenedDialog> _openDialog(
  WidgetTester tester, {
  required bool accessible,
  Locale locale = const Locale('zh', 'CN'),
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: locale,
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  );

  final result = ModelManagerDialogs.showRestoreDefaultCacheDirDialog(
    currentDir: _currentDir,
    defaultDir: _defaultDir,
    accessible: accessible,
  );
  await tester.pumpAndSettle();
  return _OpenedDialog(result);
}

void main() {
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  group('目录可访问', () {
    testWidgets('展示当前/默认目录，并提供 取消 / 仅切换目录 / 迁移并切换', (tester) async {
      await _openDialog(tester, accessible: true);

      expect(find.text('恢复默认缓存目录'), findsOneWidget);
      expect(find.text(_currentDir), findsOneWidget);
      expect(find.text(_defaultDir), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('仅切换目录'), findsOneWidget);
      expect(find.text('迁移并切换'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('点击「迁移并切换」返回 migrate', (tester) async {
      final dialog = await _openDialog(tester, accessible: true);
      await tester.tap(find.text('迁移并切换'));
      await tester.pumpAndSettle();
      expect(await dialog.result, RestoreDefaultCacheDirAction.migrate);
    });

    testWidgets('点击「仅切换目录」返回 switchOnly', (tester) async {
      final dialog = await _openDialog(tester, accessible: true);
      await tester.tap(find.text('仅切换目录'));
      await tester.pumpAndSettle();
      expect(await dialog.result, RestoreDefaultCacheDirAction.switchOnly);
    });

    testWidgets('英文界面按钮文案不溢出', (tester) async {
      await _openDialog(
        tester,
        accessible: true,
        locale: const Locale('en', 'US'),
      );

      expect(find.text('Migrate & Switch'), findsOneWidget);
      expect(find.text('Switch Only'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('目录不可访问（外置存储已断开）', () {
    testWidgets('不提供迁移选项，只有 取消 / 恢复默认', (tester) async {
      await _openDialog(tester, accessible: false);

      expect(find.text('迁移并切换'), findsNothing);
      expect(find.text('仅切换目录'), findsNothing);
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('恢复默认'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('点击「恢复默认」返回 switchOnly（不迁移）', (tester) async {
      final dialog = await _openDialog(tester, accessible: false);
      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();
      expect(await dialog.result, RestoreDefaultCacheDirAction.switchOnly);
    });
  });

  testWidgets('点击「取消」返回 cancel', (tester) async {
    final dialog = await _openDialog(tester, accessible: false);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await dialog.result, RestoreDefaultCacheDirAction.cancel);
  });

  testWidgets('点击遮罩关闭等同于取消', (tester) async {
    final dialog = await _openDialog(tester, accessible: true);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(await dialog.result, RestoreDefaultCacheDirAction.cancel);
  });
}
