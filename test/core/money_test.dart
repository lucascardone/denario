import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/money.dart';

const nbsp = ' ';

void main() {
  group('formatCents', () {
    test('formats with thousands dot and decimal comma', () {
      expect(formatCents(1234567), '\$${nbsp}12.345,67');
    });

    test('formats zero and small amounts', () {
      expect(formatCents(0), '\$${nbsp}0,00');
      expect(formatCents(5), '\$${nbsp}0,05');
      expect(formatCents(100), '\$${nbsp}1,00');
    });

    test('formats millions', () {
      expect(formatCents(123456789), '\$${nbsp}1.234.567,89');
    });

    test('keeps the sign in front for negatives', () {
      expect(formatCents(-150000), '-\$${nbsp}1.500,00');
      expect(formatCents(-123456789), '-\$${nbsp}1.234.567,89');
    });

    test('separates the symbol with a non-breaking space', () {
      expect(formatCents(100), isNot(contains(r'$ ')));
      expect(formatCents(100), contains('\$$nbsp'));
    });
  });

  group('currencies', () {
    test('dollars are shown as US\$', () {
      expect(formatMoney(90000, kUsd), 'US\$ 900,00');
      expect(formatMoney(90000, kArs), formatCents(90000));
      expect(formatMoney(-150, kUsd), '-US\$ 1,50');
    });

    test('conversion with the dollar rate', () {
      // US$ 900 at $ 1.545 = $ 1.390.500
      expect(toArsCents(90000, kUsd, 154500), 139050000);
      expect(toArsCents(1000, kArs, null), 1000);
      expect(toArsCents(1000, kUsd, null), isNull);
      expect(fromArsCents(15450000, kUsd, 154500), 10000);
    });
  });
}
