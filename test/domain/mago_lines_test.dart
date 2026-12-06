import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/domain/categorizer.dart';
import 'package:gastos/domain/mago.dart';
import 'package:gastos/ingest/parsers/ar_parsing.dart';

final now = DateTime(2026, 12, 6, 10);

void main() {
  setUpAll(initLocale);

  group('line format (copied or read from screenshots)', () {
    test('reads the asked-for lines and the balance', () {
      const text =
          '''
$kMagoMarker
SALDO | \$ 1.019.411,34
RESERVAS | 0
03/11/2026 | egreso | 12.345,67 | Coto | pago | 100000000101
04/11/2026 | ingreso | 30.000 | Ana Gómez | transferencia | -
''';
      final list = parseMagoAnswer(text, now: now);
      expect(list, hasLength(2));
      expect(list[0].date, DateTime(2026, 11, 3));
      expect(list[0].amountCents, 1234567);
      expect(list[0].inflow, isFalse);
      expect(list[0].counterparty, 'Coto');
      expect(list[0].type, 'pago');
      expect(list[0].operationId, '100000000101');
      expect(list[1].inflow, isTrue);
      expect(list[1].operationId, isNull);
      expect(list[1].categoryHint, kTransfersReceivedCategory);
      expect(parseMagoBalance(text), (available: 101941134, reserved: 0));
    });

    test('glues lines wrapped by the chat bubble, despite OCR noise', () {
      // What OCR gives for screenshots of the chat: wrapped movements, a
      // "|" read as "I", the app's own UI around.
      const text = '''
MAGO
Escribí tu consulta
17/11/2026 | egreso | 18.110,00 |
PedidosYa | pago |
100000000102
18/11/2026 I egreso I 5.000 I SUBE I recarga I 100000000103
14:32
''';
      final list = parseMagoAnswer(text, now: now);
      expect(list, hasLength(2));
      expect(list[0].counterparty, 'PedidosYa');
      expect(list[0].operationId, '100000000102');
      expect(list[0].amountCents, 1811000);
      expect(list[1].counterparty, 'SUBE');
      expect(list[1].amountCents, 500000);
      expect(list[1].operationId, '100000000103');
    });

    test('amount before the direction, and no year', () {
      final list = parseMagoAnswer(
        '05/11 | 2.500,50 | ingreso | Bruno | transferencia | -',
        now: now,
      );
      expect(list.single.date, DateTime(2026, 11, 5));
      expect(list.single.amountCents, 250050);
      expect(list.single.inflow, isTrue);
    });

    test('the template inside the prompt is not a movement', () {
      final prompt = magoPrompt(DateTime(2026, 11), now: now);
      expect(parseMagoAnswer(prompt, now: now), isEmpty);
      expect(parseMagoBalance(prompt), isNull);
    });

    test('balance with reserves', () {
      expect(parseMagoBalance('SALDO | 1.000,50\nRESERVAS | \$ 200.000'), (
        available: 100050,
        reserved: 20000000,
      ));
      expect(parseMagoBalance('nada por acá'), isNull);
    });
  });

  test('sameOwnerName ignores order, case and middle names', () {
    expect(sameOwnerName('Ana Lucía Gómez', 'GOMEZ, ANA'), isTrue);
    expect(sameOwnerName('Ana Lucía Gómez', 'Pedro Gómez'), isFalse);
    expect(sameOwnerName('Ana Lucía Gómez', 'Ana'), isFalse);
    expect(sameOwnerName('Ana', 'ana'), isTrue);
  });

  test('isToSelf with the name the other way round', () {
    final m = MagoMovement(
      date: DateTime(2026, 11, 30),
      amountCents: 1,
      inflow: true,
      counterparty: 'GOMEZ, ANA',
    );
    expect(isToSelf(m, ['Ana Lucía Gómez']), isTrue);
  });

  test('ownWalletFor finds the broker or bank wallet', () {
    const wallets = {4: 'Inversiones (IOL)', 6: 'Naranja X', 7: 'Supervielle'};
    expect(ownWalletFor('Invertironline S.a.', wallets), 4);
    expect(ownWalletFor('INVERTIRONLINE S.A.', wallets), 4);
    expect(ownWalletFor('Naranja X', wallets), 6);
    expect(ownWalletFor('Coto', wallets), isNull);
    expect(ownWalletFor('Banco Galicia', wallets), isNull);
  });

  group('the balance never becomes a movement', () {
    test('a dated balance line echoing the template', () {
      const text = '''
SALDO | \$ 1.019.411,34
30/11/2026 | ingreso | 1.019.411,34 | dinero disponible ahora en la cuenta | saldo | -
30/11/2026 | egreso | 4.500 | Sofía Paz | transferencia | 100000000104
''';
      final list = parseMagoAnswer(text, now: now);
      expect(list.single.counterparty, 'Sofía Paz');
    });

    test('a movement with the same amount as the balance', () {
      const text = '''
SALDO | 1.019.411,34
05/12/2026 | ingreso | 1.019.411,34 | Mercado Pago | - | -
''';
      expect(parseMagoAnswer(text, now: now), isEmpty);
    });

    test('balance words in a JSON answer', () {
      const text =
          '[{"fecha":"2026-12-05","monto":1019411.34,"sentido":"ingreso",'
          '"contraparte":"Saldo disponible"},{"fecha":"2026-12-05",'
          '"monto":100,"sentido":"egreso","contraparte":"Kiosco"}]';
      expect(parseMagoAnswer(text, now: now).single.counterparty, 'Kiosco');
    });
  });
}
