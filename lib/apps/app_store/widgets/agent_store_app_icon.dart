import 'package:flutter/material.dart';

/// Agent Store app icon resource path (shared by the Dock, sidebar, etc.)
const String kAgentStoreIconAsset = 'assets/images/agent_store.png';

/// Agent Store full-bleed icon (the PNG has its own background, so [iconBackground] is no longer overlaid)
class AgentStoreAppIcon extends StatelessWidget {
  const AgentStoreAppIcon({
    super.key,
    required this.size,
    this.borderRadius,
  });

  final double size;
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? size * 0.25;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.asset(
        kAgentStoreIconAsset,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Icon(
          Icons.store_rounded,
          size: size * 0.55,
          color: Colors.white70,
        ),
      ),
    );
  }
}
