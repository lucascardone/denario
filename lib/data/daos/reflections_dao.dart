import 'package:drift/drift.dart';

import '../../domain/reflection.dart';
import '../database.dart';
import '../tables/goals.dart';

part 'reflections_dao.g.dart';

@DriftAccessor(tables: [MonthlyReflections])
class ReflectionsDao extends DatabaseAccessor<AppDatabase>
    with _$ReflectionsDaoMixin {
  ReflectionsDao(super.db);

  /// Newest first.
  Stream<List<MonthlyReflection>> watchAll(ReflectionKind kind) =>
      (select(monthlyReflections)
            ..where((r) => r.kind.equalsValue(kind))
            ..orderBy([(r) => OrderingTerm.desc(r.month)]))
          .watch();

  Future<List<MonthlyReflection>> all(ReflectionKind kind) =>
      (select(monthlyReflections)
            ..where((r) => r.kind.equalsValue(kind))
            ..orderBy([(r) => OrderingTerm.desc(r.month)]))
          .get();

  Stream<MonthlyReflection?> watchMonth(String month, ReflectionKind kind) =>
      (select(monthlyReflections)
            ..where((r) => r.month.equals(month) & r.kind.equalsValue(kind)))
          .watchSingleOrNull();

  /// One per month and kind: doing it again replaces it.
  Future<void> save({
    required String month,
    required ReflectionKind kind,
    required String summary,
    required String items,
  }) => transaction(() async {
    await (delete(
      monthlyReflections,
    )..where((r) => r.month.equals(month) & r.kind.equalsValue(kind))).go();
    await into(monthlyReflections).insert(
      MonthlyReflectionsCompanion.insert(
        month: month,
        kind: kind,
        summary: summary,
        items: items,
        createdAt: DateTime.now(),
      ),
    );
  });

  /// Ticked learnings for the prompts, newest month first.
  Future<List<String>> activeLearnings() async => [
    for (final r in await all(ReflectionKind.investments))
      for (final i in decodeItems(r.items))
        if (i.active) i.text,
  ];

  Future<void> setItems(int id, String items) =>
      (update(monthlyReflections)..where((r) => r.id.equals(id))).write(
        MonthlyReflectionsCompanion(items: Value(items)),
      );
}
