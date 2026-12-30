import 'package:intl/intl.dart';

/// Formats a percentage in 0..100: whole numbers without decimals, otherwise up to two digits
/// with trailing zeros removed (`22.78`, `99.2`, `100`). The `%` sign is not included.
String formatPercentValue(double value) {
  if (!value.isFinite) return '0';
  final clamped = value.clamp(0, 100).toDouble();
  if (clamped == clamped.truncateToDouble()) return clamped.toInt().toString();
  return clamped
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

final DateFormat _dateTimeFormat = DateFormat('yyyy/MM/dd HH:mm');
final DateFormat _dateTimeSecondsFormat = DateFormat('yyyy/MM/dd HH:mm:ss');
final DateFormat _requestDateFormat = DateFormat('yyyy-MM-dd');

/// `2026/12/17 16:33` in the local time zone.
String formatDateTimeMinutes(DateTime value) =>
    _dateTimeFormat.format(value.toLocal());

/// `2026/12/17 16:33:05` in the local time zone.
String formatDateTimeSeconds(DateTime value) =>
    _dateTimeSecondsFormat.format(value.toLocal());

/// `2026-12-17`, the format of the `startDate` / `endDate` query parameters.
String formatRequestDate(DateTime value) =>
    _requestDateFormat.format(value.toLocal());
