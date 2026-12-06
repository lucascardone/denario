import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/domain/categorizer.dart';
import 'package:gastos/domain/enums.dart';
import 'package:gastos/ingest/parsers/mercado_pago_receipt_parser.dart';

String fixture(String name) =>
    File('test/parsers/fixtures/$name').readAsStringSync();

String receipt(List<String> lines) => lines.join('\n');

void main() {
  const parser = MercadoPagoReceiptParser();

  group('transferencia enviada', () {
    final text = fixture('mp_transferencia_enviada.txt');

    test('is recognized as Mercado Pago', () {
      expect(parser.canParse(text), isTrue);
    });

    test('extracts amount, date, payee and operation number', () {
      final r = parser.parse(text);
      expect(r.amountCents, 950000);
      expect(r.date, DateTime(2026, 10, 27, 21, 6));
      expect(r.counterparty, 'María Laura Gómez');
      expect(r.externalId, '123456789012');
      expect(r.kind, TxKind.expense);
      expect(r.description, isNull); // "Varios" is MP's default motive
      expect(r.confidence, greaterThanOrEqualTo(0.8));
    });

    test('ignores the "\$" amounts of the ad below the receipt', () {
      expect(parser.parse(text).amountCents, isNot(300));
    });

    test('keeps both parties and suggests the people category', () {
      final r = parser.parse(text);
      expect(r.payer, 'Juan Martín Pérez');
      expect(r.payee, 'María Laura Gómez');
      expect(r.categoryHint, kTransfersToPeopleCategory);
    });

    test('a transfer to the owner is an income from the payer', () {
      final r = parser.parse(text).orientedFor(['maria laura gomez']);
      expect(r.kind, TxKind.income);
      expect(r.counterparty, 'Juan Martín Pérez');
      expect(r.categoryHint, kTransfersReceivedCategory);
    });

    test('a transfer from the owner stays an expense', () {
      final r = parser.parse(text).orientedFor(['Juan Martin Perez']);
      expect(r.kind, TxKind.expense);
      expect(r.counterparty, 'María Laura Gómez');
    });

    test('between two owner accounts it is a wallet transfer', () {
      final r = parser.parse(text).orientedFor([
        'Juan Martín Pérez',
        'María Laura Gómez',
      ]);
      expect(r.kind, TxKind.transfer);
      expect(r.counterparty, isNull);
      expect(r.categoryHint, isNull);
    });

    test('unknown owner keeps what was read', () {
      final r = parser.parse(text).orientedFor(['Otra Persona']);
      expect(r.kind, TxKind.expense);
      expect(r.counterparty, 'María Laura Gómez');
    });
  });

  group('transfer variants (synthetic)', () {
    test('a company payee (CUIT 30-) gets no people category', () {
      final r = parser.parse(
        receipt([
          'mercado pago',
          'Comprobante de transferencia',
          '27/octubre/2026 a las 21:06.',
          r'$ 25.000',
          'Motivo: Alquiler',
          'Origen y destino',
          'Juan Perez',
          'Mercado Pago',
          'CUIT/CUIL: 20-11111111-1',
          'Inmobiliaria Ejemplo SA',
          'Banco Ejemplo',
          'CBU: 0000',
          'CUIT/CUIL: 30-33333333-3',
          'N.° de operación de Mercado Pago',
          '123456789012',
        ]),
      );
      expect(r.counterparty, 'Inmobiliaria Ejemplo SA');
      expect(r.categoryHint, isNull);
      expect(r.description, 'Alquiler');
    });

    test('"Recibiste" in the header is an income from the payer', () {
      final r = parser.parse(
        receipt([
          'mercado pago',
          'Recibiste una transferencia',
          '27/octubre/2026 a las 21:06.',
          r'$ 4.000',
          'Origen y destino',
          'Ana Lopez',
          'Banco Ejemplo',
          'CUIT/CUIL: 27-1-1',
          'Juan Perez',
          'Mercado Pago',
          'CUIT/CUIL: 20-2-2',
          'N.° de operación de Mercado Pago',
          '123456789012',
        ]),
      );
      expect(r.kind, TxKind.income);
      expect(r.counterparty, 'Ana Lopez');
      expect(r.categoryHint, kTransfersReceivedCategory);
    });

    test('raised cents read as a separate number are kept', () {
      final r = parser.parse(
        receipt([
          'mercado pago',
          'Comprobante de transferencia',
          '27/octubre/2026 a las 21:06.',
          r'$ 9.500 50',
          'Origen y destino',
          'Juan Perez',
          'CUIT/CUIL: 20-1-1',
          'Ana Lopez',
          'CUIT/CUIL: 27-2-2',
          'N.° de operación',
          '123456789012',
        ]),
      );
      expect(r.amountCents, 950050);
    });
  });

  group('payments (synthetic)', () {
    test('QR payment takes the merchant from "Pagaste a"', () {
      final r = parser.parse(
        receipt([
          'mercado pago',
          'Comprobante de pago',
          '28/octubre/2026 a las 13:15.',
          r'$ 3.250,50',
          'Pagaste a',
          'Kiosco El Sol',
          'N.° de operación de Mercado Pago',
          '987654321098',
          'Para Alejandra',
          r'Transferí $ 3.00',
        ]),
      );
      expect(r.amountCents, 325050);
      expect(r.kind, TxKind.expense);
      expect(r.counterparty, 'Kiosco El Sol');
      expect(r.externalId, '987654321098');
      expect(r.categoryHint, isNull);
      expect(r.payer, isNull);
    });

    test('service payment takes the company from "Empresa:"', () {
      final r = parser.parse(
        receipt([
          'mercado pago',
          'Comprobante de pago',
          '28/octubre/2026 a las 13:15.',
          r'$ 18.900',
          'Empresa: Edenor',
          'N.° de operación',
          '987654321098',
        ]),
      );
      expect(r.counterparty, 'Edenor');
      expect(r.amountCents, 1890000);
    });

    test('an ad amount after the operation number is never the amount', () {
      final r = parser.parse(
        receipt([
          'mercado pago',
          'Comprobante de pago',
          '28/octubre/2026',
          'N.° de operación',
          '987654321098',
          r'Transferí $ 3.00',
        ]),
      );
      expect(r.amountCents, isNull);
    });
  });

  group('OCR noise', () {
    test(r'reads "$" misread as S and missing accents', () {
      final r = parser.parse(
        'mercado pago\nComprobante de transferencia\n'
        '27/octubre/2026 a las 21:06.\nS 9.500\nMotivo: Alquiler\n'
        'Origen y destino\nJuan Perez\nMercado Pago\nCUIT/CUIL: 20-1-1\n'
        'Maria Gomez\nBanco Galicia\nCBU: 0070\nCUIT/CUIL: 27-2-2\n'
        'N.o de operacion de Mercado Pago\n1234 5678 9012\n',
      );
      expect(r.amountCents, 950000);
      expect(r.counterparty, 'Maria Gomez');
      expect(r.description, 'Alquiler');
      expect(r.externalId, '123456789012');
    });

    test('missing amount keeps the rest and asks for review', () {
      final r = parser.parse(
        'mercado pago\nComprobante de transferencia\n'
        '27/octubre/2026 a las 21:06.\nN.° de operación\n123456789012',
      );
      expect(r.amountCents, isNull);
      expect(r.externalId, '123456789012');
      expect(r.confidence, lessThan(0.8));
    });
  });

  test('does not claim non Mercado Pago text', () {
    expect(parser.canParse('Ticket Coto\nTotal \$ 1.500,00'), isFalse);
  });
}
