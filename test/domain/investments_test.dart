import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/domain/investments.dart';

void main() {
  final d1 = DateTime(2026, 1, 1);
  final d2 = DateTime(2026, 4, 1);
  final d3 = DateTime(2026, 7, 1);

  test('gain discounts the money put in after the first value', () {
    final p = computePerformance(
      valuations: [
        (date: d3, valueCents: 1650000),
        (date: d1, valueCents: 1000000),
        (date: d2, valueCents: 1100000),
      ],
      flows: [(date: DateTime(2026, 5, 10), cents: 500000)],
      currentValueCents: 1650000,
    );
    expect(p.contributedCents, 1500000);
    expect(p.gainCents, 150000);
    expect(p.returnPct, closeTo(10, 0.001));
    expect(p.since, d1);
    expect(p.steps.map((s) => s.gainCents), [100000, 50000]);
    expect(p.steps.last.flowsCents, 500000);
  });

  test('a withdrawal is not a loss', () {
    final p = computePerformance(
      valuations: [(date: d1, valueCents: 1000000)],
      flows: [(date: d2, cents: -400000)],
      currentValueCents: 650000,
    );
    expect(p.gainCents, 50000);
  });

  test('without valuations everything put in is the base', () {
    final p = computePerformance(
      valuations: const [],
      flows: [(date: d1, cents: 200000)],
      currentValueCents: 200000,
    );
    expect(p.gainCents, 0);
    expect(p.steps, isEmpty);
    expect(p.since, isNull);
  });

  test('flows before the first valuation are already in it', () {
    final p = computePerformance(
      valuations: [(date: d2, valueCents: 300000)],
      flows: [(date: d1, cents: 300000)],
      currentValueCents: 330000,
    );
    expect(p.contributedCents, 300000);
    expect(p.gainCents, 30000);
  });
}
