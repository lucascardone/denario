import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/features/add_edit/amount_input.dart';
import 'package:gastos/features/add_edit/widgets/amount_display.dart';
import 'package:gastos/features/add_edit/widgets/numeric_keypad.dart';

AmountInput type(String keys) {
  var a = const AmountInput.empty();
  for (final k in keys.split('')) {
    a = k == ',' ? a.pressDecimal() : a.pressDigit(int.parse(k));
  }
  return a;
}

void main() {
  group('AmountInput', () {
    test('empty', () {
      const a = AmountInput.empty();
      expect(a.cents, 0);
      expect(a.display, '0');
      expect(a.isEmpty, isTrue);
    });

    test('integer digits and thousands separator', () {
      expect(type('1234').cents, 123400);
      expect(type('1234').display, '1.234');
      expect(type('1234567').display, '1.234.567');
    });

    test('no leading zeros', () {
      expect(type('000').display, '0');
      expect(type('0012').display, '12');
      expect(type('0012').cents, 1200);
    });

    test('decimals', () {
      expect(type('1234,').display, '1.234,');
      expect(type('1234,').cents, 123400);
      expect(type('1234,5').display, '1.234,5');
      expect(type('1234,5').cents, 123450);
      expect(type('1234,56').display, '1.234,56');
      expect(type('1234,56').cents, 123456);
      expect(type('0,05').cents, 5);
    });

    test('max 2 decimals', () {
      final a = type('1,234');
      expect(a.display, '1,23');
      expect(a.cents, 123);
    });

    test('second comma ignored', () {
      expect(type('1,,2').display, '1,2');
      expect(type(',5').display, '0,5');
      expect(type(',5').cents, 50);
    });

    test('cap at 999.999.999,99', () {
      expect(type('999999999').cents, 99999999900);
      expect(type('9999999999').display, '999.999.999');
      expect(type('999999999,99').cents, AmountInput.maxCents);
      expect(type('9999999991').cents, 99999999900);
    });

    test('backspace', () {
      expect(type('1234,56').backspace().display, '1.234,5');
      expect(type('1234,5').backspace().display, '1.234,');
      expect(type('1234,').backspace().display, '1.234');
      expect(type('1234').backspace().display, '123');
      expect(type('5').backspace().display, '0');
      expect(const AmountInput.empty().backspace().cents, 0);
    });

    test('clear', () {
      expect(type('1234,56').clear().cents, 0);
      expect(type('1234,56').clear().display, '0');
    });

    test('immutable', () {
      final a = type('12');
      a.pressDigit(3);
      expect(a.cents, 1200);
    });

    test('fromCents round trip', () {
      expect(AmountInput.fromCents(123456).display, '1.234,56');
      expect(AmountInput.fromCents(123450).display, '1.234,5');
      expect(AmountInput.fromCents(123400).display, '1.234');
      expect(AmountInput.fromCents(123450).cents, 123450);
      expect(AmountInput.fromCents(5).cents, 5);
    });
  });

  group('NumericKeypad', () {
    testWidgets('1,2,3 , 4,5 -> 12345 cents', (tester) async {
      var a = const AmountInput.empty();
      late StateSetter set;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                set = setState;
                return Column(
                  children: [
                    AmountDisplay(text: a.display),
                    NumericKeypad(
                      onDigit: (d) => set(() => a = a.pressDigit(d)),
                      onDecimal: () => set(() => a = a.pressDecimal()),
                      onBackspace: () => set(() => a = a.backspace()),
                      onClear: () => set(() => a = a.clear()),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      for (final k in [
        'key_1',
        'key_2',
        'key_3',
        'key_decimal',
        'key_4',
        'key_5',
      ]) {
        await tester.tap(find.byKey(Key(k)));
        await tester.pump();
      }
      expect(a.cents, 12345);
      expect(find.text('123,45'), findsOneWidget);

      await tester.tap(find.byKey(const Key('key_backspace')));
      await tester.pump();
      expect(a.cents, 12340);

      await tester.longPress(find.byKey(const Key('key_backspace')));
      await tester.pump();
      expect(a.cents, 0);
    });

    testWidgets('keys are at least 64dp tall', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NumericKeypad(
              onDigit: (_) {},
              onDecimal: () {},
              onBackspace: () {},
              onClear: () {},
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byKey(const Key('key_1'))).height,
        greaterThanOrEqualTo(64),
      );
    });
  });
}
