import 'package:flutter/material.dart';

/// Multi-line ellipsis and tooltip in the edit-description dialog (450ms wait, same as My list name hover).
class EllipsisTooltipText extends StatefulWidget {
  const EllipsisTooltipText({
    super.key,
    required this.text,
    required this.style,
    this.maxLines = 1,
    this.textAlign,
  });

  final String text;
  final TextStyle style;
  final int maxLines;
  final TextAlign? textAlign;

  @override
  State<EllipsisTooltipText> createState() => _EllipsisTooltipTextState();
}

class _EllipsisTooltipTextState extends State<EllipsisTooltipText> {
  bool _overflows = false;

  bool _textOverflows(double maxWidth, TextDirection direction) {
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: widget.maxLines,
      textDirection: direction,
    )..layout(maxWidth: maxWidth);
    if (widget.maxLines <= 1) {
      return painter.didExceedMaxLines || painter.width > maxWidth + 0.5;
    }
    return painter.didExceedMaxLines;
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        var overflows = _overflows;
        if (maxWidth.isFinite && maxWidth > 0) {
          overflows = _textOverflows(maxWidth, direction);
          if (overflows != _overflows) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && overflows != _overflows) {
                setState(() => _overflows = overflows);
              }
            });
          }
        }
        final label = SizedBox(
          width: maxWidth.isFinite && maxWidth > 0 ? maxWidth : null,
          child: Text(
            widget.text,
            maxLines: widget.maxLines,
            overflow: TextOverflow.ellipsis,
            textAlign: widget.textAlign,
            style: widget.style,
          ),
        );
        if (!overflows) return label;
        return Tooltip(
          message: widget.text,
          waitDuration: const Duration(milliseconds: 450),
          child: label,
        );
      },
    );
  }
}