import 'dart:convert';
import 'dart:math';

import '../core/utils/money.dart';
import 'enums.dart';
import 'iol_snapshot.dart';

/// Past this the answer is "más de 100 años".
const kMaxProjectionMonths = 1200;

/// How much better or worse the other two scenarios are, in points a year.
const kScenarioSpreadPct = 3.0;

/// Editable yearly assumptions behind the projection, in percent.
class GoalAssumptions {
  const GoalAssumptions({
    this.usdReturnPct = 6,
    this.usdInflationPct = 2.5,
    this.pesoReturnInUsdPct = -3,
  });

  /// What the dollar-linked part earns, in dollars.
  final double usdReturnPct;

  /// Dollars lose this much buying power: the goal is in dollars of today.
  final double usdInflationPct;

  /// What the part in pesos earns measured in dollars: rates minus the fall
  /// of the peso.
  final double pesoReturnInUsdPct;

  String encode() => jsonEncode({
    'usdReturnPct': usdReturnPct,
    'usdInflationPct': usdInflationPct,
    'pesoReturnInUsdPct': pesoReturnInUsdPct,
  });

  static GoalAssumptions decode(String? raw) {
    if (raw == null) return const GoalAssumptions();
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      return GoalAssumptions(
        usdReturnPct: (j['usdReturnPct'] as num).toDouble(),
        usdInflationPct: (j['usdInflationPct'] as num).toDouble(),
        pesoReturnInUsdPct: (j['pesoReturnInUsdPct'] as num).toDouble(),
      );
    } catch (_) {
      return const GoalAssumptions();
    }
  }
}

/// Everything the projection starts from.
class GoalProjection {
  const GoalProjection({
    required this.netWorthUsdCents,
    required this.pesoShare,
    required this.monthlyUsdCents,
    this.assumptions = const GoalAssumptions(),
  });

  final int netWorthUsdCents;

  /// Part of the net worth in pesos, from 0 to 1.
  final double pesoShare;
  final int monthlyUsdCents;
  final GoalAssumptions assumptions;

  GoalProjection copyWith({
    double? pesoShare,
    int? monthlyUsdCents,
    GoalAssumptions? assumptions,
  }) => GoalProjection(
    netWorthUsdCents: netWorthUsdCents,
    pesoShare: pesoShare ?? this.pesoShare,
    monthlyUsdCents: monthlyUsdCents ?? this.monthlyUsdCents,
    assumptions: assumptions ?? this.assumptions,
  );

  GoalProjection withReturnDelta(double points) => copyWith(
    assumptions: GoalAssumptions(
      usdReturnPct: assumptions.usdReturnPct + points,
      usdInflationPct: assumptions.usdInflationPct,
      pesoReturnInUsdPct: assumptions.pesoReturnInUsdPct,
    ),
  );

  /// Yearly return over inflation, in percent, for the whole net worth.
  double get realReturnPct {
    final a = assumptions;
    final nominal =
        (1 - pesoShare) * a.usdReturnPct + pesoShare * a.pesoReturnInUsdPct;
    return ((1 + nominal / 100) / (1 + a.usdInflationPct / 100) - 1) * 100;
  }

  /// Months to reach [targetUsdCents] in dollars of today; 0 if already
  /// there, null if it takes more than [kMaxProjectionMonths].
  int? monthsTo(int targetUsdCents) {
    if (netWorthUsdCents >= targetUsdCents) return 0;
    final monthly = pow(1 + realReturnPct / 100, 1 / 12) - 1;
    var value = netWorthUsdCents.toDouble();
    for (var m = 1; m <= kMaxProjectionMonths; m++) {
      value = value * (1 + monthly) + monthlyUsdCents;
      if (value >= targetUsdCents) return m;
    }
    return null;
  }
}

/// Things that would change the date, for "Por qué".
class GoalLevers {
  const GoalLevers({
    required this.base,
    required this.moreSaving,
    required this.moreReturn,
    required this.noPesos,
  });

  final int? base;

  /// With US$ 100 more a month.
  final int? moreSaving;

  /// With one more point of yearly return.
  final int? moreReturn;

  /// With nothing in pesos.
  final int? noPesos;
}

GoalLevers goalLevers(GoalProjection p, int targetUsdCents) => GoalLevers(
  base: p.monthsTo(targetUsdCents),
  moreSaving: p
      .copyWith(monthlyUsdCents: p.monthlyUsdCents + 10000)
      .monthsTo(targetUsdCents),
  moreReturn: p.withReturnDelta(1).monthsTo(targetUsdCents),
  noPesos: p.copyWith(pesoShare: 0).monthsTo(targetUsdCents),
);

/// "8 meses", "2 años y 3 meses", "30 años"; null is "más de 100 años".
String formatMonths(int? months) {
  if (months == null) return 'más de 100 años';
  if (months < 12) return months == 1 ? '1 mes' : '$months meses';
  final years = months ~/ 12;
  final rest = months % 12;
  final y = years == 1 ? '1 año' : '$years años';
  if (years >= 5 || rest == 0) return y;
  return '$y y ${rest == 1 ? '1 mes' : '$rest meses'}';
}

/// How much sooner [lever] gets there than [base], for "Por qué". Null when
/// it makes no difference worth saying.
String? formatGain(int? base, int? lever) {
  if (lever == null) return null;
  if (base == null) return 'llegás en ${formatMonths(lever)}';
  final gain = base - lever;
  return gain <= 0 ? null : 'llegás ${formatMonths(gain)} antes';
}

