import 'dart:io';

import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Guards against typos: every `platformGroup*` key used by the model manager exists in both languages.
void main() {
  test('all platformGroup* translation keys used in code exist in zh and en', () {
    final used = <String>{};
    final pattern = RegExp(r"'(platformGroup[A-Za-z0-9]+)'");
    for (final entity in Directory('lib/apps/model_manager').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      for (final match in pattern.allMatches(entity.readAsStringSync())) {
        used.add(match.group(1)!);
      }
    }
    expect(used, isNotEmpty);

    final keys = AppTranslations().keys;
    final zh = keys['zh_CN']!;
    final en = keys['en_US']!;
    expect(used.where((k) => !zh.containsKey(k)), isEmpty, reason: 'missing in zh_CN');
    expect(used.where((k) => !en.containsKey(k)), isEmpty, reason: 'missing in en_US');
  });

  test('zh and en define the same platformGroup* keys', () {
    final keys = AppTranslations().keys;
    final zh = keys['zh_CN']!.keys.where((k) => k.startsWith('platformGroup')).toSet();
    final en = keys['en_US']!.keys.where((k) => k.startsWith('platformGroup')).toSet();
    expect(zh, isNotEmpty);
    expect(zh.difference(en), isEmpty);
    expect(en.difference(zh), isEmpty);
  });
}
