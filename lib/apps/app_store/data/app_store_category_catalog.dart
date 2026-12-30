import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/apps_catalog/apps_catalog_models.dart';
import 'app_store_category_icon_palette.dart';

/// App store "Categories" page: app groups consistent with the product plan (id corresponds to app.json / catalog id)
class AppStoreCategoryDef {
  const AppStoreCategoryDef({
    required this.sectionId,
    required this.titleKey,
    required this.icon,
    required this.accent,
    required this.appIds,
    this.englishName,
    this.totalCount = 0,
    this.previewHasMore = false,
  });

  /// Stable id used for scroll positioning
  final String sectionId;
  /// Display text: Chinese category name from the API or an i18n key
  final String titleKey;
  /// English category name from `/agent-store/api/categories`
  final String? englishName;
  final IconData icon;
  final Color accent;
  final List<String> appIds;
  /// Total number of apps this category lists in the store (v2 pagination `total`)
  final int totalCount;
  /// Whether the preview page still has unloaded apps
  final bool previewHasMore;

  String displayTitleForLocale([String? localeCode]) {
    final locale = localeCode ?? Get.locale?.toLanguageTag() ?? 'zh';
    if (!locale.startsWith('zh') &&
        englishName != null &&
        englishName!.trim().isNotEmpty) {
      return englishName!.trim();
    }
    return titleKey.tr;
  }

  /// Resolve an app's [categoryName] into the display name in the current language.
  static String displayNameForAppCategory({
    required String? categoryName,
    required List<AppStoreCategoryDef> categories,
    String? localeCode,
    String fallback = '—',
  }) {
    final raw = categoryName?.trim() ?? '';
    if (raw.isEmpty) return fallback;
    final locale = localeCode ?? Get.locale?.toLanguageTag() ?? 'zh';
    for (final cat in categories) {
      if (cat.titleKey == raw) {
        return cat.displayTitleForLocale(locale);
      }
    }
    return raw;
  }
}

/// "Category template" generated automatically from the `categories` of the server manifest.
///
/// Note: only the UI metadata of categories (icon/accent) is hard-coded here,
/// **which apps each category contains is not hard-coded** (appIds are provided by the server or by categoryName grouping).
///
/// Adding a category: pick a token from [AppStoreCategoryIconPalette.selectableTokens] in [categoryIconBindings]
/// and register the API name or id.
///
/// Resolution order: exact binding -> keyword rules -> bidirectional containment with registered names (such as "news" <-> "news and information") -> default icon.
class AppStoreCategoryCatalog {
  AppStoreCategoryCatalog._();

  /// Category name / manifest id -> icon token (exact binding, takes precedence over keyword inference).
  static const Map<String, AppStoreCategoryIconToken> categoryIconBindings = {
    // -- Common Chinese names from the Agent Store API --
    '效率': AppStoreCategoryIconToken.productivity,
    '内容编辑': AppStoreCategoryIconToken.productivity,
    '内容创作': AppStoreCategoryIconToken.productivity,
    '开发者工具': AppStoreCategoryIconToken.developerTools,
    '开发': AppStoreCategoryIconToken.developerTools,
    '开发工具': AppStoreCategoryIconToken.developerTools,
    '代码': AppStoreCategoryIconToken.developerTools,
    '商务': AppStoreCategoryIconToken.business,
    '图形与设计': AppStoreCategoryIconToken.design,
    '设计': AppStoreCategoryIconToken.design,
    '设计工具': AppStoreCategoryIconToken.design,
    '参考资料': AppStoreCategoryIconToken.reference,
    '新闻资讯': AppStoreCategoryIconToken.news,
    '知识管理': AppStoreCategoryIconToken.knowledge,
    '浏览器': AppStoreCategoryIconToken.browser,
    '工程技术': AppStoreCategoryIconToken.engineering,
    '娱乐': AppStoreCategoryIconToken.entertainment,
    '其他': AppStoreCategoryIconToken.general,
    'claw': AppStoreCategoryIconToken.entertainment,
    'Claw': AppStoreCategoryIconToken.entertainment,
    // —— manifest / slug id ——
    'content-edit': AppStoreCategoryIconToken.productivity,
    'content-creation': AppStoreCategoryIconToken.productivity,
    'knowledge-management': AppStoreCategoryIconToken.knowledge,
    'browser': AppStoreCategoryIconToken.browser,
    'dev-tools': AppStoreCategoryIconToken.developerTools,
    'design-tools': AppStoreCategoryIconToken.design,
    'engineering': AppStoreCategoryIconToken.engineering,
    'entertainment': AppStoreCategoryIconToken.entertainment,
    // -- Additional API categories (new bindings only) --
    '工具': AppStoreCategoryIconToken.tools,
    '教育': AppStoreCategoryIconToken.education,
    '生活方式': AppStoreCategoryIconToken.lifestyle,
    'tools': AppStoreCategoryIconToken.tools,
    'education': AppStoreCategoryIconToken.education,
    'lifestyle': AppStoreCategoryIconToken.lifestyle,
    'Content Creation': AppStoreCategoryIconToken.productivity,
  };

