import 'package:flutter/material.dart';

import '../app_store_colors.dart';

/// Preset icon tokens for app store "Categories".
///
/// When adding an API / manifest category: pick a token from this enum and register the name or id in
/// [AppStoreCategoryCatalog.categoryIconBindings].
enum AppStoreCategoryIconToken {
  productivity,
  developerTools,
  business,
  design,
  reference,
  news,
  knowledge,
  browser,
  engineering,
  entertainment,
  social,
  utilities,
  health,
  shopping,
  tools,
  education,
  lifestyle,
  general,
}

/// Category icon library: each token corresponds to a fixed [IconData] and accent color.
abstract final class AppStoreCategoryIconPalette {
  AppStoreCategoryIconPalette._();

  static const Map<AppStoreCategoryIconToken, (IconData icon, Color accent)> styles = {
    AppStoreCategoryIconToken.productivity: (Icons.edit_note_rounded, Color(0xFF007AFF)),
    AppStoreCategoryIconToken.developerTools: (Icons.code_rounded, Color(0xFFAF52DE)),
    AppStoreCategoryIconToken.business: (Icons.business_center_outlined, Color(0xFFFF3B30)),
    AppStoreCategoryIconToken.design: (Icons.palette_outlined, Color(0xFFFF2D55)),
    AppStoreCategoryIconToken.reference: (Icons.menu_book_outlined, Color(0xFF5856D6)),
    AppStoreCategoryIconToken.news: (Icons.newspaper_outlined, Color(0xFFFF9500)),
    AppStoreCategoryIconToken.knowledge: (Icons.school_outlined, Color(0xFF5856D6)),
    AppStoreCategoryIconToken.browser: (Icons.public_rounded, AppStoreColors.primary),
    AppStoreCategoryIconToken.engineering: (Icons.precision_manufacturing_outlined, Color(0xFF64D2FF)),
    AppStoreCategoryIconToken.entertainment: (Icons.music_note_rounded, Color(0xFFFFCC00)),
    AppStoreCategoryIconToken.social: (Icons.forum_outlined, Color(0xFF34C759)),
    AppStoreCategoryIconToken.utilities: (Icons.build_outlined, Color(0xFF8E8E93)),
    AppStoreCategoryIconToken.health: (Icons.favorite_outline_rounded, Color(0xFFFF2D55)),
    AppStoreCategoryIconToken.shopping: (Icons.shopping_bag_outlined, Color(0xFFFF9500)),
    AppStoreCategoryIconToken.tools: (Icons.handyman_rounded, Color(0xFF5AC8FA)),
    AppStoreCategoryIconToken.education: (Icons.auto_stories_outlined, Color(0xFF34C759)),
    AppStoreCategoryIconToken.lifestyle: (Icons.spa_outlined, Color(0xFFBF5AF2)),
    AppStoreCategoryIconToken.general: (Icons.apps_outlined, AppStoreColors.primary),
  };

  /// List of selectable icons (docs / a future management UI can iterate over them).
  static const List<AppStoreCategoryIconToken> selectableTokens = [
    AppStoreCategoryIconToken.productivity,
    AppStoreCategoryIconToken.developerTools,
    AppStoreCategoryIconToken.business,
    AppStoreCategoryIconToken.design,
    AppStoreCategoryIconToken.reference,
    AppStoreCategoryIconToken.news,
    AppStoreCategoryIconToken.knowledge,
    AppStoreCategoryIconToken.browser,
    AppStoreCategoryIconToken.engineering,
    AppStoreCategoryIconToken.entertainment,
    AppStoreCategoryIconToken.social,
    AppStoreCategoryIconToken.utilities,
    AppStoreCategoryIconToken.health,
    AppStoreCategoryIconToken.shopping,
    AppStoreCategoryIconToken.tools,
    AppStoreCategoryIconToken.education,
    AppStoreCategoryIconToken.lifestyle,
    AppStoreCategoryIconToken.general,
  ];

  static (IconData icon, Color accent) resolve(AppStoreCategoryIconToken token) {
    return styles[token] ?? styles[AppStoreCategoryIconToken.general]!;
  }
}
