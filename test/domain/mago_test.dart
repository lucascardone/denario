import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/domain/categorizer.dart';
import 'package:gastos/domain/enums.dart';
import 'package:gastos/domain/mago.dart';

final now = DateTime(2026, 12, 6, 10);

MagoMovement mago(
  int day,
  int cents, {
  bool inflow = false,
  String? cp,
  String? op,
  String? type,
}) => MagoMovement(
  date: DateTime(2026, 11, day),
  amountCents: cents,
  inflow: inflow,
  counterparty: cp,
  operationId: op,
  type: type,
);

AppMovement app(
  int id,
  int day,
  int cents, {
  bool inflow = false,
  String? cp,
  String? ext,
  TxKind kind = TxKind.expense,
}) => AppMovement(
  id: id,
  date: DateTime(2026, 11, day, 18, 30),
  amountCents: cents,
  inflow: inflow,
  kind: kind,
  counterparty: cp,
  externalId: ext,
);

void main() {
  setUpAll(initLocale);

  group('magoPrompt', () {
    test('asks for the month with the marker and the line format', () {
      final p = magoPrompt(DateTime(2026, 11), now: now);
      expect(p, contains('noviembre de 2026'));
      expect(p, contains('del 1/11 al 30/11'));
      expect(p, contains(kMagoMarker));
      expect(p, contains('SALDO |'));
      expect(p, contains('DD/MM/AAAA | egreso o ingreso | monto'));
      expect(p, contains('fecha 2026-11-30'));
    });

    test('the current month ends today', () {
      final p = magoPrompt(DateTime(2026, 12), now: now);
      expect(p, contains('del 1/12 al 6/12'));
    });
  });

  group('parseMagoAnswer', () {
    test('reads the JSON block inside code fences and text', () {
      const text =
          'Acá tenés tus movimientos:\n```json\n$kMagoMarker\n[\n'
          '{"fecha":"2026-11-03","monto":12345.67,"sentido":"egreso",'
          '"tipo":"pago","contraparte":"Coto","operacion":"123456789"},\n'
          '{"fecha":"2026-11-05","monto":"50.000","sentido":"ingreso",'
          '"tipo":"transferencia","contraparte":"Juan Pérez","operacion":""},\n'
          '{"fecha":"2026-11-30","monto":812.4,"sentido":"ingreso",'
          '"tipo":"rendimiento","contraparte":"Mercado Pago"}\n]\n```\n'
          '¿Algo más?';
      final list = parseMagoAnswer(text, now: now);
      expect(list, hasLength(3));
      expect(list[0].date, DateTime(2026, 11, 3));
      expect(list[0].amountCents, 1234567);
      expect(list[0].inflow, isFalse);
      expect(list[0].operationId, '123456789');
      expect(list[1].amountCents, 5000000);
      expect(list[1].inflow, isTrue);
      expect(list[1].operationId, isNull);
      expect(list[1].categoryHint, kTransfersReceivedCategory);
      expect(list[2].amountCents, 81240);
      expect(list[2].categoryHint, kInvestmentReturnsCategory);
    });

    test('accepts other key names, signs and Argentine dates', () {
      const text =
          '$kMagoMarker {"movimientos":[{"Fecha":"03/11/2026",'
          '"Importe":"-\$ 1.500,50","Descripción":"Pago en Kiosco",'
          '"Número de operación":"987-654"},{"fecha":"2026-11-04",'
          '"monto":-2000,"comercio":"Uber"}]}';
      final list = parseMagoAnswer(text, now: now);
      expect(list, hasLength(2));
      expect(list[0].amountCents, 150050);
      expect(list[0].inflow, isFalse);
      expect(list[0].counterparty, 'Pago en Kiosco');
      expect(list[0].operationId, '987654');
      expect(list[1].amountCents, 200000);
      expect(list[1].inflow, isFalse);
    });

    test('falls back to a markdown table', () {
      const text = '''
| Fecha | Detalle | Monto |
|---|---|---|
| 03/11/2026 | Pago a Coto | -\$ 12.345,67 |
| 04/11 | Transferencia recibida de Ana | +\$ 5.000 |
''';
      final list = parseMagoAnswer(text, now: now);
      expect(list, hasLength(2));
      expect(list[0].counterparty, 'Pago a Coto');
      expect(list[0].amountCents, 1234567);
      expect(list[0].inflow, isFalse);
      expect(list[1].date, DateTime(2026, 11, 4));
      expect(list[1].inflow, isTrue);
      expect(list[1].amountCents, 500000);
    });

    test('falls back to plain lines', () {
      const text =
          'El 3 de noviembre pagaste \$ 2.500 en Starbucks.\n'
          'El 10 de noviembre recibiste \$ 30.000 de Ana.';
      final list = parseMagoAnswer(text, now: now);
      expect(list, hasLength(2));
      expect(list[0].amountCents, 250000);
      expect(list[0].inflow, isFalse);
      expect(list[1].inflow, isTrue);
    });

    test('strict mode needs the marker', () {
      const text = '03/11/2026 Coto -\$ 100';
      expect(parseMagoAnswer(text, now: now, strict: true), isEmpty);
      expect(parseMagoAnswer(text, now: now), hasLength(1));
      expect(parseMagoAnswer('hola', now: now), isEmpty);
    });

    test('drops rows without amount or date', () {
      const text =
          '$kMagoMarker [{"fecha":"2026-11-03"},{"monto":10},'
          '{"fecha":"2026-11-03","monto":0}]';
      expect(parseMagoAnswer(text, now: now), isEmpty);
    });
  });

  test('mergeMagoMovements skips rows repeated across pastes only', () {
    final a = mago(3, 100, cp: 'Café');
    final merged = mergeMagoMovements([a], [a, mago(4, 200, op: '1')]);
    expect(merged, hasLength(2));
    // Two equal coffees in one paste are two coffees.
    expect(mergeMagoMovements([], [a, a]), hasLength(2));
  });

  group('reconcileMago', () {
    test('matches by operation number and flags what differs', () {
      final r = reconcileMago(
        [mago(3, 150000, op: '111', cp: 'Coto')],
        [app(1, 3, 15000, ext: '111', cp: 'Coto')],
      );
      expect(r.matches, isEmpty);
      expect(r.mismatches.single.amount, isTrue);
      expect(r.mismatches.single.date, isFalse);
      expect(r.mismatches.single.direction, isFalse);
    });

    test('matches by amount and direction within two days', () {
      final r = reconcileMago(
        [mago(3, 5000, cp: 'Kiosco', op: '9')],
        [app(1, 5, 5000), app(2, 3, 5000, inflow: true)],
      );
      expect(r.matches.single.app.id, 1);
      expect(r.matches.single.canLink, isTrue);
      expect(r.onlyInApp.single.id, 2);
      expect(r.missing, isEmpty);
    });

    test('prefers the closest day, then the same counterparty', () {
      final r = reconcileMago(
        [mago(10, 900, cp: 'Uber')],
        [app(1, 11, 900, cp: 'Cabify'), app(2, 11, 900, cp: 'UBER TRIP')],
      );
      expect(r.matches.single.app.id, 2);
    });

    test('never pairs two different operation numbers', () {
      final r = reconcileMago(
        [mago(3, 5000, op: '1')],
        [app(1, 3, 5000, ext: '2')],
      );
      expect(r.missing, hasLength(1));
      expect(r.onlyInApp, hasLength(1));
    });

    test('same counterparty and day with another amount is a mismatch', () {
      final r = reconcileMago(
        [mago(3, 1234500, cp: 'COTO CICSA')],
        [app(1, 3, 123450, cp: 'Coto')],
      );
      expect(r.mismatches.single.amount, isTrue);
      expect(r.missing, isEmpty);
    });

    test('an expense saved as income is a direction mismatch', () {
      final r = reconcileMago(
        [mago(3, 1000, cp: 'Farmacity')],
        [app(1, 3, 1000, cp: 'Farmacity', inflow: true, kind: TxKind.income)],
      );
      expect(r.mismatches.single.direction, isTrue);
    });

    test('what is left is missing or only in the app', () {
      final r = reconcileMago(
        [mago(8, 700, cp: 'Panadería'), mago(2, 300, cp: 'SUBE')],
        [app(1, 20, 999, cp: 'Otro')],
      );
      expect(r.missing.map((m) => m.counterparty), ['SUBE', 'Panadería']);
      expect(r.onlyInApp.single.id, 1);
    });
  });

  test('isToSelf finds the owner among the counterparties', () {
    expect(
      isToSelf(mago(1, 1, cp: 'Ana Gómez - Banco'), ['ana gomez']),
      isTrue,
    );
    expect(isToSelf(mago(1, 1, cp: 'Juan'), ['Ana Gómez']), isFalse);
    expect(isToSelf(mago(1, 1), ['Ana']), isFalse);
  });

  test('sameCounterparty compares folded words', () {
    expect(sameCounterparty('Panadería La Espiga', 'PANADERIA'), isTrue);
    expect(sameCounterparty('Coto', 'Carrefour'), isFalse);
    expect(sameCounterparty(null, 'Coto'), isFalse);
  });
}
