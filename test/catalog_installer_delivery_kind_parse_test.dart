import 'package:flutter_test/flutter_test.dart';

import 'package:agentos_desktop/services/apps_catalog/apps_catalog_api_client.dart';
import 'package:agentos_desktop/services/apps_catalog/shared/catalog_installer_delivery_kind.dart';

void main() {
  test('v2 list item with MAC NATIVE_INSTALLER', () {
    final json = <String, dynamic>{
      'id': '2120099226692657154',
      'name': 'fan22',
      'platforms': [
        {
          'platform': 'MAC',
          'installerDeliveryKind': 'NATIVE_INSTALLER',
          'latestVersion': '1.0.1',
          'status': 'PUBLISHED',
          'installerAssetKey': 'https://example.com/a.dmg',
        },
        {
          'platform': 'WINDOWS',
          'installerDeliveryKind': 'PACKAGE',
        },
      ],
    };
    final app = AppsCatalogApiClient.catalogRemoteAppFromListJson(json);
    expect(app.installerDeliveryKind, CatalogInstallerDeliveryKind.nativeInstaller);
    expect(app.isNativeInstallerDelivery, isTrue);
  });
}
