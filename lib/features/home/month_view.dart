import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../goals/goals_screen.dart';
import '../mago/mago_screen.dart';
import '../reflection/reflection_screen.dart';
import '../../core/router/app_router.dart';
import '../../core/utils/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/money.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../transactions/selection.dart';
import '../transactions/widgets/transaction_list.dart';

const incomeColor = Color(0xFF2E9E5B);

/// Spending of one category in a month (null category = "Sin categoría").
class CategorySpend {
  const CategorySpend(this.category, this.cents);

  final Category? category;
  final int cents;
}

/// Expenses grouped by category, biggest first. Past [maxSlices], the rest
/// is folded into a single "Otras" entry (category null, [isOther]).
List<CategorySpend> spendByCategory(
  List<TransactionWithDetails> txs, {
  int maxSlices = 5,
  int? usdRate,
}) {
  final byId = <int?, CategorySpend>{};
  for (final t in txs) {
    if (t.transaction.kind != TxKind.expense) continue;
    final id = t.category?.id;
    final prev = byId[id]?.cents ?? 0;
    byId[id] = CategorySpend(t.category, prev + arsOf(t, usdRate));
  }
  final list = byId.values.toList()..sort((a, b) => b.cents.compareTo(a.cents));
  if (list.length <= maxSlices) return list;
  final rest = list.skip(maxSlices - 1).fold<int>(0, (sum, c) => sum + c.cents);
  return [...list.take(maxSlices - 1), _OtherSpend(rest)];
}

class _OtherSpend extends CategorySpend {
  const _OtherSpend(int cents) : super(null, cents);
}

extension CategorySpendX on CategorySpend {
  bool get isOther => this is _OtherSpend;
}

/// A movement's amount in pesos (dollars at [usdRate]; 0 if there is none).
int arsOf(TransactionWithDetails t, int? usdRate) =>
    toArsCents(t.transaction.amountCents, t.transaction.currency, usdRate) ?? 0;

/// Expenses of [txs] in pesos.
int spentArs(List<TransactionWithDetails> txs, int? usdRate) => txs
    .where((t) => t.transaction.kind == TxKind.expense)
    .fold(0, (s, t) => s + arsOf(t, usdRate));

/// One month of the Home: summary, where the money went, movements.
class MonthView extends ConsumerWidget {
  const MonthView({super.key, required this.month, required this.now});

  final DateTime month;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final txs = ref.watch(monthTransactionsProvider(month)).value;
    final prev = DateTime(month.year, month.month - 1);
    final rate = ref.watch(usdRateProvider).value;
    final prevSpent = spentArs(
      ref.watch(monthTransactionsProvider(prev)).value ?? const [],
      rate,
    );
    final hasAny = ref.watch(dateRangeProvider).value != null;
    final hidden = ref.watch(hiddenTxProvider);

    final list = txs ?? const <TransactionWithDetails>[];
    var spent = 0;
    var earned = 0;
    for (final t in list) {
      switch (t.transaction.kind) {
        case TxKind.expense:
          spent += arsOf(t, rate);
        case TxKind.income:
          earned += arsOf(t, rate);
        case TxKind.transfer:
          break;
      }
    }
    final isCurrent = month == DateTime(now.year, now.month);
    final spends = spent > 0
        ? spendByCategory(list, usdRate: rate)
        : const <CategorySpend>[];

