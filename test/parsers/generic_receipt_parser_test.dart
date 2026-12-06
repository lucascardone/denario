import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/ingest/parsers/generic_receipt_parser.dart';

// Synthetic text, not a real receipt: only checks the fallback heuristics.
void main() {
  const parser = GenericReceiptParser();

  test('takes the first line with a dollar amount and the date', () {
    final result = parser.parse(
      'Operación 123456789\n20/10/2026 14:32\nTotal \$ 12.345,67\n',
    );
    expect(result.amountCents, 1234567);
    expect(result.date, DateTime(2026, 10, 20, 14, 32));
    expect(result.confidence, lessThan(0.8));
  });

  test('accepts a dollar sign misread as S by OCR', () {
    final result = parser.parse('Operación 123456789\nTotal S 1.500,00');
    expect(result.amountCents, 150000);
  });

  test('returns empty amount when there is no dollar sign', () {
    final result = parser.parse('Operación 123456789');
    expect(result.amountCents, isNull);
    expect(result.confidence, 0);
  });

  test('rejects empty text', () {
    expect(parser.canParse('  '), isFalse);
  });
}
