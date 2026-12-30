import 'package:flutter/material.dart';

/// Full-bleed app icon from Flutter assets (no [iconBackground] base color)
Widget buildAppAssetIcon({
  required String assetPath,
  required double size,
  double? borderRadius,
  List<BoxShadow>? boxShadow,
}) {
  final radius = borderRadius ?? size * 0.25;
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      boxShadow: boxShadow,
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.asset(
        assetPath,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Icon(
          Icons.apps,
          size: size * 0.5,
          color: Colors.white70,
        ),
      ),
    ),
  );
}
