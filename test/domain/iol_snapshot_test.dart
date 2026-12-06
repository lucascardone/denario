import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/money.dart';
import 'package:gastos/domain/iol_snapshot.dart';

// Synthetic portfolio (not a real account).
const _block = '''
GASTOS_IOL_V1
{"fecha":"2026-11-01T15:30:00-03:00","totalArs":1500000.55,"efectivoArs":20000.5,"efectivoUsd":10,"dolarMep":1200,
 "tenencias":[
  {"ticker":"ggal","nombre":"Grupo Galicia","tipo":"Acciones","cantidad":100,"moneda":"peso_Argentino","valor":800000,"variacionDia":-1.25,"gananciaPct":12.5},
  {"ticker":"AL30D","nombre":"Bono AL30","tipo":"Bonos","cantidad":1000,"moneda":"USD","valor":550.25,"variacionDia":0.3,"gananciaPct":null}
 ]}''';

void main() {
  final now = DateTime.utc(2026, 11, 2);

  test('reads a valid block in cents', () {
    final s = parseIolSnapshot(_block, now: now)!;
    // 20.000,50 + 800.000 + (550,25 + 10) USD x 1.200; Claude's total ignored.
    expect(s.totalArsCents, 149230050);
    expect(s.cashArsCents, 2000050);
    expect(s.cashUsdCents, 1000);
    expect(s.mepRateCents, 120000);
    expect(s.date, DateTime.parse('2026-11-01T15:30:00-03:00'));
    expect(s.holdings, hasLength(2));
    final ggal = s.holdings.first;
    expect(ggal.ticker, 'GGAL');
    expect(ggal.currency, kArs);
    expect(ggal.valueCents, 80000000);
    expect(ggal.dayChangePct, -1.25);
    expect(s.holdings.last.currency, kUsd);
    expect(s.holdings.last.valueCents, 55025);
    expect(s.holdings.last.gainPct, isNull);
  });

  test('tolerates code fences and text around', () {
    final s = parseIolSnapshot(
      'Acá tenés:\n```json\n$_block\n```\nCopialo en tu app.',
      now: now,
    );
    expect(s?.totalArsCents, 149230050);
  });

  test('argentine formatted strings', () {
    final s = parseIolSnapshot(
      r'GASTOS_IOL_V1 {"efectivoArs":"$ 1.234.567,89","tenencias":[]}',
      now: now,
    )!;
    expect(s.totalArsCents, 123456789);
    expect(s.date, now);
  });

  test('without total it adds up holdings and cash with the MEP rate', () {
    final s = parseIolSnapshot(
      'GASTOS_IOL_V1 {"efectivoArs":100,"efectivoUsd":1,"dolarMep":1000,'
      '"tenencias":[{"ticker":"X","cantidad":1,"moneda":"ARS","valor":50},'
      '{"ticker":"Y","cantidad":1,"moneda":"USD","valor":2}]}',
      now: now,
    )!;
    expect(s.totalArsCents, (100 + 1000 + 50 + 2000) * 100);
  });

  test('price x quantity, committed cash and the app rate as fallback', () {
    final s = parseIolSnapshot(
      'GASTOS_IOL_V1 {"totalArs":1,"efectivoArs":1314998.39,"efectivoUsd":7.83,'
      '"tenencias":[{"ticker":"AL30","cantidad":431,"precio":841.1,'
      '"moneda":"ARS"},{"ticker":"IOLDOLD","cantidad":2327.0674,'
      '"precio":1.098523,"moneda":"USD"}]}',
      now: now,
      usdRateCents: 150000,
    )!;
    expect(s.holdings.first.valueCents, 36251410); // 431 x 841,10
    expect(s.holdings.last.valueCents, 255634); // US$ 2.556,34
    expect(s.usdCents, 255634 + 783);
    expect(s.holdingsArsCents, 36251410);
    expect(s.totalArsCents, 131499839 + 36251410 + (255634 + 783) * 1500);
  });

  test('rejects broken, incomplete or foreign text', () {
    expect(parseIolSnapshot('hola', now: now), isNull);
    expect(parseIolSnapshot('GASTOS_IOL_V1 {"totalArs":1,', now: now), isNull);
    expect(
      parseIolSnapshot('GASTOS_IOL_V1 {"totalArs":100}', now: now),
      isNull,
    );
    expect(
      parseIolSnapshot(
        'GASTOS_IOL_V1 {"totalArs":100,"tenencias":[{"ticker":"X"}]}',
        now: now,
      ),
      isNull,
    );
    expect(
      parseIolSnapshot('GASTOS_IOL_V1 {"totalArs":0,"tenencias":[]}', now: now),
      isNull,
    );
    // USD without a rate cannot be added up.
    expect(
      parseIolSnapshot(
        'GASTOS_IOL_V1 {"efectivoUsd":5,"tenencias":[]}',
        now: now,
      ),
      isNull,
    );
  });

  test('the sync prompt itself is never applied', () {
    expect(parseIolSnapshot(iolSyncPrompt(), now: now), isNull);
  });

  test('future dates are clamped to now', () {
    final s = parseIolSnapshot(
      'GASTOS_IOL_V1 {"fecha":"2030-01-01","efectivoArs":1,"tenencias":[]}',
      now: now,
    )!;
    expect(s.date, now);
  });

  test('encode/decode round trip, biggest position first', () {
    final s = parseIolSnapshot(_block, now: now)!;
    final back = IolSnapshot.decode(s.encode())!;
    expect(back.totalArsCents, s.totalArsCents);
    expect(back.cashUsdCents, 1000);
    expect(back.holdings.map((h) => h.ticker), ['GGAL', 'AL30D']);
    // AL30D: US$ 550,25 x 1.200 = $ 660.300 < GGAL $ 800.000.
    expect(back.sortedHoldings.map((h) => h.ticker), ['GGAL', 'AL30D']);
    expect(IolSnapshot.decode('basura'), isNull);
  });
}
