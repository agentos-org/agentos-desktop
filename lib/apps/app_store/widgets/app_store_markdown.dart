import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../app_store_colors.dart';

/// For the collapsed preview: strip Markdown markup and keep readable plain text so [Text.maxLines] can truncate precisely.
String appStoreMarkdownPlainPreview(String markdown) {
  var s = markdown.replaceAll('\r\n', '\n');
  s = s.replaceAll(RegExp(r'^---+\s*$', multiLine: true), '');
  s = s.replaceAllMapped(
    RegExp(r'^#{1,6}\s*(.+)$', multiLine: true),
    (m) => m.group(1)!,
  );
  s = s.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1)!);
  s = s.replaceAllMapped(RegExp(r'__(.+?)__'), (m) => m.group(1)!);
  s = s.replaceAllMapped(RegExp(r'`([^`\n]+)`'), (m) => m.group(1)!);
  s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!);
  s = s.replaceAllMapped(RegExp(r'^\s*[-*+]\s+', multiLine: true), (_) => '• ');
  s = s.replaceAllMapped(RegExp(r'^>\s?', multiLine: true), (_) => '');
  // Keep ordered list numbers (1. 2. ...), so the collapsed preview and the expanded state have the same format.
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

/// Unified style and display component for Markdown text inside the Agent Store.
abstract final class AppStoreMarkdownStyle {
  AppStoreMarkdownStyle._();

  static MarkdownStyleSheet sheet({
    required Color textColor,
    required Color dividerColor,
    required Brightness brightness,
    double fontSize = 14,
    double lineHeight = 1.5,
    bool compact = false,
  }) {
    final quoteBarColor = brightness == Brightness.dark
        ? const Color(0xFF6B7280)
        : const Color(0xFFC9CDD4);
    final compactBlockSpacing = 4.0;
    TextStyle heading(double size, {FontWeight weight = FontWeight.w600}) {
      return TextStyle(
        fontSize: size,
        fontWeight: weight,
        height: lineHeight,
        color: textColor,
      );
    }

    // Progressive font sizes relative to body text: h1 > h2 > h3 > h4 >= h5/h6 >= body
    final h1Size = compact ? fontSize + 2 : fontSize + 6; // 14 → 20
    final h2Size = compact ? fontSize + 1 : fontSize + 4; // 14 → 18
    final h3Size = compact ? fontSize : fontSize + 2; // 14 → 16
    final h4Size = compact ? fontSize : fontSize + 1; // 14 → 15
    final h56Size = fontSize;

    final h1Padding = compact
        ? const EdgeInsets.only(bottom: 2)
        : const EdgeInsets.only(top: 8, bottom: 6);
    final h2Padding = compact
        ? const EdgeInsets.only(bottom: 2)
        : const EdgeInsets.only(top: 6, bottom: 4);
    final h3Padding = compact
        ? const EdgeInsets.only(bottom: 2)
        : const EdgeInsets.only(top: 4, bottom: 4);
    return MarkdownStyleSheet(
      p: TextStyle(fontSize: fontSize, height: lineHeight, color: textColor),
      pPadding: EdgeInsets.zero,
      h1: heading(h1Size, weight: FontWeight.bold),
      h1Padding: h1Padding,
      h2: heading(h2Size, weight: FontWeight.w600),
      h2Padding: h2Padding,
      h3: heading(h3Size),
      h3Padding: h3Padding,
      h4: heading(h4Size),
      h4Padding: EdgeInsets.zero,
      h5: heading(h56Size),
      h5Padding: EdgeInsets.zero,
      h6: heading(h56Size, weight: FontWeight.w500),
      h6Padding: EdgeInsets.zero,
      strong: TextStyle(fontWeight: FontWeight.w600, color: textColor),
      em: TextStyle(fontStyle: FontStyle.italic, color: textColor),
      a: TextStyle(
        fontSize: fontSize,
        height: lineHeight,
        color: textColor,
        decoration: TextDecoration.underline,
      ),
      code: TextStyle(
        fontSize: fontSize - 1,
        height: lineHeight,
        fontFamily: 'monospace',
        color: textColor,
      ),
      codeblockPadding: compact ? EdgeInsets.zero : const EdgeInsets.all(8),
      codeblockDecoration: compact
          ? null
          : BoxDecoration(
              color: textColor.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(6),
            ),
      // Quote: a vertical line on the left + padding, no gray background (aligned with App Store detail text).
      blockquote: TextStyle(
        fontSize: fontSize,
        height: lineHeight,
        color: textColor,
      ),
      blockquotePadding: compact
          ? EdgeInsets.zero
          : const EdgeInsets.only(left: 14),
      blockquoteDecoration: compact
          ? const BoxDecoration()
          : BoxDecoration(
              border: Border(
                left: BorderSide(color: quoteBarColor, width: 3),
              ),
            ),
      listBullet: TextStyle(
        fontSize: fontSize,
        height: lineHeight,
        color: textColor,
      ),
      listIndent: compact ? 16 : 20,
      blockSpacing: compact ? compactBlockSpacing : 8,
      horizontalRuleDecoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: dividerColor,
            width: AppStoreColors.markdownHrThickness,
          ),
        ),
      ),
    );
  }
}

