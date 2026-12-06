/// Pure investment math: how much an investment wallet earned.
library;

/// The wallet's value on [date] ("Actualizar valor").
typedef Valuation = ({DateTime date, int valueCents});

/// Money moved into (+) or out of (-) the wallet by a transfer.
typedef Flow = ({DateTime date, int cents});

/// Gain between two consecutive valuations.
typedef ValuationStep = ({
  DateTime from,
  DateTime to,
  int startCents,
  int endCents,
  int flowsCents,
  int gainCents,
});

class InvestmentPerformance {
  const InvestmentPerformance({
    required this.contributedCents,
    required this.valueCents,
    required this.since,
    required this.steps,
  });

  /// First valuation plus the money put in afterwards, minus withdrawals.
  final int contributedCents;
  final int valueCents;
  final DateTime? since;
  final List<ValuationStep> steps;

  int get gainCents => valueCents - contributedCents;

  /// Simple return over what was put in; null when nothing was.
  double? get returnPct =>
      contributedCents > 0 ? gainCents * 100 / contributedCents : null;
}

/// [valuations] in any order. Gain = current value - (first valuation +
/// net transfers after it). Interest or dividends credited inside the
/// wallet, and fees charged there, are part of the gain.
InvestmentPerformance computePerformance({
  required List<Valuation> valuations,
  required List<Flow> flows,
  required int currentValueCents,
}) {
  final vs = [...valuations]..sort((a, b) => a.date.compareTo(b.date));
  if (vs.isEmpty) {
    final net = flows.fold<int>(0, (s, f) => s + f.cents);
    return InvestmentPerformance(
      contributedCents: net,
      valueCents: currentValueCents,
      since: null,
      steps: const [],
    );
  }
  int flowsBetween(DateTime after, DateTime? until) => flows
      .where(
        (f) =>
            f.date.isAfter(after) && (until == null || !f.date.isAfter(until)),
      )
      .fold<int>(0, (s, f) => s + f.cents);

  final steps = <ValuationStep>[
    for (var i = 1; i < vs.length; i++)
      () {
        final flows = flowsBetween(vs[i - 1].date, vs[i].date);
        return (
          from: vs[i - 1].date,
          to: vs[i].date,
          startCents: vs[i - 1].valueCents,
          endCents: vs[i].valueCents,
          flowsCents: flows,
          gainCents: vs[i].valueCents - vs[i - 1].valueCents - flows,
        );
      }(),
  ];
  return InvestmentPerformance(
    contributedCents: vs.first.valueCents + flowsBetween(vs.first.date, null),
    valueCents: currentValueCents,
    since: vs.first.date,
    steps: steps,
  );
}
