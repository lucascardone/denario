import 'package:drift/drift.dart';

import '../../domain/investments.dart';
import '../database.dart';
import '../tables/accounts.dart';
import '../tables/investment_valuations.dart';
import '../tables/transactions.dart';

part 'investments_dao.g.dart';

@DriftAccessor(tables: [InvestmentValuations, Accounts, Transactions])
class InvestmentsDao extends DatabaseAccessor<AppDatabase>
    with _$InvestmentsDaoMixin {
  InvestmentsDao(super.db);

  /// Newest first.
  Stream<List<InvestmentValuation>> watchValuations(int accountId) =>
      (select(investmentValuations)
            ..where((v) => v.accountId.equals(accountId))
            ..orderBy([
              (v) => OrderingTerm.desc(v.date.unixepoch),
              (v) => OrderingTerm.desc(v.id),
            ]))
          .watch();

  /// "Actualizar valor": records the value and makes it the wallet balance
  /// (through the initial balance, so no fake expense or income appears).
  Future<int> addValuation(int accountId, int valueCents, {DateTime? date}) =>
      transaction(() async {
        final id = await into(investmentValuations).insert(
          InvestmentValuationsCompanion.insert(
            accountId: accountId,
            date: date ?? DateTime.now(),
            valueCents: valueCents,
          ),
        );
        await db.accountsDao.setBalance(accountId, valueCents);
        return id;
      });

  /// Undoes [addValuation]: drops the value and puts the balance back.
  Future<void> removeValuation(
    int valuationId,
    int accountId,
    int previousBalanceCents,
  ) => transaction(() async {
    await (delete(
      investmentValuations,
    )..where((v) => v.id.equals(valuationId))).go();
    await db.accountsDao.setBalance(accountId, previousBalanceCents);
  });

  /// The first valuation is the starting point of the gain: record the
  /// current balance if there is none yet.
  Future<void> ensureBaseline(int accountId) async {
    final any =
        await (select(investmentValuations)
              ..where((v) => v.accountId.equals(accountId))
              ..limit(1))
            .getSingleOrNull();
    if (any != null) return;
    await into(investmentValuations).insert(
      InvestmentValuationsCompanion.insert(
        accountId: accountId,
        date: DateTime.now(),
        valueCents: await db.accountsDao.balanceOf(accountId),
      ),
    );
  }

  /// Confirmed transfers into (+) and out of (-) [accountId].
  Future<List<Flow>> transferFlows(int accountId) async {
    final rows =
        await (select(transactions)..where(
              (t) =>
                  t.kind.equalsValue(TxKind.transfer) &
                  t.status.equalsValue(TxStatus.confirmed) &
                  (t.accountId.equals(accountId) |
                      t.transferAccountId.equals(accountId)),
            ))
            .get();
    return [
      for (final t in rows)
        (
          date: t.date,
          cents: t.transferAccountId == accountId
              ? (t.transferAmountCents ?? t.amountCents)
              : -t.amountCents,
        ),
    ];
  }

  Future<InvestmentPerformance> performance(int accountId) async {
    final valuations = await (select(
      investmentValuations,
    )..where((v) => v.accountId.equals(accountId))).get();
    return computePerformance(
      valuations: [
        for (final v in valuations) (date: v.date, valueCents: v.valueCents),
      ],
      flows: await transferFlows(accountId),
      currentValueCents: await db.accountsDao.balanceOf(accountId),
    );
  }

  /// Re-emits when values or movements change.
  Stream<InvestmentPerformance> watchPerformance(int accountId) => customSelect(
    'SELECT 1',
    readsFrom: {investmentValuations, transactions, accounts},
  ).watch().asyncMap((_) => performance(accountId));
}