  /// Name keyword -> token (fallback when not matched in [categoryIconBindings])
  static const List<(List<String> keywords, AppStoreCategoryIconToken token)> _keywordRules = [
    (['浏览器', 'browser'], AppStoreCategoryIconToken.browser),
    (['开发', '代码', 'dev', 'code'], AppStoreCategoryIconToken.developerTools),
    (['设计', 'design', '图形'], AppStoreCategoryIconToken.design),
    (['效率', '编辑', '创作', 'content-edit', 'content-creation', 'creation', '任务'], AppStoreCategoryIconToken.productivity),
    (['知识', 'knowledge', '学习'], AppStoreCategoryIconToken.knowledge),
    (['参考', '文档', '资料'], AppStoreCategoryIconToken.reference),
    (['新闻', '资讯', '媒体'], AppStoreCategoryIconToken.news),
    (['商务', '办公', 'business'], AppStoreCategoryIconToken.business),
    (['工程', 'engineering'], AppStoreCategoryIconToken.engineering),
    (['娱乐', 'claw', '音乐'], AppStoreCategoryIconToken.entertainment),
    (['社交', '聊天', 'social'], AppStoreCategoryIconToken.social),
    (['健康', '医疗'], AppStoreCategoryIconToken.health),
    (['购物', '电商'], AppStoreCategoryIconToken.shopping),
    (['生活方式', 'lifestyle'], AppStoreCategoryIconToken.lifestyle),
    (['教育', 'education'], AppStoreCategoryIconToken.education),
    (['工具', 'tools'], AppStoreCategoryIconToken.tools),
  ];