    return Builder(
      builder: (context) => CustomScrollView(
        key: PageStorageKey(month),
        slivers: [
          SliverOverlapInjector(
            handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 104),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _SummaryCard(
                  month: month,
                  isCurrent: isCurrent,
                  spent: spent,
                  earned: earned,
                  prevMonth: prev,
                  prevSpent: prevSpent,
                ),
                if (isCurrent) ...[
                  ReflectionBanner(now: now),
                  const GoalHomeCard(),
                ],
                // One category at 100% says nothing: the list shows it.
                if (spends.length > 1) ...[
                  const SizedBox(height: 12),
                  _BreakdownCard(spends: spends, total: spent),
                ],
                ClaudeNotesCard(month: month),
                if (txs != null && (list.isNotEmpty || isCurrent))
                  MagoReviewTile(month: month),
                const SizedBox(height: 20),
                if (txs == null)
                  const SizedBox.shrink()
                else if (list.isEmpty)
                  !hasAny && isCurrent
                      ? const _EmptyState()
                      : const _NoMovements()
                else ...[
                  _SectionTitle('Movimientos', trailing: '${list.length}'),
                  ...groupedTransactionRows(context, list, now, hidden: hidden),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});

  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
      child: Row(
        children: [
          Text(
            text,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(
              trailing!,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.month,
    required this.isCurrent,
    required this.spent,
    required this.earned,
    required this.prevMonth,
    required this.prevSpent,
  });

  final DateTime month;
  final bool isCurrent;
  final int spent;
  final int earned;
  final DateTime prevMonth;
  final int prevSpent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final monthName = DateFormat('MMMM').format(month);
    final balance = earned - spent;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isCurrent ? 'Gastaste este mes' : 'Gastaste en $monthName',
            style: theme.textTheme.bodyLarge?.copyWith(color: muted),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: BigAmount(
              cents: spent,
              key: const ValueKey('month-total'),
              color: scheme.onSurface,
            ),
          ),
          if (prevSpent > 0)
            _Comparison(
              spent: spent,
              prevSpent: prevSpent,
              prevName: DateFormat('MMMM').format(prevMonth),
              color: muted,
            ),
          const SizedBox(height: 16),
          Divider(height: 1, color: scheme.outlineVariant),
          const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _Stat(
                    label: 'Entró',
                    value: formatCents(earned),
                    color: earned > 0 ? incomeColor : scheme.onSurface,
                  ),
                ),
                VerticalDivider(width: 24, color: scheme.outlineVariant),
                Expanded(
                  // Without income yet (early in the month) a negative
                  // balance is not overspending: no alarm.
                  child: _Stat(
                    label: balance >= 0
                        ? 'Te queda'
                        : earned == 0
                        ? 'Balance'
                        : 'Gastaste de más',
                    value: earned == 0
                        ? formatCents(balance)
                        : formatCents(balance.abs()),
                    color: balance < 0 && earned > 0
                        ? scheme.error
                        : scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "$ 108.810,00" with the pesos big and the cents small and quiet: the one
/// loud element of the Home.
class BigAmount extends StatelessWidget {
  const BigAmount({
    super.key,
    required this.cents,
    required this.color,
    this.size = 56,
  });

  final int cents;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final text = formatCents(cents);
    final comma = text.lastIndexOf(',');
    final base = TextStyle(
      fontFamily: kDisplayFont,
      fontWeight: FontWeight.w800,
      fontSize: size,
      height: 1.1,
      letterSpacing: -size * 0.03,
      color: color,
    );
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: text.substring(0, comma), style: base),
          TextSpan(
            text: text.substring(comma),
            style: base.copyWith(
              fontSize: size * 0.42,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
              color: color.withValues(alpha: 0.55),
            ),
          ),
        ],
      ),
      semanticsLabel: text,
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison({
    required this.spent,
    required this.prevSpent,
    required this.prevName,
    required this.color,
  });

  final int spent;
  final int prevSpent;
  final String prevName;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final pct = ((spent - prevSpent) * 100 / prevSpent).round();
    final (icon, text) = switch (pct) {
      0 => (Icons.drag_handle, 'Igual que en $prevName'),
      > 0 => (Icons.trending_up, '$pct% más que en $prevName'),
      _ => (Icons.trending_down, '${-pct}% menos que en $prevName'),
    };
    final style = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: color);
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Flexible(child: Text(text, style: style)),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// Donut + legend of where the month's money went.
class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({required this.spends, required this.total});

  final List<CategorySpend> spends;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Color colorOf(CategorySpend s) => s.category != null
        ? Color(s.category!.color)
        : (s.isOther ? scheme.outline : scheme.outlineVariant);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'En qué gastaste',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: PieChart(
                    PieChartData(
                      sectionsSpace: 2,
                      centerSpaceRadius: 32,
                      startDegreeOffset: -90,
                      sections: [
                        for (final s in spends)
                          PieChartSectionData(
                            value: s.cents.toDouble(),
                            color: colorOf(s),
                            radius: 22,
                            showTitle: false,
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    children: [
                      for (final s in spends)
                        _LegendRow(
                          spend: s,
                          color: colorOf(s),
                          percent: (s.cents * 100 / total).round(),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.spend,
    required this.color,
    required this.percent,
  });

  final CategorySpend spend;
  final Color color;
  final int percent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name =
        spend.category?.name ?? (spend.isOther ? 'Otras' : 'Sin categoría');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            spend.category != null
                ? categoryIcon(spend.category!.icon)
                : Icons.label_outline,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          Text(
            '$percent%',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoMovements extends StatelessWidget {
  const _NoMovements();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Text(
        'No hay movimientos en este mes',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
        child: Column(
          children: [
            Icon(
              Icons.receipt_long_outlined,
              size: 48,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'Todavía no cargaste nada',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'Compartí un comprobante de Mercado Pago o tocá Agregar para '
              'sumar un gasto.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => context.push(Routes.help),
              icon: const Icon(Icons.help_outline),
              label: const Text('¿Primera vez? Mirá cómo funciona'),
            ),
          ],
        ),
      ),
    );
  }
}
