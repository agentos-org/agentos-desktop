/// Money formatting helpers.
///
/// The server sends amounts in "fen" (1/100 yuan). Balances are integers, but consumption values are
/// decimal strings that must not be truncated (e.g. `0.514772` fen), so conversion is done on the
/// decimal string instead of going through `double`.
library;

final RegExp _plainDecimal = RegExp(r'^([+-]?)(\d+)(?:\.(\d+))?$');

/// Currency symbol prefixed by [formatYuan].
const yuanSymbol = '¥';

/// Most fraction digits the record detail lists (spending / savings) show for one amount.
const int detailMaxFractionDigits = 4;

/// Converts an amount in fen to a plain yuan decimal string without symbol.
///
/// Keeps at least two fraction digits and every significant digit beyond that. With
/// [maxFractionDigits] the amount is instead rounded half up to at most that many digits
/// (never fewer than two), e.g. `0.514772` fen with 2 digits -> `0.01`. Zeros that the rounding
/// leaves at the end are dropped again down to two digits (`0.00996` yuan with 4 digits -> `0.01`).
/// When [compactWhole] is true, whole amounts drop the fraction (`10.00` -> `10`).
/// Returns null when [fen] is null or not a number.
String? fenToYuanString(
  Object? fen, {
  bool compactWhole = false,
  int? maxFractionDigits,
}) {
  assert(
    maxFractionDigits == null || maxFractionDigits >= 2,
    'a yuan amount always shows at least two fraction digits',
  );
  final raw = switch (fen) {
    null => null,
    String s => s.trim(),
    num n => n.isFinite ? _numToPlainString(n) : null,
    _ => fen.toString().trim(),
  };
  if (raw == null || raw.isEmpty) return null;

  var match = _plainDecimal.firstMatch(raw);
  if (match == null) {
    // Exponent notation and similar: normalize through double once, then retry.
    final parsed = double.tryParse(raw);
    if (parsed == null || !parsed.isFinite) return null;
    match = _plainDecimal.firstMatch(_numToPlainString(parsed));
    if (match == null) return null;
  }

  final negative = match.group(1) == '-';
  final integerDigits = match.group(2)!;
  final fractionDigits = match.group(3) ?? '';

  // Moving the decimal point two places left over the combined digit string.
  final digits = '$integerDigits$fractionDigits';
  final pointIndex = integerDigits.length - 2;

  String integerPart;
  String fractionPart;
  if (pointIndex <= 0) {
    integerPart = '0';
    fractionPart = '${'0' * -pointIndex}$digits';
  } else {
    integerPart = digits.substring(0, pointIndex);
    fractionPart = digits.substring(pointIndex);
  }

  integerPart = integerPart.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  fractionPart = _trimFraction(fractionPart);

  if (maxFractionDigits != null && fractionPart.length > maxFractionDigits) {
    (integerPart, fractionPart) = _roundHalfUp(
      integerPart,
      fractionPart,
      maxFractionDigits,
    );
    // Rounding can leave zeros at the end (`0.0100`); keep only the significant digits.
    fractionPart = _trimFraction(fractionPart);
  }

  final isZero =
      RegExp(r'^0*$').hasMatch(integerPart) &&
      RegExp(r'^0*$').hasMatch(fractionPart);
  final sign = negative && !isZero ? '-' : '';

  if (compactWhole && RegExp(r'^0*$').hasMatch(fractionPart)) {
    return '$sign$integerPart';
  }
  return '$sign$integerPart.$fractionPart';
}

/// Formats an amount in fen as `¥12.34`. Negative values render as `-¥12.34`.
///
/// [maxFractionDigits] rounds the amount, see [fenToYuanString]. Returns [fallback] when the value
/// cannot be parsed.
String formatYuan(
  Object? fen, {
  bool compactWhole = false,
  int? maxFractionDigits,
  String fallback = '—',
}) {
  final yuan = fenToYuanString(
    fen,
    compactWhole: compactWhole,
    maxFractionDigits: maxFractionDigits,
  );
  if (yuan == null) return fallback;
  if (yuan.startsWith('-')) return '-$yuanSymbol${yuan.substring(1)}';
  return '$yuanSymbol$yuan';
}

/// Drops the zeros at the end of [fraction] and pads it back to the two digits a yuan amount
/// always shows.
String _trimFraction(String fraction) {
  final trimmed = fraction.replaceFirst(RegExp(r'0+$'), '');
  return trimmed.length < 2 ? trimmed.padRight(2, '0') : trimmed;
}

String _numToPlainString(num value) {
  if (value is int) return value.toString();
  final asInt = value.toInt();
  if (value == asInt) return asInt.toString();
  // Avoid exponent notation for very small/large doubles.
  return value.toStringAsFixed(8);
}