/// Part of an investment wallet in pesos, by the last IOL portfolio: cash and
/// peso funds. CEDEARs, stocks and bonds follow the dollar.
double snapshotPesoShare(IolSnapshot s) {
  if (s.totalArsCents <= 0) return 0;
  final pesos = s.holdings
      .where((h) {
        final type = h.type.toLowerCase();
        return h.currency != kUsd &&
            (type.contains('fondo') || type.contains('fci'));
      })
      .fold(s.cashArsCents, (sum, h) => sum + h.valueCents);
  return (pesos / s.totalArsCents).clamp(0, 1).toDouble();
}

/// One wallet for [computeNetWorth]. [pesoShare]: part of it in pesos.
typedef NetWorthItem = ({int cents, String currency, double pesoShare});

class NetWorth {
  const NetWorth({
    required this.arsCents,
    required this.usdCents,
    required this.pesoShare,
    required this.rateCents,
  });

  final int arsCents;
  final int usdCents;
  final double pesoShare;
  final int rateCents;
}

/// All the wallets in dollars. Null without a dollar rate.
NetWorth? computeNetWorth(List<NetWorthItem> items, int? usdRateCents) {
  if (usdRateCents == null || usdRateCents <= 0) return null;
  var ars = 0;
  var pesos = 0.0;
  for (final i in items) {
    final value = toArsCents(i.cents, i.currency, usdRateCents)!;
    ars += value;
    if (value > 0) pesos += value * i.pesoShare;
  }
  return NetWorth(
    arsCents: ars,
    usdCents: fromArsCents(ars, kUsd, usdRateCents)!,
    pesoShare: ars <= 0 ? 0 : (pesos / ars).clamp(0, 1).toDouble(),
    rateCents: usdRateCents,
  );
}

/// A confirmed movement for [monthlySaving], already in pesos.
typedef SavingMovement = ({
  DateTime date,
  TxKind kind,
  int arsCents,
  bool isInvestmentReturn,
});

/// Average of income minus expenses, or why there is none.
class MonthlySaving {
  const MonthlySaving({
    required this.arsCents,
    required this.months,
    required this.negative,
  });

  /// Zero when [negative]: spending more than earning adds nothing.
  final int arsCents;

  /// Full months behind the average; 0 means there is no history yet.
  final int months;
  final bool negative;
}

/// Saving of the last 3 full months. The current month does not count, and
/// neither does [firstMovement]'s month unless it started in its first days.
/// Returns of investments are left out: the projection already adds them.
MonthlySaving monthlySaving(
  List<SavingMovement> movements, {
  required DateTime now,
  DateTime? firstMovement,
}) {
  final current = now.year * 12 + now.month;
  int key(DateTime d) => d.year * 12 + d.month;
  final partial = firstMovement != null && firstMovement.day > 3
      ? key(firstMovement)
      : null;
  final perMonth = <int, int>{};
  for (final m in movements) {
    final k = key(m.date);
    if (k >= current || k < current - 3 || k == partial) continue;
    if (m.isInvestmentReturn) continue;
    final sign = switch (m.kind) {
      TxKind.income => 1,
      TxKind.expense => -1,
      TxKind.transfer => 0,
    };
    perMonth[k] = (perMonth[k] ?? 0) + sign * m.arsCents;
  }
  if (perMonth.isEmpty) {
    return const MonthlySaving(arsCents: 0, months: 0, negative: false);
  }
  final average = perMonth.values.fold(0, (a, b) => a + b) ~/ perMonth.length;
  return MonthlySaving(
    arsCents: max(average, 0),
    months: perMonth.length,
    negative: average < 0,
  );
}

/// Yearly growth of the net worth in dollars over the snapshots (oldest
/// first), once there is a year of them.
double? realPacePct(List<int> usdCentsByMonth) {
  if (usdCentsByMonth.length < 13) return null;
  final first = usdCentsByMonth.first;
  final last = usdCentsByMonth.last;
  if (first <= 0 || last <= 0) return null;
  final years = (usdCentsByMonth.length - 1) / 12;
  return (pow(last / first, 1 / years) - 1) * 100;
}

/// Asks Claude to explain the projection. Only the totals: no expense detail.
String goalsPrompt({
  required GoalProjection projection,
  required List<({String name, int targetUsdCents, int? months})> goals,
}) {
  final a = projection.assumptions;
  final lines = [
    for (final g in goals)
      '- ${g.name}: ${formatMoney(g.targetUsdCents, kUsd)}, '
          '${g.months == 0 ? 'alcanzado' : 'en ${formatMonths(g.months)}'}',
  ].join('\n');
  return '''
Analizá mi camino a mis objetivos financieros, en dólares de hoy. Vivo en Argentina.

Patrimonio: ${formatMoney(projection.netWorthUsdCents, kUsd)}, ${(projection.pesoShare * 100).round()}% en pesos.
Ahorro mensual: ${formatMoney(projection.monthlyUsdCents, kUsd)}.
Supuestos anuales: ${a.usdReturnPct}% de rendimiento en dólares, ${a.usdInflationPct}% de inflación del dólar y ${a.pesoReturnInUsdPct}% de rendimiento de los pesos medido en dólares.

Escalones con la proyección:
$lines

1. Explicame por qué tardo eso y qué es lo que más pesa.
2. Decime si los supuestos te parecen realistas y cuáles cambiarías.
3. Dame las 3 palancas que más acortan el camino, con números.

Es una proyección con supuestos, no un pronóstico. Si falta un dato, decilo en vez de inventarlo.''';
}
