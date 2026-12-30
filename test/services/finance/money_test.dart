import 'package:agentos_desktop/services/finance/finance_format.dart';
import 'package:agentos_desktop/services/finance/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatYuan', () {
    test('formats integer fen with two decimals', () {
      expect(formatYuan(2310), '¥23.10');
      expect(formatYuan(1310), '¥13.10');
      expect(formatYuan(485), '¥4.85');
      expect(formatYuan(5), '¥0.05');
      expect(formatYuan(0), '¥0.00');
      expect(formatYuan(100), '¥1.00');
    });

    test('keeps every significant digit of decimal strings', () {
      expect(formatYuan('0.514772'), '¥0.00514772');
      expect(formatYuan('507.8502348'), '¥5.078502348');
      expect(formatYuan('0.84387225'), '¥0.0084387225');
      expect(formatYuan('100.50'), '¥1.005');
      expect(formatYuan('1.50'), '¥0.015');
    });

    test('drops the fraction of whole amounts when compactWhole is set', () {
      expect(formatYuan(1000, compactWhole: true), '¥10');
      expect(formatYuan(0, compactWhole: true), '¥0');
      expect(formatYuan(1050, compactWhole: true), '¥10.50');
    });

    test('renders negative values with the sign before the symbol', () {
      expect(formatYuan(-250), '-¥2.50');
      expect(formatYuan('-0'), '¥0.00');
    });

    test('returns the fallback for unparsable input', () {
      expect(formatYuan(null), '—');
      expect(formatYuan('abc'), '—');
      expect(formatYuan(''), '—');
      expect(formatYuan(double.nan), '—');
      expect(formatYuan(null, fallback: '-'), '-');
    });

    test('handles exponent notation and doubles', () {
      expect(formatYuan('1e3'), '¥10.00');
      expect(formatYuan(1000.0), '¥10.00');
      expect(formatYuan('1e400'), '—');
    });

    test('strips leading zeros', () {
      expect(formatYuan('007'), '¥0.07');
      expect(formatYuan('00010000'), '¥100.00');
    });
  });

  group('formatYuan with maxFractionDigits: 2', () {
    String two(Object? fen) => formatYuan(fen, maxFractionDigits: 2);

    test('rounds long decimal strings to two decimals', () {
      expect(two('0.514772'), '¥0.01');
      expect(two('507.8502348'), '¥5.08');
      expect(two('0.84387225'), '¥0.01');
      expect(two('123456789.1234567'), '¥1234567.89');
    });

    test('rounds half up and rounds down below the half', () {
      expect(two('0.4'), '¥0.00');
      expect(two('0.49999'), '¥0.00');
      expect(two('0.5'), '¥0.01');
      expect(two('150.04'), '¥1.50');
      expect(two('150.05'), '¥1.50', reason: 'only the digit after the cut decides');
      expect(two('150.5'), '¥1.51');
    });

    test('carries into the integer part', () {
      expect(two('99.5'), '¥1.00');
      expect(two('999.5'), '¥10.00');
      expect(two('9999.5'), '¥100.00');
      expect(two('0.5'), '¥0.01');
    });

    test('leaves amounts that already fit untouched', () {
      expect(two(1310), '¥13.10');
      expect(two('1310'), '¥13.10');
      expect(two('5.5'), '¥0.06');
      expect(two('105'), '¥1.05');
      expect(two(0), '¥0.00');
    });

    test('does not show a minus sign for amounts that round to zero', () {
      expect(two('-0.4'), '¥0.00');
      expect(two('-0.5'), '-¥0.01');
      expect(two(-250), '-¥2.50');
    });

    test('combines with compactWhole', () {
      expect(formatYuan('100.4', compactWhole: true, maxFractionDigits: 2), '¥1');
      expect(formatYuan('150', compactWhole: true, maxFractionDigits: 2), '¥1.50');
    });

    test('keeps more digits when asked for more', () {
      expect(formatYuan('0.514772', maxFractionDigits: 4), '¥0.0051');
      expect(formatYuan('0.514772', maxFractionDigits: 5), '¥0.00515');
    });

    test('still returns the fallback for unparsable input', () {
      expect(two(null), '—');
      expect(two('abc'), '—');
    });
  });

  group('formatYuan with detailMaxFractionDigits', () {
    String detail(Object? fen) =>
        formatYuan(fen, maxFractionDigits: detailMaxFractionDigits);

    test('shows at most four fraction digits', () {
      expect(detailMaxFractionDigits, 4);
      expect(detail('0.582624'), '¥0.0058');
      expect(detail('0.064736'), '¥0.0006');
      expect(detail('0.338247'), '¥0.0034');
      expect(detail('0.514772'), '¥0.0051');
      expect(detail('507.8502348'), '¥5.0785');
    });

    test('keeps amounts that already fit untouched', () {
      expect(detail(2310), '¥23.10');
      expect(detail('0'), '¥0.00');
      expect(detail('5.5'), '¥0.055');
      expect(detail('100.5'), '¥1.005');
      expect(detail('0.5'), '¥0.005');
      expect(detail('0.15'), '¥0.0015');
    });

    test('drops zeros that the rounding leaves at the end', () {
      expect(detail('0.996'), '¥0.01');
      expect(detail('0.9996'), '¥0.01');
      expect(detail('150.004'), '¥1.50');
      expect(detail('0.003647'), '¥0.00');
    });

    test('carries into the integer part', () {
      expect(detail('9999.99996'), '¥100.00');
      expect(detail('99.99996'), '¥1.00');
    });

    test('rounds negative amounts by magnitude and never shows -¥0.00', () {
      expect(detail('-0.582624'), '-¥0.0058');
      expect(detail('-0.003647'), '¥0.00');
    });
  });

  group('formatPercentValue', () {
    test('whole numbers have no decimals', () {
      expect(formatPercentValue(0), '0');
      expect(formatPercentValue(100), '100');
      expect(formatPercentValue(50.0), '50');
    });

    test('keeps up to two decimals without trailing zeros', () {
      expect(formatPercentValue(22.78), '22.78');
      expect(formatPercentValue(99.2), '99.2');
      expect(formatPercentValue(0.5), '0.5');
    });

    test('clamps to 0..100 and tolerates non-finite values', () {
      expect(formatPercentValue(120), '100');
      expect(formatPercentValue(-5), '0');
      expect(formatPercentValue(double.nan), '0');
    });
  });

  group('date formatting', () {
    test('formats minutes and seconds in local time', () {
      final value = DateTime(2026, 12, 17, 16, 33, 5);
      expect(formatDateTimeMinutes(value), '2026/12/17 16:33');
      expect(formatDateTimeSeconds(value), '2026/12/17 16:33:05');
      expect(formatRequestDate(value), '2026-12-17');
    });
  });

  group('sumDecimalStrings', () {
    test('adds exactly, without floating point drift', () {
      expect(sumDecimalStrings(['0.1', '0.2']), '0.3');
      expect(sumDecimalStrings(['0.514772', '0.000228']), '0.515');
      expect(sumDecimalStrings(['1', '2']), '3');
    });

    test('aligns values with a different number of fraction digits', () {
      expect(sumDecimalStrings(['1.5', '0.25', '10']), '11.75');
      expect(
        sumDecimalStrings(['0.84387225', '0.00000001']),
        '0.84387226',
      );
    });

    test('handles signs and trims trailing zeros', () {
      expect(sumDecimalStrings(['-1.5', '0.5']), '-1');
      expect(sumDecimalStrings(['1.50', '-1.5']), '0');
      expect(sumDecimalStrings(['+2', '0.50']), '2.5');
    });

    test('an empty list sums to zero and junk yields null', () {
      expect(sumDecimalStrings(const []), '0');
      expect(sumDecimalStrings(['1', 'abc']), isNull);
      expect(sumDecimalStrings(['1e-7']), isNull);
      expect(sumDecimalStrings(['']), isNull);
    });

    test('ignores surrounding whitespace', () {
      expect(sumDecimalStrings([' 1.5 ', '2']), '3.5');
    });
  });

  group('subtractDecimalStrings', () {
    test('subtracts exactly', () {
      expect(subtractDecimalStrings('1', '0.1'), '0.9');
      expect(subtractDecimalStrings('0.3', '0.1'), '0.2');
      expect(subtractDecimalStrings('10.50', '10.5'), '0');
    });

    test('may be negative', () {
      expect(subtractDecimalStrings('1', '1.5'), '-0.5');
      expect(subtractDecimalStrings('0', '0.000001'), '-0.000001');
    });

    test('returns null for values that are not plain decimals', () {
      expect(subtractDecimalStrings('x', '1'), isNull);
      expect(subtractDecimalStrings('1', ''), isNull);
    });
  });

  group('parseYuanToFen', () {
    test('converts whole and fractional yuan to fen', () {
      expect(parseYuanToFen('1.08'), BigInt.from(108));
      expect(parseYuanToFen('500'), BigInt.from(50000));
      expect(parseYuanToFen('0'), BigInt.zero);
      expect(parseYuanToFen('0.00'), BigInt.zero);
      expect(parseYuanToFen('12.5'), BigInt.from(1250));
      expect(parseYuanToFen('0.05'), BigInt.from(5));
      expect(parseYuanToFen('007.3'), BigInt.from(730));
    });

    test('accepts a trailing point, a leading plus and surrounding spaces', () {
      expect(parseYuanToFen('12.'), BigInt.from(1200));
      expect(parseYuanToFen('+3.40'), BigInt.from(340));
      expect(parseYuanToFen('  2.5 '), BigInt.from(250));
    });

    test('does not overflow on a huge input', () {
      expect(parseYuanToFen('99999999999999999999.99'), BigInt.parse('9999999999999999999999'));
    });

    test('rejects everything that is not a nonnegative amount with two decimals at most', () {
      for (final bad in ['', ' ', '.5', '-1', '1.234', '1,5', 'abc', '1e3', '1.2.3', '+', '¥1']) {
        expect(parseYuanToFen(bad), isNull, reason: '"$bad"');
      }
    });
  });

  group('isZeroDecimalString', () {
    test('recognises every spelling of zero', () {
      for (final zero in ['0', '0.0', '0.000', '-0', '+0.00', '000']) {
        expect(isZeroDecimalString(zero), isTrue, reason: zero);
      }
    });

    test('anything else is not zero', () {
      for (final other in ['0.001', '-0.5', '12', '', 'abc', '1e-7']) {
        expect(isZeroDecimalString(other), isFalse, reason: other);
      }
    });
  });
}
