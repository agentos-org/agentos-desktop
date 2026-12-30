import 'dart:io';
import 'package:flutter/material.dart';

/// Height of the simulated window title bar (consistent with [WindowTitleBar])
const double kWindowTitleBarHeight = 36;

/// Window title bar component
/// Contains the window control buttons and the title
/// macOS: buttons on the left, round traffic-light style
/// Windows: buttons on the right, square Windows style
class WindowTitleBar extends StatelessWidget {
  final String title;
  final bool isFocused;
  final VoidCallback onClose;
  final VoidCallback onMinimize;
  final VoidCallback onMaximize;
  final VoidCallback onDragStart;
  final Function(Offset delta) onDrag;
  final VoidCallback onDragEnd;
  final VoidCallback onDoubleTap;

  const WindowTitleBar({
    super.key,
    required this.title,
    required this.isFocused,
    required this.onClose,
    required this.onMinimize,
    required this.onMaximize,
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    required this.onDoubleTap,
  });

  static bool get _isWindows => Platform.isWindows;

  @override
  Widget build(BuildContext context) {
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDarkTheme
        ? (isFocused
            ? const Color(0xFF1C2022)
            : const Color(0xFF1C2022))
        : (isFocused
            ? const Color(0xFFF5F5F7)
            : const Color(0xFFE8E8E8));
    final titleColor = isDarkTheme
        ? (isFocused ? Colors.white : Colors.white70)
        : (isFocused
            ? const Color(0xFF1D1D1F)
            : const Color(0xFF8E8E93));

    return GestureDetector(
      onPanStart: (_) => onDragStart(),
      onPanUpdate: (details) => onDrag(details.delta),
      onPanEnd: (_) => onDragEnd(),
      onDoubleTap: onDoubleTap,
      child: Container(
        height: kWindowTitleBarHeight,
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(10),
            topRight: Radius.circular(10),
          ),
        ),
        child: _isWindows
            ? _buildWindowsLayout(titleColor)
            : _buildMacOSLayout(titleColor),
      ),
    );
  }

  Widget _buildMacOSLayout(Color titleColor) {
    return Row(
      children: [
        const SizedBox(width: 12),
        _MacWindowControlButton(
          color: const Color(0xFFFF5F57),
          hoverColor: const Color(0xFFFF3B30),
          icon: Icons.close,
          onTap: onClose,
          isFocused: isFocused,
        ),
        const SizedBox(width: 8),
        _MacWindowControlButton(
          color: const Color(0xFFFFBD2E),
          hoverColor: const Color(0xFFFF9500),
          icon: Icons.remove,
          onTap: onMinimize,
          isFocused: isFocused,
        ),
        const SizedBox(width: 8),
        _MacWindowControlButton(
          color: const Color(0xFF28C840),
          hoverColor: const Color(0xFF34C759),
          icon: Icons.crop_square,
          onTap: onMaximize,
          isFocused: isFocused,
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: titleColor,
            ),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 80),
      ],
    );
  }

  Widget _buildWindowsLayout(Color titleColor) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Center(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: titleColor,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _WinWindowControlButton(
                icon: Icons.remove,
                onTap: onMinimize,
                isFocused: isFocused,
              ),
              _WinWindowControlButton(
                icon: Icons.crop_square,
                onTap: onMaximize,
                isFocused: isFocused,
              ),
              _WinWindowControlButton(
                icon: Icons.close,
                onTap: onClose,
                isFocused: isFocused,
                isClose: true,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// macOS style window control buttons (round traffic lights)
class _MacWindowControlButton extends StatefulWidget {
  final Color color;
  final Color hoverColor;
  final IconData icon;
  final VoidCallback onTap;
  final bool isFocused;

  const _MacWindowControlButton({
    required this.color,
    required this.hoverColor,
    required this.icon,
    required this.onTap,
    required this.isFocused,
  });

  @override
  State<_MacWindowControlButton> createState() => _MacWindowControlButtonState();
}

class _MacWindowControlButtonState extends State<_MacWindowControlButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: widget.isFocused
                ? (_isHovered ? widget.hoverColor : widget.color)
                : const Color(0xFFD4D4D4),
            shape: BoxShape.circle,
            border: Border.all(
              color: widget.isFocused
                  ? widget.color.withValues(alpha: 0.3)
                  : Colors.grey.withValues(alpha: 0.3),
              width: 0.5,
            ),
          ),
          child: _isHovered && widget.isFocused
              ? Icon(
                  widget.icon,
                  size: 8,
                  color: Colors.black.withValues(alpha: 0.6),
                )
              : null,
        ),
      ),
    );
  }
}

/// Windows style window control buttons (square, highlighted on hover)
class _WinWindowControlButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool isFocused;
  final bool isClose;

  const _WinWindowControlButton({
    required this.icon,
    required this.onTap,
    required this.isFocused,
    this.isClose = false,
  });

  @override
  State<_WinWindowControlButton> createState() => _WinWindowControlButtonState();
}

class _WinWindowControlButtonState extends State<_WinWindowControlButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = widget.isFocused
        ? (isDark ? Colors.white : const Color(0xFF1D1D1F))
        : (isDark ? Colors.white54 : const Color(0xFF8E8E93));

    Color hoverBg;
    Color hoverIconColor;
    if (widget.isClose) {
      hoverBg = const Color(0xFFE81123);
      hoverIconColor = Colors.white;
    } else {
      hoverBg = isDark
          ? Colors.white.withValues(alpha: 0.1)
          : Colors.black.withValues(alpha: 0.06);
      hoverIconColor = iconColor;
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          width: 46,
          height: 36,
          decoration: BoxDecoration(
            color: _isHovered ? hoverBg : Colors.transparent,
            borderRadius: widget.isClose
                ? const BorderRadius.only(topRight: Radius.circular(10))
                : null,
          ),
          child: Icon(
            widget.icon,
            size: 16,
            color: _isHovered ? hoverIconColor : iconColor,
          ),
        ),
      ),
    );
  }
}

