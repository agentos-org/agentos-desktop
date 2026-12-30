import 'package:agentos_desktop/services/system/bundled_app_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BundledAppService.parseManifestIds', () {
    test('keeps third-party apps and system apps apart', () {
      final ids = BundledAppService.parseManifestIds({
        'version': 1,
        'apps': ['agentos-chat', 'cory-text'],
        'systemApps': ['agentos-pet'],
      });
      expect(ids.apps, ['agentos-chat', 'cory-text']);
      expect(ids.systemApps, ['agentos-pet']);
    });

    test('a manifest without systemApps has no system apps', () {
      final ids = BundledAppService.parseManifestIds({
        'apps': ['agentos-chat'],
      });
      expect(ids.apps, ['agentos-chat']);
      expect(ids.systemApps, isEmpty);
    });

    test('ignores malformed entries', () {
      final ids = BundledAppService.parseManifestIds({
        'apps': ['a', 1, null],
        'systemApps': 'agentos-pet',
      });
      expect(ids.apps, ['a']);
      expect(ids.systemApps, isEmpty);
    });
  });

  group('bundledPackageStampChanged', () {
    test('a sandbox copy without a recorded stamp is applied from the package', () {
      expect(bundledPackageStampChanged(null, '100-1'), isTrue);
      expect(bundledPackageStampChanged('', '100-1'), isTrue);
      expect(bundledPackageStampChanged('  \n', '100-1'), isTrue);
    });

    test('a different package (new install or upgrade of Desktop) is applied once', () {
      expect(bundledPackageStampChanged('100-1', '100-2'), isTrue);
      expect(bundledPackageStampChanged('100-1', '200-1'), isTrue);
    });

    test('the same installation is not applied again', () {
      expect(bundledPackageStampChanged('100-1', '100-1'), isFalse);
      expect(bundledPackageStampChanged('100-1\n', '100-1'), isFalse);
    });
  });

  group('bundledAssetInstallNeeded', () {
    test('still installs a missing copy or an older version', () {
      expect(
        bundledAssetInstallNeeded(targetExists: false, installedVersion: '1.0.0', assetVersion: '1.0.0'),
        isTrue,
      );
      expect(
        bundledAssetInstallNeeded(targetExists: true, installedVersion: '0.1.0', assetVersion: '0.1.1'),
        isTrue,
      );
    });

    test('the version alone does not replace an equal or newer copy (only system apps add the package stamp)', () {
      expect(
        bundledAssetInstallNeeded(targetExists: true, installedVersion: '0.1.0', assetVersion: '0.1.0'),
        isFalse,
      );
      expect(
        bundledAssetInstallNeeded(targetExists: true, installedVersion: '0.2.0', assetVersion: '0.1.0'),
        isFalse,
      );
    });
  });
}