/// Collapsed preview: plain text + [maxLines], for compact scenarios such as cards.
class AppStoreMarkdownLinePreview extends StatelessWidget {
  const AppStoreMarkdownLinePreview({
    super.key,
    required this.data,
    required this.textColor,
    required this.maxLines,
    this.fontSize = 14,
    this.lineHeight = 1.65,
  });

  final String data;
  final Color textColor;
  final int maxLines;
  final double fontSize;
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    final plain = appStoreMarkdownPlainPreview(data);
    if (plain.isEmpty) return const SizedBox.shrink();
    return Text(
      plain,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: fontSize,
        height: lineHeight,
        color: textColor,
      ),
    );
  }

  static bool exceedsMaxLines(
    BuildContext context, {
    required String data,
    required TextStyle style,
    required int maxLines,
    required double maxWidth,
  }) {
    final plain = appStoreMarkdownPlainPreview(data);
    if (plain.isEmpty) return false;
    if (plain.split('\n').length > maxLines) return true;
    final tp = TextPainter(
      text: TextSpan(text: plain, style: style),
      maxLines: maxLines,
      textDirection: Directionality.of(context),
    )..layout(maxWidth: maxWidth);
    return tp.didExceedMaxLines;
  }
}

/// Collapsed preview: the same Markdown style as the expanded state, clipped from the top by [maxHeight].
class AppStoreMarkdownClippedBody extends StatelessWidget {
  const AppStoreMarkdownClippedBody({
    super.key,
    required this.data,
    required this.textColor,
    required this.maxHeight,
    this.fontSize = 14,
    this.lineHeight = 1.5,
    this.compact = false,
  });

  final String data;
  final Color textColor;
  final double maxHeight;
  final double fontSize;
  final double lineHeight;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (data.trim().isEmpty || maxHeight <= 0) {
      return const SizedBox.shrink();
    }
    // No ScrollView: on desktop a scrollbar pops up when focused, but the collapsed state should not scroll anyway.
    return SizedBox(
      height: maxHeight,
      width: double.infinity,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          maxHeight: double.infinity,
          child: AppStoreMarkdownBody(
            data: data,
            textColor: textColor,
            selectable: false,
            fontSize: fontSize,
            lineHeight: lineHeight,
            compact: compact,
          ),
        ),
      ),
    );
  }
}

/// Full Markdown body (detail page, release notes after expanding, etc.).
class AppStoreMarkdownBody extends StatelessWidget {
  const AppStoreMarkdownBody({
    super.key,
    required this.data,
    required this.textColor,
    this.selectable = true,
    this.fontSize = 14,
    this.lineHeight = 1.5,
    this.compact = false,
  });

  final String data;
  final Color textColor;
  final bool selectable;
  final double fontSize;
  final double lineHeight;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (data.trim().isEmpty) return const SizedBox.shrink();
    final dividerColor = AppStoreColors.sectionDividerFor(
      Theme.of(context).brightness,
    );
    final brightness = Theme.of(context).brightness;
    return MarkdownBody(
      data: data,
      selectable: selectable,
      shrinkWrap: true,
      softLineBreak: true,
      styleSheet: AppStoreMarkdownStyle.sheet(
        textColor: textColor,
        dividerColor: dividerColor,
        brightness: brightness,
        fontSize: fontSize,
        lineHeight: lineHeight,
        compact: compact,
      ),
    );
  }
}

/// Markdown preview for cards and similar scenarios: still truncates as plain text; use [AppStoreMarkdownClippedBody] for the collapsed details.
class AppStoreMarkdownPreview extends StatelessWidget {
  const AppStoreMarkdownPreview({
    super.key,
    required this.data,
    required this.textColor,
    this.maxLines = 2,
    this.fontSize = 13,
    this.lineHeight = 1.35,
  });

  final String data;
  final Color textColor;
  final int maxLines;
  final double fontSize;
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    return AppStoreMarkdownLinePreview(
      data: data,
      textColor: textColor,
      maxLines: maxLines,
      fontSize: fontSize,
      lineHeight: lineHeight,
    );
  }
}