/// Rounds the magnitude `integerPart.fractionPart` half up to [digits] fraction digits.
///
/// Works on the digit strings so no precision is lost; a carry may lengthen the integer part
/// (`99.995` -> `100.00`).
(String, String) _roundHalfUp(
  String integerPart,
  String fractionPart,
  int digits,
) {
  final kept = fractionPart.substring(0, digits);
  final roundUp = fractionPart.codeUnitAt(digits) >= 0x35; // '5'
  if (!roundUp) return (integerPart, kept);

  final combined = _incrementDigits('$integerPart$kept');
  final split = combined.length - digits;
  return (combined.substring(0, split), combined.substring(split));
}

/// Adds one to a string of decimal digits, e.g. `0099` -> `0100`, `999` -> `1000`.
String _incrementDigits(String digits) {
  final out = digits.codeUnits.toList();
  for (var i = out.length - 1; i >= 0; i--) {
    if (out[i] == 0x39) {
      out[i] = 0x30;
    } else {
      out[i]++;
      return String.fromCharCodes(out);
    }
  }
  return '1${String.fromCharCodes(out)}';
}

final RegExp _typedYuan = RegExp(r'^\+?(\d+)(?:\.(\d{0,2}))?$');

/// Parses a yuan amount typed by the user into fen.
///
/// Accepts digits with an optional fraction of at most two digits (`12`, `12.5`, `12.`, `+3.40`),
/// the same input the web console accepts. Returns null for anything else: empty text, a sign other
/// than a leading `+`, more than two fraction digits or non-digit characters. The result is a
/// [BigInt] so a huge input can be range-checked by the caller instead of overflowing.
BigInt? parseYuanToFen(String input) {
  final match = _typedYuan.firstMatch(input.trim());
  if (match == null) return null;
  final yuan = BigInt.parse(match.group(1)!);
  final fen = BigInt.parse((match.group(2) ?? '').padRight(2, '0'));
  return yuan * BigInt.from(100) + fen;
}

// ---------------------------------------------------------------------------
// Exact decimal arithmetic on plain decimal strings
// ---------------------------------------------------------------------------

/// A plain decimal as an integer count of `10^-scale` units.
typedef _Scaled = ({BigInt units, int scale});

_Scaled? _toScaled(String raw) {
  final match = _plainDecimal.firstMatch(raw.trim());
  if (match == null) return null;
  final fraction = match.group(3) ?? '';
  final units = BigInt.parse('${match.group(2)}$fraction');
  return (units: match.group(1) == '-' ? -units : units, scale: fraction.length);
}

BigInt _unitsAtScale(_Scaled value, int scale) =>
    value.units * BigInt.from(10).pow(scale - value.scale);

/// Renders [units] (a count of `10^-scale` units) without exponent and without trailing zeros.
String _fromScaled(BigInt units, int scale) {
  if (units == BigInt.zero) return '0';
  final sign = units.isNegative ? '-' : '';
  var digits = units.abs().toString();
  if (scale == 0) return '$sign$digits';
  digits = digits.padLeft(scale + 1, '0');
  final integerPart = digits.substring(0, digits.length - scale);
  final fractionPart = digits
      .substring(digits.length - scale)
      .replaceFirst(RegExp(r'0+$'), '');
  return fractionPart.isEmpty
      ? '$sign$integerPart'
      : '$sign$integerPart.$fractionPart';
}

/// Exact sum of plain decimal strings such as `0.514772` (no floating point involved).
///
/// The result has no trailing fraction zeros (`0.1 + 0.2` -> `0.3`, `1 + 2` -> `3`). Returns null
/// when any value is not a plain decimal number; an empty [values] sums to `0`.
String? sumDecimalStrings(Iterable<String> values) {
  final parsed = <_Scaled>[];
  for (final value in values) {
    final scaled = _toScaled(value);
    if (scaled == null) return null;
    parsed.add(scaled);
  }
  var scale = 0;
  for (final scaled in parsed) {
    if (scaled.scale > scale) scale = scaled.scale;
  }
  var total = BigInt.zero;
  for (final scaled in parsed) {
    total += _unitsAtScale(scaled, scale);
  }
  return _fromScaled(total, scale);
}

/// Exact `minuend - subtrahend` of plain decimal strings; the result may be negative.
///
/// Returns null when either value is not a plain decimal number.
String? subtractDecimalStrings(String minuend, String subtrahend) {
  final left = _toScaled(minuend);
  final right = _toScaled(subtrahend);
  if (left == null || right == null) return null;
  final scale = left.scale > right.scale ? left.scale : right.scale;
  return _fromScaled(
    _unitsAtScale(left, scale) - _unitsAtScale(right, scale),
    scale,
  );
}

/// Whether [value] is a plain decimal number equal to zero (`0`, `0.00`, `-0`).
///
/// Anything that is not a plain decimal number (including an empty string) is not zero.
bool isZeroDecimalString(String value) => _toScaled(value)?.units == BigInt.zero;
