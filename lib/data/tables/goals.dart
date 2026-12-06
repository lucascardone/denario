import 'package:drift/drift.dart';

import '../../domain/enums.dart';

/// A step on the way to the final goal, in dollars of today. The biggest one
/// is the final goal.
class Goals extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get targetUsdCents => integer()();

  /// When the net worth first got there; it stays even if it drops later.
  DateTimeColumn get reachedAt => dateTime().nullable()();
}

/// Net worth of a month (all the wallets), to compare what was assumed with
/// what really happened. The current month gets overwritten until it ends.
class NetWorthSnapshots extends Table {
  /// "2026-11".
  TextColumn get month => text()();
  IntColumn get usdCents => integer()();
  IntColumn get arsCents => integer()();

  /// Cents of peso per US$ 1 used for [usdCents].
  IntColumn get rateCents => integer()();

  @override
  Set<Column> get primaryKey => {month};
}

/// What came out of the end-of-month talk with Claude.
class MonthlyReflections extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// "2026-10".
  TextColumn get month => text()();
  TextColumn get kind => textEnum<ReflectionKind>()();
  TextColumn get summary => text()();

  /// JSON list of `ReflectionItem`: learnings or notes per category.
  TextColumn get items => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {month, kind},
  ];
}
