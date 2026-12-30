import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Paged list footer: loading / can load more / reached the bottom
class CatalogPagedFooter extends StatelessWidget {
  const CatalogPagedFooter({
    super.key,
    required this.loadingMore,
    required this.hasMore,
  });

  final bool loadingMore;
  final bool hasMore;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? Colors.white54 : const Color(0xFF86868B);

    if (loadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: muted),
          ),
        ),
      );
    }
    if (hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: Text(
            'appsCatalogScrollLoadMore'.tr,
            style: TextStyle(fontSize: 12, color: muted),
          ),
        ),
      );
    }
    final lineColor = isDark
        ? Colors.white.withValues(alpha: 0.18)
        : const Color(0xFFD1D1D6);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: FractionallySizedBox(
          widthFactor: 0.8,
          child: Row(
            children: [
              Expanded(
                child: Container(
                  height: 0.5,
                  color: lineColor,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  'appsCatalogListEnd'.tr,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    color: muted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              Expanded(
                child: Container(
                  height: 0.5,
                  color: lineColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
