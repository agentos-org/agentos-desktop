import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/finance/finance_models.dart';
import 'settings_card.dart';

/// Localized name of a pay-as-you-go strategy.
String payAsYouGoStrategyName(PayAsYouGoStrategy strategy) {
  return switch (strategy) {
    PayAsYouGoStrategy.off => 'acctPaygOff'.tr,
    PayAsYouGoStrategy.temporary => 'acctPaygTemporary'.tr,
    PayAsYouGoStrategy.persistent => 'acctPaygPersistent'.tr,
    PayAsYouGoStrategy.priority => 'acctPaygPriority'.tr,
    PayAsYouGoStrategy.mixed => 'acctPaygMixed'.tr,
  };
}

/// Localized one-paragraph explanation of a pay-as-you-go strategy.
String payAsYouGoStrategyDescription(PayAsYouGoStrategy strategy) {
  return switch (strategy) {
    PayAsYouGoStrategy.off => 'acctPaygOffDesc'.tr,
    PayAsYouGoStrategy.temporary => 'acctPaygTemporaryDesc'.tr,
    PayAsYouGoStrategy.persistent => 'acctPaygPersistentDesc'.tr,
    PayAsYouGoStrategy.priority => 'acctPaygPriorityDesc'.tr,
    PayAsYouGoStrategy.mixed => 'acctPaygMixedDesc'.tr,
  };
}

/// Accent color distinguishing the strategies at a glance.
///
/// Matches the web settings panel: `persistent` and `mixed` share the blue tone.
Color payAsYouGoStrategyColor(PayAsYouGoStrategy strategy) {
  return switch (strategy) {
    PayAsYouGoStrategy.off => const Color(0xFF8E8E93),
    PayAsYouGoStrategy.temporary => SettingsPalette.orange,
    PayAsYouGoStrategy.persistent => SettingsPalette.blue,
    PayAsYouGoStrategy.priority => const Color(0xFF5856D6),
    PayAsYouGoStrategy.mixed => SettingsPalette.blue,
  };
}
