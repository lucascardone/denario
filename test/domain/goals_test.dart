import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/money.dart';
import 'package:gastos/domain/enums.dart';
import 'package:gastos/domain/goals.dart';
import 'package:gastos/domain/iol_snapshot.dart';

const _flat = GoalAssumptions(
  usdReturnPct: 5,
  usdInflationPct: 5,
  pesoReturnInUsdPct: 5,
);

void main() {
  group('monthsTo', () {
    test('with no real return, only saving moves it', () {
      const p = GoalProjection(
        netWorthUsdCents: 100000,
        pesoShare: 0,
        monthlyUsdCents: 10000,
        assumptions: _flat,
      );
      expect(p.realReturnPct, closeTo(0, 0.0001));
      expect(p.monthsTo(220000), 12);
    });

    test('already there is 0 months', () {
      const p = GoalProjection(
        netWorthUsdCents: 500,
        pesoShare: 0,
        monthlyUsdCents: 0,
      );
      expect(p.monthsTo(500), 0);
    });

    test('compounds over inflation: doubling at about 3,4% real', () {
      const p = GoalProjection(
        netWorthUsdCents: 1000000,
        pesoShare: 0,
        monthlyUsdCents: 0,
      );
      expect(p.realReturnPct, closeTo(3.41, 0.01));
      // ln 2 / ln 1,0341 = 20,6 years.
      expect(p.monthsTo(2000000), inInclusiveRange(245, 250));
    });

    test('too far or never is null', () {
      const stuck = GoalProjection(
        netWorthUsdCents: 1000000,
        pesoShare: 0,
        monthlyUsdCents: 0,
        assumptions: _flat,
      );
      expect(stuck.monthsTo(2000000), isNull);
    });

    test('pesos that lose against the dollar delay the goal', () {
      const dollars = GoalProjection(
        netWorthUsdCents: 1000000,
        pesoShare: 0,
        monthlyUsdCents: 200000,
      );
      final mixed = dollars.copyWith(pesoShare: 0.5);
      expect(mixed.realReturnPct, lessThan(dollars.realReturnPct));
      expect(
        mixed.monthsTo(100000000)!,
        greaterThan(dollars.monthsTo(100000000)!),
      );
    });

    test('scenarios are ordered', () {
      const p = GoalProjection(
        netWorthUsdCents: 1000000,
        pesoShare: 0.2,
        monthlyUsdCents: 200000,
      );
      final worse = p.withReturnDelta(-kScenarioSpreadPct).monthsTo(100000000);
      final better = p.withReturnDelta(kScenarioSpreadPct).monthsTo(100000000);
      expect(better!, lessThan(p.monthsTo(100000000)!));
      expect(p.monthsTo(100000000)!, lessThan(worse!));
    });
  });

  test('levers: each one gets there sooner', () {
    const p = GoalProjection(
      netWorthUsdCents: 1000000,
      pesoShare: 0.3,
      monthlyUsdCents: 200000,
    );
    final l = goalLevers(p, 100000000);
    expect(l.moreSaving!, lessThan(l.base!));
    expect(l.moreReturn!, lessThan(l.base!));
    expect(l.noPesos!, lessThan(l.base!));
  });

  test('formatMonths and formatGain', () {
    expect(formatMonths(null), 'más de 100 años');
    expect(formatMonths(1), '1 mes');
    expect(formatMonths(8), '8 meses');
    expect(formatMonths(12), '1 año');
    expect(formatMonths(27), '2 años y 3 meses');
    expect(formatMonths(365), '30 años');
    expect(formatGain(120, 96), 'llegás 2 años antes');
    expect(formatGain(120, 120), isNull);
    expect(formatGain(null, 120), 'llegás en 10 años');
    expect(formatGain(120, null), isNull);
  });

  test('assumptions survive encode and fall back to the defaults', () {
    final a = GoalAssumptions.decode(
      const GoalAssumptions(usdReturnPct: 7.5).encode(),
    );
    expect(a.usdReturnPct, 7.5);
    expect(GoalAssumptions.decode('basura').usdReturnPct, 6);
    expect(GoalAssumptions.decode(null).usdInflationPct, 2.5);
  });

  group('computeNetWorth', () {
    test('adds all the wallets and weighs the pesos', () {
      final w = computeNetWorth([
        (cents: 100000000, currency: kArs, pesoShare: 1),
        (cents: 100000, currency: kUsd, pesoShare: 0),
      ], 100000)!;
      expect(w.arsCents, 200000000);
      expect(w.usdCents, 200000);
      expect(w.pesoShare, closeTo(0.5, 0.0001));
    });

    test('without a rate there is nothing to show', () {
      expect(computeNetWorth(const [], null), isNull);
    });
  });

  test('snapshotPesoShare: cash and peso funds only', () {
    final s = IolSnapshot(
      date: DateTime(2026),
      totalArsCents: 1000,
      cashArsCents: 100,
      holdings: const [
        IolHolding(
          ticker: 'FCI',
          name: '',
          type: 'Fondo Común de Inversión',
          quantity: 1,
          currency: kArs,
          valueCents: 200,
        ),
        IolHolding(
          ticker: 'SPY',
          name: '',
          type: 'CEDEARS',
          quantity: 1,
          currency: kArs,
          valueCents: 500,
        ),
        IolHolding(
          ticker: 'USDF',
          name: '',
          type: 'Fondo Común de Inversión',
          quantity: 1,
          currency: kUsd,
          valueCents: 200,
        ),
      ],
    );
    expect(snapshotPesoShare(s), closeTo(0.3, 0.0001));
  });

  group('monthlySaving', () {
    final now = DateTime(2026, 11, 4);
    SavingMovement m(
      int month,
      TxKind kind,
      int cents, {
      bool isReturn = false,
    }) => (
      date: DateTime(2026, month, 10),
      kind: kind,
      arsCents: cents,
      isInvestmentReturn: isReturn,
    );

    test('averages full months and skips the current one', () {
      final s = monthlySaving([
        m(9, TxKind.income, 1000),
        m(9, TxKind.expense, 400),
        m(10, TxKind.income, 1000),
        m(10, TxKind.expense, 600),
        m(11, TxKind.income, 999999),
      ], now: now);
      expect(s.arsCents, 500);
      expect(s.months, 2);
      expect(s.negative, isFalse);
    });

    test('transfers and investment returns are not saving', () {
      final s = monthlySaving([
        m(10, TxKind.income, 100),
        m(10, TxKind.transfer, 5000),
        m(10, TxKind.income, 7000, isReturn: true),
      ], now: now);
      expect(s.arsCents, 100);
    });

    test('a month started late does not count', () {
      final s = monthlySaving(
        [m(10, TxKind.expense, 100)],
        now: now,
        firstMovement: DateTime(2026, 10, 31),
      );
      expect(s.months, 0);
      expect(s.arsCents, 0);
    });

    test('negative counts as zero, with a warning', () {
      final s = monthlySaving([m(10, TxKind.expense, 100)], now: now);
      expect(s.arsCents, 0);
      expect(s.negative, isTrue);
    });
  });

  test('realPacePct needs a year of snapshots', () {
    expect(realPacePct([100, 200]), isNull);
    final pace = realPacePct(List.generate(13, (i) => i == 12 ? 110 : 100));
    expect(pace, closeTo(10, 0.001));
  });

  test('goals prompt has totals and no expense detail', () {
    final p = goalsPrompt(
      projection: const GoalProjection(
        netWorthUsdCents: 1200000,
        pesoShare: 0.25,
        monthlyUsdCents: 50000,
      ),
      goals: [(name: 'Un millón', targetUsdCents: 100000000, months: 360)],
    );
    expect(p, contains('25% en pesos'));
    expect(p, contains('Un millón'));
    expect(p, contains('en 30 años'));
    expect(p.toLowerCase(), isNot(contains('categor')));
  });
}
