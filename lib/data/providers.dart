import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../core/utils/money.dart';
import '../domain/categorizer.dart';
import '../domain/goals.dart';
import '../domain/investments.dart';
import '../domain/iol_snapshot.dart';
import 'backup/backup_service.dart';
import 'daos/accounts_dao.dart';
import 'daos/categories_dao.dart';
import 'daos/goals_dao.dart';
import 'daos/investments_dao.dart';
import 'daos/merchant_rules_dao.dart';
import 'daos/reflections_dao.dart';
import 'daos/settings_dao.dart';
import 'daos/transactions_dao.dart';
import 'database.dart';
import 'database_provider.dart';

part 'providers.g.dart';

@Riverpod(keepAlive: true)
TransactionsDao transactionsDao(Ref ref) =>
    ref.watch(appDatabaseProvider).transactionsDao;

@Riverpod(keepAlive: true)
CategoriesDao categoriesDao(Ref ref) =>
    ref.watch(appDatabaseProvider).categoriesDao;

@Riverpod(keepAlive: true)
AccountsDao accountsDao(Ref ref) => ref.watch(appDatabaseProvider).accountsDao;

@Riverpod(keepAlive: true)
MerchantRulesDao merchantRulesDao(Ref ref) =>
    ref.watch(appDatabaseProvider).merchantRulesDao;

@Riverpod(keepAlive: true)
SettingsDao settingsDao(Ref ref) => ref.watch(appDatabaseProvider).settingsDao;

@Riverpod(keepAlive: true)
InvestmentsDao investmentsDao(Ref ref) =>
    ref.watch(appDatabaseProvider).investmentsDao;

@Riverpod(keepAlive: true)
GoalsDao goalsDao(Ref ref) => ref.watch(appDatabaseProvider).goalsDao;

@Riverpod(keepAlive: true)
ReflectionsDao reflectionsDao(Ref ref) =>
    ref.watch(appDatabaseProvider).reflectionsDao;

@Riverpod(keepAlive: true)
BackupService backupService(Ref ref) =>
    BackupService(ref.watch(appDatabaseProvider));

@riverpod
Stream<int> monthTotal(Ref ref, DateTime month) =>
    ref.watch(transactionsDaoProvider).watchMonthTotal(month);

// Los providers con tipos generados por Drift (Category, Account) se escriben
// a mano: riverpod_generator corre antes que drift_dev y no resuelve esos tipos.

final recentTransactionsProvider =
    StreamProvider.autoDispose<List<TransactionWithDetails>>(
      (ref) => ref.watch(transactionsDaoProvider).watchRecent(),
    );

/// `ref.watch(categoriesProvider(TxKind.expense))`; `null` = todas.
final categoriesProvider = StreamProvider.autoDispose
    .family<List<Category>, TxKind?>(
      (ref, kind) => ref.watch(categoriesDaoProvider).watchAll(kind: kind),
    );

final accountsProvider = StreamProvider.autoDispose<List<Account>>(
  (ref) => ref.watch(accountsDaoProvider).watchAll(),
);

/// Billeteras activas con su saldo.
final accountBalancesProvider =
    StreamProvider.autoDispose<List<AccountBalance>>(
      (ref) => ref.watch(accountsDaoProvider).watchBalances(),
    );

/// Todas las billeteras (también archivadas) con su saldo.
final allAccountBalancesProvider =
    StreamProvider.autoDispose<List<AccountBalance>>(
      (ref) =>
          ref.watch(accountsDaoProvider).watchBalances(includeArchived: true),
    );

/// Últimos movimientos de una billetera.
final accountTransactionsProvider = StreamProvider.autoDispose
    .family<List<TransactionWithDetails>, int>(
      (ref, accountId) => ref
          .watch(transactionsDaoProvider)
          .watchRecent(accountId: accountId, limit: 200),
    );

/// Confirmados de un mes calendario, fecha desc.
final monthTransactionsProvider = StreamProvider.autoDispose
    .family<List<TransactionWithDetails>, DateTime>(
      (ref, month) => ref.watch(transactionsDaoProvider).watchMonth(month),
    );

/// Primer y último movimiento confirmado (null si todavía no hay ninguno).
final dateRangeProvider = StreamProvider.autoDispose<(DateTime, DateTime)?>(
  (ref) => ref.watch(transactionsDaoProvider).watchDateRange(),
);

/// Ingresos de un mes (el generado `monthTotal` solo suma gastos).
final monthIncomeProvider = StreamProvider.autoDispose.family<int, DateTime>(
  (ref, month) => ref
      .watch(transactionsDaoProvider)
      .watchMonthTotal(month, kind: TxKind.income),
);

/// Color elegido en Ajustes (ARGB), o null para el de la marca.
final themeSeedProvider = StreamProvider<int?>(
  (ref) => ref
      .watch(settingsDaoProvider)
      .watchValue(SettingsDao.themeSeedKey)
      .map((v) => v == null ? null : int.tryParse(v)),
);