  static AppStoreCategoryIconToken? _tokenForKey(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return null;

    final exact = categoryIconBindings[trimmed];
    if (exact != null) return exact;

    final lower = trimmed.toLowerCase();
    for (final entry in categoryIconBindings.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  static AppStoreCategoryIconToken? _tokenFromKeywords(String name) {
    final lower = name.toLowerCase();
    for (final rule in _keywordRules) {
      for (final kw in rule.$1) {
        if (name.contains(kw) || lower.contains(kw.toLowerCase())) {
          return rule.$2;
        }
      }
    }
    return null;
  }

  /// Bidirectional containment matching among the names / ids registered in [categoryIconBindings].
  ///
  /// For example, when the API adds a "news" category with no exact binding, it can reuse the icon of "news and information" (the latter contains "news").
  /// When several match, take the longest registered name, to avoid "tools" being preferred over a shorter key by mistake.
  static AppStoreCategoryIconToken? _tokenFromBindingLabelOverlap(String label) {
    final name = label.trim();
    if (name.length < 2) return null;

    final lower = name.toLowerCase();
    AppStoreCategoryIconToken? bestToken;
    var bestBoundKeyLen = 0;

    for (final entry in categoryIconBindings.entries) {
      final boundKey = entry.key.trim();
      if (boundKey.isEmpty || boundKey == name) continue;
      // "Other" is too broad and does not take part in overlap inference
      if (boundKey == '其他') continue;

      final boundLower = boundKey.toLowerCase();
      final nameContainsKey =
          boundKey.length >= 2 && (name.contains(boundKey) || lower.contains(boundLower));
      final keyContainsName =
          name.length >= 2 && (boundKey.contains(name) || boundLower.contains(lower));
      if (!nameContainsKey && !keyContainsName) continue;

      if (boundKey.length > bestBoundKeyLen) {
        bestBoundKeyLen = boundKey.length;
        bestToken = entry.value;
      }
    }
    return bestToken;
  }

  static AppStoreCategoryIconToken? _tokenForLabel(String label) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return null;
    return _tokenForKey(trimmed) ??
        _tokenFromKeywords(trimmed) ??
        _tokenFromBindingLabelOverlap(trimmed);
  }

  static (IconData icon, Color accent)? _resolveStyle(AgentStoreCategory category) {
    final name = category.name.trim();
    if (name.isNotEmpty) {
      final byName = _tokenForLabel(name);
      if (byName != null) return AppStoreCategoryIconPalette.resolve(byName);
    }

    final slug = category.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '-').toLowerCase();
    if (slug.isNotEmpty) {
      final byId = _tokenForLabel(slug);
      if (byId != null) return AppStoreCategoryIconPalette.resolve(byId);
      final byRawId = _tokenForLabel(category.id);
      if (byRawId != null) return AppStoreCategoryIconPalette.resolve(byRawId);
    }

    return null;
  }

  /// Generate category definitions from `/agent-store/api/categories` items + appIds grouped by [categoryName].
  static AppStoreCategoryDef buildFromApiCategory(
    AgentStoreCategory category,
    List<String> appIds, {
    int totalCount = 0,
    bool previewHasMore = false,
  }) {
    final style = _resolveStyle(category);
    final fallback = AppStoreCategoryIconPalette.resolve(AppStoreCategoryIconToken.general);
    return AppStoreCategoryDef(
      sectionId: category.id,
      titleKey: category.name,
      englishName: category.englishName,
      icon: style?.$1 ?? fallback.$1,
      accent: style?.$2 ?? fallback.$2,
      appIds: appIds,
      totalCount: totalCount > 0 ? totalCount : appIds.length,
      previewHasMore: previewHasMore,
    );
  }

  /// Generate UI-usable category definitions from the category ids + appIds of the server manifest.
  static AppStoreCategoryDef buildFromServerCategory(String serverCategoryId, List<String> appIds) {
    final token = _tokenForLabel(serverCategoryId);
    if (token == null) {
      final fallback = AppStoreCategoryIconPalette.resolve(AppStoreCategoryIconToken.general);
      return AppStoreCategoryDef(
        sectionId: serverCategoryId,
        titleKey: serverCategoryId,
        icon: fallback.$1,
        accent: fallback.$2,
        appIds: appIds,
      );
    }
    final style = AppStoreCategoryIconPalette.resolve(token);
    final titleKey = _manifestTitleKey(serverCategoryId);
    return AppStoreCategoryDef(
      sectionId: serverCategoryId,
      titleKey: titleKey,
      icon: style.$1,
      accent: style.$2,
      appIds: appIds,
    );
  }

  static String _manifestTitleKey(String serverCategoryId) {
    const keys = {
      'content-edit': 'appCategoryContentEditing',
      'content-creation': 'appCategoryContentCreation',
      'knowledge-management': 'appCategoryKnowledge',
      'browser': 'appCategoryBrowser',
      'dev-tools': 'appCategoryDevelopment',
      'design-tools': 'appCategoryDesign',
      'engineering': 'appCategoryEngineering',
      'entertainment': 'appCategoryEntertainment',
    };
    return keys[serverCategoryId] ?? serverCategoryId;
  }
}
