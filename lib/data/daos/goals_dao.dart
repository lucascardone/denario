import 'package:drift/drift.dart';

import '../database.dart';
import '../tables/goals.dart';

part 'goals_dao.g.dart';

@DriftAccessor(tables: [Goals, NetWorthSnapshots])
class GoalsDao extends DatabaseAccessor<AppDatabase> with _$GoalsDaoMixin {
  GoalsDao(super.db);

  /// Smallest first: the last one is the final goal.
  Stream<List<Goal>> watchGoals() => (select(
    goals,
  )..orderBy([(g) => OrderingTerm.asc(g.targetUsdCents)])).watch();

  Future<List<Goal>> allGoals() => (select(
    goals,
  )..orderBy([(g) => OrderingTerm.asc(g.targetUsdCents)])).get();

  Future<int> addGoal(String name, int targetUsdCents) => into(
    goals,
  ).insert(GoalsCompanion.insert(name: name, targetUsdCents: targetUsdCents));

  /// A changed target is judged again against the net worth.
  Future<void> updateGoal(int id, String name, int targetUsdCents) =>
      (update(goals)..where((g) => g.id.equals(id))).write(
        GoalsCompanion(
          name: Value(name),
          targetUsdCents: Value(targetUsdCents),
          reachedAt: const Value(null),
        ),
      );

  Future<void> deleteGoal(int id) =>
      (delete(goals)..where((g) => g.id.equals(id))).go();

  /// Marks the goals the net worth got to. They stay marked if it drops.
  Future<void> markReached(int usdCents, {DateTime? now}) =>
      (update(goals)..where(
            (g) =>
                g.reachedAt.isNull() &
                g.targetUsdCents.isSmallerOrEqualValue(usdCents),
          ))
          .write(GoalsCompanion(reachedAt: Value(now ?? DateTime.now())));

  /// Oldest first.
  Stream<List<NetWorthSnapshot>> watchSnapshots() => (select(
    netWorthSnapshots,
  )..orderBy([(s) => OrderingTerm.asc(s.month)])).watch();

  Future<void> recordSnapshot({
    required String month,
    required int usdCents,
    required int arsCents,
    required int rateCents,
  }) => into(netWorthSnapshots).insertOnConflictUpdate(
    NetWorthSnapshot(
      month: month,
      usdCents: usdCents,
      arsCents: arsCents,
      rateCents: rateCents,
    ),
  );
}
