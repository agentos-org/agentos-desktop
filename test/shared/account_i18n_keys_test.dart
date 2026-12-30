import 'dart:io';

import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Guards against typos: every `acct*` key used by the account page must exist in both languages.
void main() {
  test('all acct* translation keys used in code exist in zh and en', () {
    final used = <String>{};
    final pattern = RegExp(r"'(acct[A-Za-z0-9]+)'");
    for (final root in ['lib/apps/settings', 'lib/services/finance']) {
      for (final entity in Directory(root).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        for (final match in pattern.allMatches(entity.readAsStringSync())) {
          used.add(match.group(1)!);
        }
      }
    }
    expect(used, isNotEmpty);

    final keys = AppTranslations().keys;
    final zh = keys['zh_CN']!;
    final en = keys['en_US']!;
    expect(used.where((k) => !zh.containsKey(k)), isEmpty, reason: 'missing in zh_CN');
    expect(used.where((k) => !en.containsKey(k)), isEmpty, reason: 'missing in en_US');
  });

  test('zh and en define the same acct* keys', () {
    final keys = AppTranslations().keys;
    final zh = keys['zh_CN']!.keys.where((k) => k.startsWith('acct')).toSet();
    final en = keys['en_US']!.keys.where((k) => k.startsWith('acct')).toSet();
    expect(zh.difference(en), isEmpty);
    expect(en.difference(zh), isEmpty);
  });

  test('placeholders are the same in both languages', () {
    final keys = AppTranslations().keys;
    final zh = keys['zh_CN']!;
    final en = keys['en_US']!;
    final placeholder = RegExp(r'@[a-zA-Z]+');
    for (final key in zh.keys.where((k) => k.startsWith('acct'))) {
      final zhHolders = placeholder.allMatches(zh[key]!).map((m) => m.group(0)).toSet();
      final enHolders = placeholder.allMatches(en[key]!).map((m) => m.group(0)).toSet();
      expect(zhHolders, enHolders, reason: key);
    }
  });
}
