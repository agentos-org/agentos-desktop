import 'package:flutter/material.dart';

/// App icon palette (cool colors). Its hues do not intersect with [modelAvatarPalette],
/// guaranteeing that the "app icon" and the "model icon" under the same app are always clearly distinguishable.
const List<MaterialColor> appAvatarPalette = [
  Colors.indigo,
  Colors.blue,
  Colors.lightBlue,
  Colors.cyan,
  Colors.deepPurple,
  Colors.blueGrey,
];

/// Model icon palette (warm colors + green).
const List<MaterialColor> modelAvatarPalette = [
  Colors.orange,
  Colors.deepOrange,
  Colors.pink,
  Colors.red,
  Colors.green,
  Colors.brown,
];

/// Stable hash: `String.hashCode` is not guaranteed to be consistent across runs, and this ensures the same key gets the same color on every launch.
int _stableHash(String key) {
  var hash = 7;
  for (final unit in key.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return hash;
}

List<Color> _gradientOf(List<MaterialColor> palette, String key) {
  final color = palette[_stableHash(key) % palette.length];
  return [color.shade600, color.shade800];
}

/// App icon gradient colors (picked stably by the app group key).
List<Color> appAvatarColors(String key) => _gradientOf(appAvatarPalette, key);

/// Model icon gradient colors (picked stably by the model id).
List<Color> modelAvatarColors(String key) => _gradientOf(modelAvatarPalette, key);

final RegExp _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);
final RegExp _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final RegExp _wide = RegExp(
  r'[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uac00-\ud7af]',
);

bool _startsWithLetter(String word) =>
    RegExp(r'^\p{L}', unicode: true).hasMatch(word);

String _firstChar(String word) => String.fromCharCode(word.runes.first);

bool _startsWithWide(String word) => _wide.hasMatch(_firstChar(word));

/// Extract the letters shown in the icon from the name (at most 2 characters).
///
/// - if the first valid character is a Han character / kana / hangul: take just that one character (each of them is itself a "letter").
/// - otherwise take the first letters of the first two words that "start with a letter" and uppercase them, such as `MLX Model Manager` -> `MM`,
///   `Notes` -> `N`; words starting with a digit do not take part, such as `qwen3-8b-4bit` -> `Q`, `gpt-4o-mini` -> `GM`.
/// - when no word starts with a letter, take the first letter or digit; returns `?` when the name is empty or has no alphanumeric characters.
String avatarInitials(String name) {
  final trimmed = name.trim();
  final firstValid = _letterOrDigit.firstMatch(trimmed);
  if (firstValid == null) return '?';

  final first = firstValid.group(0)!;
  if (_wide.hasMatch(first)) return first;

  final words = trimmed.split(_separators).where((w) => w.isNotEmpty).toList();
  final letterWords = words
      .where((w) => _startsWithLetter(w) && !_startsWithWide(w))
      .take(2)
      .toList();
  if (letterWords.isEmpty) return first.toUpperCase();
  return letterWords.map((w) => _firstChar(w).toUpperCase()).join();
}

/// Name icon of a gradient rounded square + a centered letter.
class NameAvatar extends StatelessWidget {
  /// Name used to extract the letters (app name / model name).
  final String name;
  final double size;
  final double radius;

  /// Gradient colors, see [appAvatarColors] / [modelAvatarColors].
  final List<Color> colors;

  const NameAvatar({
    super.key,
    required this.name,
    required this.size,
    required this.radius,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final initials = avatarInitials(name);
    // A single character is larger and two characters slightly smaller, to avoid overflow.
    final fontSize = initials.runes.length > 1 ? size * 0.34 : size * 0.42;

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Text(
        initials,
        maxLines: 1,
        style: TextStyle(
          color: Colors.white,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: 1,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
