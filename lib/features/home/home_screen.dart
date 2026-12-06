import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/router/app_router.dart';
import '../../core/utils/money.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../accounts/accounts_screen.dart';
import '../transactions/selection.dart';
import 'month_view.dart';

/// Months shown as tabs: from the first movement (or this month) to the last
/// one (or this month), oldest first.
List<DateTime> homeMonths(DateTime now, (DateTime, DateTime)? range) {
  final current = DateTime(now.year, now.month);
  var start = current;
  var end = current;
  if (range != null) {
    final (first, last) = range;
    final f = DateTime(first.year, first.month);
    final l = DateTime(last.year, last.month);
    if (f.isBefore(start)) start = f;
    if (l.isAfter(end)) end = l;
  }
  return [
    for (var m = start; !m.isAfter(end); m = DateTime(m.year, m.month + 1)) m,
  ];
}

/// "Octubre", or "Octubre 2025" when it is not this year.
String monthTabLabel(DateTime month, DateTime now) {
  final name = toBeginningOfSentenceCase(DateFormat('MMMM').format(month));
  return month.year == now.year ? name : '$name ${month.year}';
}

/// Home: wallets on top (they scroll away), then one tab per month with its
/// summary, where the money went and its movements. Swipe to change month.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The app may stay open across a month change: recompute "now" on resume.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final months = homeMonths(now, ref.watch(dateRangeProvider).value);
    final current = DateTime(now.year, now.month);
    final wallets = ref.watch(accountBalancesProvider).value ?? const [];
    final initial = months.indexOf(current);
    final selecting = ref.watch(selectionProvider).isNotEmpty;

    return DefaultTabController(
      // A new month (first movement of an older month, or a month change)
      // rebuilds the controller, landing on the current month.
      key: ValueKey('${months.first}-${months.length}'),
      length: months.length,
      initialIndex: initial < 0 ? months.length - 1 : initial,
      child: _ClearSelectionOnTabChange(
        child: SelectionScope(
          child: Scaffold(
            body: NestedScrollView(
              headerSliverBuilder: (context, _) => [
                SliverOverlapAbsorber(
                  handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                    context,
                  ),
                  sliver: _HomeAppBar(
                    months: months,
                    now: now,
                    wallets: wallets,
                  ),
                ),
              ],
              body: TabBarView(
                children: [
                  for (final m in months)
                    MonthView(key: ValueKey(m), month: m, now: now),
                ],
              ),
            ),
            bottomNavigationBar: selecting ? const SelectionBar() : null,
            floatingActionButton: selecting
                ? null
                : FloatingActionButton.extended(
                    tooltip: 'Nuevo gasto',
                    onPressed: () => context.push(Routes.addEdit),
                    icon: const Icon(Icons.add),
                    label: const Text('Agregar'),
                  ),
          ),
        ),
      ),
    );
  }
}

/// A selection belongs to the month it was made in: switching months
/// (which hides those rows) drops it.
class _ClearSelectionOnTabChange extends ConsumerStatefulWidget {
  const _ClearSelectionOnTabChange({required this.child});

  final Widget child;

  @override
  ConsumerState<_ClearSelectionOnTabChange> createState() =>
      _ClearSelectionOnTabChangeState();
}

class _ClearSelectionOnTabChangeState
    extends ConsumerState<_ClearSelectionOnTabChange> {
  TabController? _controller;

  void _onTab() => ref.read(selectionProvider.notifier).clear();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = DefaultTabController.of(context);
    if (c != _controller) {
      _controller?.removeListener(_onTab);
      _controller = c..addListener(_onTab);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTab);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _HomeAppBar extends StatelessWidget {
  const _HomeAppBar({
    required this.months,
    required this.now,
    required this.wallets,
  });

  static const _walletsHeight = 150.0;
  static const _tabsHeight = 52.0;

  final List<DateTime> months;
  final DateTime now;
  final List<AccountBalance> wallets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return SliverAppBar(
      pinned: true,
      expandedHeight: kToolbarHeight + _walletsHeight + _tabsHeight,
      title: Text(
        'Denario',
        style: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      actions: [
        IconButton(
          tooltip: 'Billeteras',
          icon: const Icon(Icons.account_balance_wallet_outlined),
          onPressed: () => context.push(Routes.accounts),
        ),
        IconButton(
          tooltip: 'Categorías',
          icon: const Icon(Icons.category_outlined),
          onPressed: () => context.push(Routes.categories),
        ),
        IconButton(
          tooltip: 'Ajustes',
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => context.push(Routes.settings),
        ),
      ],
      flexibleSpace: FlexibleSpaceBar(
        collapseMode: CollapseMode.pin,
        background: Padding(
          padding: EdgeInsets.only(
            top: top + kToolbarHeight,
            bottom: _tabsHeight,
          ),
          child: _WalletsRow(wallets: wallets),
        ),
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(_tabsHeight),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            tabs: [
              for (final m in months)
                Tab(height: 38, text: monthTabLabel(m, now)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cashew-style strip: one card per wallet with its balance.
class _WalletsRow extends ConsumerWidget {
  const _WalletsRow({required this.wallets});

  final List<AccountBalance> wallets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final totals = walletsTotal(wallets, ref.watch(usdRateProvider).value);
    final total = totals.ars;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: 'Tenés ',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    children: [
                      TextSpan(
                        text: formatWalletsTotal(totals),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: balanceColor(context, total),
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: () => context.push(Routes.accounts),
                child: const Text('Billeteras'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            children: [
              for (final w in wallets)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: _WalletChip(
                    balance: w,
                    onTap: () => context.push('/accounts/${w.account.id}'),
                  ),
                ),
              SizedBox(
                width: 56,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => editAccount(context, null),
                    child: Tooltip(
                      message: 'Nueva billetera',
                      child: Icon(
                        Icons.add,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WalletChip extends StatelessWidget {
  const _WalletChip({required this.balance, required this.onTap});

  final AccountBalance balance;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = balance.account;
    final color = Color(a.color);
    return SizedBox(
      width: 172,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        accountTypeIcon(a.type),
                        size: 16,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatMoney(balance.balanceCents, a.currency),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: balanceColor(context, balance.balanceCents),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
