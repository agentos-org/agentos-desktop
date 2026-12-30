import 'package:agentos_api/agentos_api.dart' show AppOpenToolDeclaration;
import 'package:agentos_runtime/agentos_runtime.dart' show HiveStorage;

import 'app_open_tool_models.dart';

abstract interface class AppOpenToolStore {
  Map<String, AppOpenToolRecord> read();
  Future<void> write(Map<String, AppOpenToolRecord> records);
}

class HiveAppOpenToolStore implements AppOpenToolStore {
  static const _key = 'desktop.appOpenTool.records.v1';

  @override
  Map<String, AppOpenToolRecord> read() {
    if (!HiveStorage.isInitialized) return {};
    final stored = HiveStorage.systemPrefsBox.get(_key);
    if (stored is! Map) return {};
    final records = <String, AppOpenToolRecord>{};
    for (final value in stored.values) {
      if (value is! Map) continue;
      try {
        final record = AppOpenToolRecord.fromJson(value);
        if (AppOpenToolDeclaration.validBundleId(record.bundleId)) {
          records[record.bundleId] = record;
        }
      } on Object {
        // A damaged entry must not enable a method or hide the other Apps.
      }
    }
    return records;
  }

  @override
  Future<void> write(Map<String, AppOpenToolRecord> records) async {
    if (!HiveStorage.isInitialized) {
      throw StateError('App OpenTool settings storage is unavailable.');
    }
    await HiveStorage.systemPrefsBox.put(_key, {
      for (final entry in records.entries) entry.key: entry.value.toJson(),
    });
  }
}
