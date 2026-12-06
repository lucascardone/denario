import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/ingest/parsers/ar_parsing.dart';

void main() {
  group('parseArsAmountToCents', () {
    final cases = <String, int?>{
      // Canonical formats.
      r'$ 12.345,67': 1234567,
      r'$12.345': 1234500,
      r'$ 1.500,5': 150050,
      '12345,67': 1234567,
      r'$ 5.000': 500000,
      r'$ 0,99': 99,
      r'$ 1.234.567,89': 123456789,
      r'$ 1.500.000': 150000000,
      '1500': 150000,
      r'$ 100': 10000,
      'ARS 2.500,00': 250000,
      // Non-breaking space (what NumberFormat emits).
      '\$ 12.345,67': 1234567,
      // US-style, just in case.
      '1,500.00': 150000,
      // OCR noise.
      r'$ 1 .500,00': 150000,
      r'$ 1. 500,00': 150000,
      r'$1.500 ,00': 150000,
      'S 1.500,00': 150000,
      'S1.500,00': 150000,
      r'$ 1.5OO,OO': 150000,
      r'$ O,5O': 50,
      r'$ 1.5oo': 150000,
      r'  $   12.345,67  ': 1234567,
      r'$ 1.500,': 150000,
      // Sign is ignored.
      r'-$ 1.500,00': 150000,
      r'$ -1.500,00': 150000,
      // No number.
      '': null,
      'Monto': null,
      r'$': null,
      'Pago a Juan o Pedro': null,
    };
    cases.forEach((input, expected) {
      test('"$input" -> $expected', () {
        expect(parseArsAmountToCents(input), expected);
      });
    });

    test('prefers the number with a currency marker', () {
      expect(parseArsAmountToCents(r'20/10/2026 14:32 $ 1.500,00'), 150000);
      expect(parseArsAmountToCents(r'Pagaste $ 3.200 a Kiosco 24'), 320000);
      expect(parseArsAmountToCents('Monto S 750,25 cuota 1'), 75025);
    });

    test('falls back to the first number without marker', () {
      expect(parseArsAmountToCents('Monto: 1.500,00'), 150000);
      expect(parseArsAmountToCents('Total 2.000 en 3 cuotas'), 200000);
    });

    test('does not glue a following unrelated number', () {
      expect(parseArsAmountToCents(r'$ 1.500 2 cuotas'), 150000);
    });

    test('word letters next to O are not read as zeros', () {
      expect(parseArsAmountToCents(r'Monto $ 10'), 1000);
      expect(parseArsAmountToCents(r'Facebook $ 1.000'), 100000);
    });
  });

  group('parseArDate', () {
    final now = DateTime(2026, 10, 26, 12);

    final cases = <String, DateTime?>{
      '20 de octubre de 2026': DateTime(2026, 10, 20),
      '27/octubre/2026 a las 21:06.': DateTime(2026, 10, 27, 21, 6),
      '3-oct-2026': DateTime(2026, 10, 3),
      '20 de octubre 2026 - 14:32 hs': DateTime(2026, 10, 20, 14, 32),
      'lunes, 20 de octubre de 2026 a las 14:32': DateTime(
        2026,
        10,
        20,
        14,
        32,
      ),
      'Lunes, 20 de Octubre de 2026 a las 14:32 hs': DateTime(
        2026,
        10,
        20,
        14,
        32,
      ),
      '20/10/2026 14:32': DateTime(2026, 10, 20, 14, 32),
      '20/10/2026': DateTime(2026, 10, 20),
      '20/10/26': DateTime(2026, 10, 20),
      '5/3/2026': DateTime(2026, 3, 5),
      '20-10-2026 09:05': DateTime(2026, 10, 20, 9, 5),
      '20.10.2026': DateTime(2026, 10, 20),
      '2026-10-20': DateTime(2026, 10, 20),
      '2026-10-20T14:32:05': DateTime(2026, 10, 20, 14, 32, 5),
      '1 de setiembre de 2026': DateTime(2026, 9, 1),
      '1 de septiembre de 2026': DateTime(2026, 9, 1),
      '1 sep 2026': DateTime(2026, 9, 1),
      '1 sept. 2026': DateTime(2026, 9, 1),
      '3 de ene. de 2026': DateTime(2026, 1, 3),
      '15 de marzo del 2026': DateTime(2026, 3, 15),
      '31 de diciembre de 2025 23:59': DateTime(2025, 12, 31, 23, 59),
      'miércoles, 7 de enero de 2026': DateTime(2026, 1, 7),
      'MIÉRCOLES 7 DE ENERO DE 2026': DateTime(2026, 1, 7),
      '20 de octubre de 2026, 2:32 p. m.': DateTime(2026, 10, 20, 14, 32),
      '20 de octubre de 2026 12:10 a. m.': DateTime(2026, 10, 20, 0, 10),
      '20 de octubre de 2026 14.32 hs': DateTime(2026, 10, 20, 14, 32),
      '14:32 hs - 20/10/2026': DateTime(2026, 10, 20, 14, 32),
      'Fecha de pago\n20 de octubre de 2026\n14:32 hs': DateTime(
        2026,
        10,
        20,
        14,
        32,
      ),
      // Invalid / absent.
      '': null,
      'sin fecha': null,
      '31/02/2026': null,
      '32 de octubre de 2026': null,
      '20/13/2026': null,
      '20 de octubrex de 2026': null,
      r'$ 1.500,00': null,
    };
    cases.forEach((input, expected) {
      test('"${input.replaceAll('\n', r'\n')}" -> $expected', () {
        expect(parseArDate(input, now: now), expected);
      });
    });

    test('invalid time is dropped but date is kept', () {
      expect(parseArDate('20/10/2026 25:99', now: now), DateTime(2026, 10, 20));
    });

    test('picks the first date in the text', () {
      expect(
        parseArDate('Pagado el 20/10/2026. Vence 30/11/2026', now: now),
        DateTime(2026, 10, 20),
      );
    });

    test('skips invalid candidates and keeps looking', () {
      expect(
        parseArDate('Ref 1.500.000 - 20 de octubre de 2026', now: now),
        DateTime(2026, 10, 20),
      );
    });

    test('missing year takes it from now', () {
      expect(
        parseArDate('20 de octubre a las 14:32', now: now),
        DateTime(2026, 10, 20, 14, 32),
      );
    });

    test('missing year in the future goes to the previous year', () {
      expect(parseArDate('15 de diciembre', now: now), DateTime(2025, 12, 15));
    });

    test('does not read unrelated words as months', () {
      expect(parseArDate('2 cuotas de 500', now: now), isNull);
    });
  });
}
