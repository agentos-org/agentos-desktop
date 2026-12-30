import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../app_store_colors.dart';
import 'app_store_markdown.dart';

/// App details: Markdown body collapsing, showing "more / collapse" at the bottom when it exceeds [maxLines].
///
/// The collapsed and expanded states use the same Markdown style, with the preview only clipped by height.
/// Whether it can collapse is decided by comparing the actual rendered Markdown height with the collapse limit, to avoid the button showing wrongly from plain-text estimation.
class CollapsibleReleaseNotes extends StatefulWidget {
  const CollapsibleReleaseNotes({
    super.key,
    required this.text,
    required this.expanded,
    required this.onToggle,
    required this.titleColor,
    this.linkColor,
    this.maxLines = 4,
    this.fontSize = 14,
    this.lineHeight = 1.65,
    this.collapsedLineHeight,
    this.toggleAtBottom = true,
  });

  final String text;
  final bool expanded;
  final VoidCallback onToggle;
  final Color titleColor;
  final Color? linkColor;
  final int maxLines;
  final double fontSize;
  final double lineHeight;
  /// Line height of the collapsed preview (used to estimate the clipping height); same as [lineHeight] by default.
  final double? collapsedLineHeight;
  /// When false, "more / collapse" is right-aligned below the body (compact scenarios such as the version history side panel).
  final bool toggleAtBottom;

  @override
  State<CollapsibleReleaseNotes> createState() =>
      _CollapsibleReleaseNotesState();
}

class _CollapsibleReleaseNotesState extends State<CollapsibleReleaseNotes> {
  final GlobalKey _measureKey = GlobalKey();

  bool? _collapsible;
  double _layoutWidth = 0;
  String _measuredText = '';

  double get _previewLineHeight =>
      widget.collapsedLineHeight ?? widget.lineHeight;

  double get _collapsedMaxHeight =>
      widget.maxLines * widget.fontSize * _previewLineHeight;

  @override
  void didUpdateWidget(CollapsibleReleaseNotes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.maxLines != widget.maxLines ||
        oldWidget.fontSize != widget.fontSize ||
        oldWidget.lineHeight != widget.lineHeight ||
        oldWidget.collapsedLineHeight != widget.collapsedLineHeight) {
      _collapsible = null;
      _measuredText = '';
    }
  }

  void _scheduleMeasure(double maxWidth) {
    if (maxWidth <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _measureKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final fullHeight = box.size.height;
      final collapsible = fullHeight > _collapsedMaxHeight + 0.5;
      if (_collapsible != collapsible ||
          _layoutWidth != maxWidth ||
          _measuredText != widget.text) {
        setState(() {
          _collapsible = collapsible;
          _layoutWidth = maxWidth;
          _measuredText = widget.text;
        });
      }
    });
  }

  TextStyle _linkStyle(BuildContext context) {
    final fg = widget.linkColor ??
        AppStoreColors.actionLinkFor(Theme.of(context).brightness);
    return TextStyle(
      fontSize: widget.fontSize,
      height: _previewLineHeight,
      color: fg,
    );
  }

  Widget _toggleLink(BuildContext context, String label) {
    return GestureDetector(
      onTap: widget.onToggle,
      behavior: HitTestBehavior.opaque,
      child: Text(label, style: _linkStyle(context)),
    );
  }

  Widget _markdownBody() {
    return AppStoreMarkdownBody(
      data: widget.text,
      textColor: widget.titleColor,
      fontSize: widget.fontSize,
      lineHeight: widget.lineHeight,
    );
  }

  Widget _collapsedPreview() {
    return AppStoreMarkdownClippedBody(
      data: widget.text,
      textColor: widget.titleColor,
      maxHeight: _collapsedMaxHeight,
      fontSize: widget.fontSize,
      lineHeight: widget.lineHeight,
    );
  }

  Widget _measureLayer(double maxWidth) {
    return Offstage(
      child: SizedBox(
        width: maxWidth,
        child: AppStoreMarkdownBody(
          key: _measureKey,
          data: widget.text,
          textColor: widget.titleColor,
          selectable: false,
          fontSize: widget.fontSize,
          lineHeight: widget.lineHeight,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.text.trim().isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        if (maxW <= 0) return const SizedBox.shrink();

        if (_layoutWidth != maxW || _measuredText != widget.text) {
          _scheduleMeasure(maxW);
        }

        final collapsible = _collapsible ?? false;

        if (!collapsible) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _measureLayer(maxW),
              _markdownBody(),
            ],
          );
        }

        if (widget.toggleAtBottom) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _measureLayer(maxW),
              widget.expanded ? _markdownBody() : _collapsedPreview(),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: _toggleLink(
                  context,
                  widget.expanded
                      ? 'appsDetailShowLess'.tr
                      : 'appsDetailShowMore'.tr,
                ),
              ),
            ],
          );
        }

        if (widget.expanded) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _measureLayer(maxW),
              _markdownBody(),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: _toggleLink(context, 'appsDetailShowLess'.tr),
              ),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _measureLayer(maxW),
            _collapsedPreview(),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: _toggleLink(context, 'appsDetailShowMore'.tr),
            ),
          ],
        );
      },
    );
  }
}
