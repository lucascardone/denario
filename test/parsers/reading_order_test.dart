import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/ingest/ocr/reading_order.dart';

OcrLine line(
  String text,
  double left,
  double top, {
  double h = 20,
  double w = 100,
}) =>
    OcrLine(text: text, left: left, top: top, right: left + w, bottom: top + h);

void main() {
  group('joinLinesInReadingOrder', () {
    test('empty input', () {
      expect(joinLinesInReadingOrder([]), '');
      expect(joinLinesInReadingOrder([line('  ', 0, 0)]), '');
    });

    test('joins label and value on the same visual row', () {
      final text = joinLinesInReadingOrder([
        line(r'$ 1.500,00', 300, 102),
        line('Monto', 10, 100),
        line('Fecha', 10, 140),
        line('20/10/2026', 300, 141),
      ]);
      expect(text, 'Monto \$ 1.500,00\nFecha 20/10/2026');
    });

    test('orders rows top to bottom regardless of input order', () {
      final text = joinLinesInReadingOrder([
        line('C', 0, 200),
        line('A', 0, 0),
        line('B', 0, 100),
      ]);
      expect(text, 'A\nB\nC');
    });

    test('tolerates slight skew within a row', () {
      final text = joinLinesInReadingOrder([
        line('Monto', 10, 100),
        line('extra', 150, 104),
        line(r'$ 1.500', 300, 108),
      ]);
      expect(text, 'Monto extra \$ 1.500');
    });

    test('lines half a line apart are different rows', () {
      final text = joinLinesInReadingOrder([
        line('arriba', 10, 100),
        line('abajo', 300, 115),
      ]);
      expect(text, 'arriba\nabajo');
    });

    test('custom column separator and trimming', () {
      final text = joinLinesInReadingOrder([
        line(' Monto ', 10, 100),
        line(r' $ 10 ', 300, 100),
      ], columnSeparator: '\t');
      expect(text, 'Monto\t\$ 10');
    });

    test('small text next to a tall title stays on its own row', () {
      final text = joinLinesInReadingOrder([
        line('Comprobante', 10, 0, h: 60),
        line('nota', 300, 45, h: 12),
      ]);
      expect(text, 'Comprobante\nnota');
    });
  });
}