final valuationsProvider = StreamProvider.autoDispose
    .family<List<InvestmentValuation>, int>(
      (ref, accountId) =>
          ref.watch(investmentsDaoProvider).watchValuations(accountId),
    );

final performanceProvider = StreamProvider.autoDispose
    .family<InvestmentPerformance, int>(
      (ref, accountId) =>
          ref.watch(investmentsDaoProvider).watchPerformance(accountId),
    );

/// Última foto del portfolio de IOL guardada para la billetera.
final iolSnapshotProvider = StreamProvider.autoDispose
    .family<IolSnapshot?, int>(
      (ref, accountId) => ref
          .watch(settingsDaoProvider)
          .watchValue(SettingsDao.iolSnapshotKey(accountId))
          .map(IolSnapshot.decode),
    );

/// Escalones, de menor a mayor: el último es el objetivo final.
final goalsProvider = StreamProvider.autoDispose<List<Goal>>(
  (ref) => ref.watch(goalsDaoProvider).watchGoals(),
);

final netWorthSnapshotsProvider =
    StreamProvider.autoDispose<List<NetWorthSnapshot>>(
      (ref) => ref.watch(goalsDaoProvider).watchSnapshots(),
    );

final _goalAssumptionsRawProvider = StreamProvider.autoDispose<String?>(
  (ref) =>
      ref.watch(settingsDaoProvider).watchValue(SettingsDao.goalAssumptionsKey),
);

final goalAssumptionsProvider = Provider.autoDispose<GoalAssumptions>(
  (ref) => GoalAssumptions.decode(ref.watch(_goalAssumptionsRawProvider).value),
);

/// Todas las billeteras activas en dólares; null sin cotización.
final netWorthProvider = Provider.autoDispose<NetWorth?>((ref) {
  final wallets = ref.watch(accountBalancesProvider).value;
  if (wallets == null) return null;
  double pesoShare(AccountBalance w) {
    if (w.account.currency == kUsd) return 0;
    if (w.account.type != AccountType.investment) return 1;
    final snapshot = ref.watch(iolSnapshotProvider(w.account.id)).value;
    return snapshot == null ? 1 : snapshotPesoShare(snapshot);
  }

  return computeNetWorth([
    for (final w in wallets)
      (
        cents: w.balanceCents,
        currency: w.account.currency,
        pesoShare: pesoShare(w),
      ),
  ], ref.watch(usdRateProvider).value);
});

/// Ahorro promedio de los últimos meses completos; null mientras carga.
final monthlySavingProvider = Provider.autoDispose<MonthlySaving?>((ref) {
  final now = DateTime.now();
  final rate = ref.watch(usdRateProvider).value;
  final range = ref.watch(dateRangeProvider);
  if (!range.hasValue) return null;
  final movements = <SavingMovement>[];
  for (var back = 1; back <= 3; back++) {
    final month = DateTime(now.year, now.month - back);
    final txs = ref.watch(monthTransactionsProvider(month)).value;
    if (txs == null) return null;
    for (final t in txs) {
      final tx = t.transaction;
      final ars = toArsCents(tx.amountCents, tx.currency, rate);
      if (ars == null) continue;
      movements.add((
        date: tx.date,
        kind: tx.kind,
        arsCents: ars,
        isInvestmentReturn: t.category?.name == kInvestmentReturnsCategory,
      ));
    }
  }
  return monthlySaving(movements, now: now, firstMovement: range.value?.$1);
});

/// Punto de partida de la predicción; null sin cotización.
final goalProjectionProvider = Provider.autoDispose<GoalProjection?>((ref) {
  final worth = ref.watch(netWorthProvider);
  if (worth == null) return null;
  final saving = ref.watch(monthlySavingProvider);
  return GoalProjection(
    netWorthUsdCents: worth.usdCents,
    pesoShare: worth.pesoShare,
    monthlyUsdCents:
        fromArsCents(saving?.arsCents ?? 0, kUsd, worth.rateCents) ?? 0,
    assumptions: ref.watch(goalAssumptionsProvider),
  );
});

/// Reflexión de un mes y tipo.
final reflectionProvider = StreamProvider.autoDispose
    .family<MonthlyReflection?, ({String month, ReflectionKind kind})>(
      (ref, args) =>
          ref.watch(reflectionsDaoProvider).watchMonth(args.month, args.kind),
    );

final reflectionsProvider = StreamProvider.autoDispose
    .family<List<MonthlyReflection>, ReflectionKind>(
      (ref, kind) => ref.watch(reflectionsDaoProvider).watchAll(kind),
    );

/// Cotización del dólar (centavos de peso por US$ 1), o null si no se cargó.
final usdRateProvider = StreamProvider<int?>(
  (ref) => ref
      .watch(settingsDaoProvider)
      .watchValue(SettingsDao.usdRateKey)
      .map((v) => v == null ? null : int.tryParse(v)),
);
