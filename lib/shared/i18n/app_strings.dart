import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:get/get.dart';


enum AppLocale {
  system,
  zh,
  en,
}

Locale _appLocaleToLocale(AppLocale l) {
  switch (l) {
    case AppLocale.zh:
      return const Locale('zh', 'CN');
    case AppLocale.en:
      return const Locale('en', 'US');
    case AppLocale.system:
      return _resolveSystemFlutterLocale();
  }
}

Locale _resolveSystemFlutterLocale() {
  final systemLocale = ui.PlatformDispatcher.instance.locale;
  if (systemLocale.languageCode == 'zh') return const Locale('zh', 'CN');
  return const Locale('en', 'US');
}

AppLocale _resolveSystemLocale() {
  final systemLocale = ui.PlatformDispatcher.instance.locale;
  if (systemLocale.languageCode == 'zh') return AppLocale.zh;
  if (systemLocale.languageCode == 'en') return AppLocale.en;
  return AppLocale.en;
}

class LocaleController extends GetxController {
  final Rx<AppLocale> locale;

  LocaleController(AppLocale initial) : locale = initial.obs;

  AppLocale get effectiveLocale {
    if (locale.value == AppLocale.system) return _resolveSystemLocale();
    return locale.value;
  }

  void setLocale(AppLocale l) {
    locale.value = l;
    Get.updateLocale(_appLocaleToLocale(l));
  }

  String get displayName {
    switch (locale.value) {
      case AppLocale.system:
        return 'followSystem'.tr;
      case AppLocale.zh:
        return '中文';
      case AppLocale.en:
        return 'English';
    }
  }
}
