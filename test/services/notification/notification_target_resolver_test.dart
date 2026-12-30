import 'package:agentos_desktop/apps/_framework/app_info.dart';
import 'package:agentos_desktop/services/notification/notification_target_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const apps = <AppInfo>[
    AppInfo(id: 'agentos-chat', name: 'AgentOS Chat'),
    AppInfo(id: 'harness', name: 'Harness'),
    AppInfo(id: 'bret-browser', name: 'Bret Browser'),
    AppInfo(id: 'cory-text', name: 'Cory Text'),
    AppInfo(
      id: 'custom-notes',
      name: 'Notes',
      appKitBundleId: 'org.example.totallyDifferent',
    ),
  ];

  final resolver = NotificationTargetResolver(appsProvider: () => apps);

  test('explicit appKitBundleId wins over naming rules', () {
    final app = resolver.findAppForBundleId('org.example.totallyDifferent');
    expect(app?.id, 'custom-notes');
  });

  test('first-party alias maps harness bundle id', () {
    final app = resolver.findAppForBundleId('com.litevar.agentosHarness');
    expect(app?.id, 'harness');
  });

  test('normalized suffix matches camelCase bundle id to kebab-case app id', () {
    expect(resolver.findAppForBundleId('com.litevar.bretBrowser')?.id,
        'bret-browser');
    expect(resolver.findAppForBundleId('com.litevar.coryText')?.id,
        'cory-text');
  });

  test('unknown bundle id falls back to the last segment and keeps bundle id',
      () {
    final target = resolver.resolve('com.unknown.vendorApp', sourceType: 'app');
    expect(target.appId, isNull);
    expect(target.appKitBundleId, 'com.unknown.vendorApp');
    expect(target.displayName, 'vendorApp');
  });

  test('resolved app target carries the AppKit bundle id for activation', () {
    final target =
        resolver.resolve('com.litevar.bretBrowser', sourceType: 'app');
    expect(target.appId, 'bret-browser');
    expect(target.appKitBundleId, 'com.litevar.bretBrowser');
  });

  test('system runtime source only brings the main window forward', () {
    final target = resolver.resolve('runtime', sourceType: 'system');
    expect(target.appId, isNull);
    expect(target.appKitBundleId, isNull);
  });

  test('nearby_transfer system source opens the nearby transfer app', () {
    final target = resolver.resolve('nearby_transfer', sourceType: 'system');
    expect(target.appId, 'nearby_transfer');
  });

  test('normalize strips punctuation and lowercases', () {
    expect(NotificationTargetResolver.normalize('Bret-Browser_2'), 'bretbrowser2');
  });
}
