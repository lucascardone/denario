import 'package:drift/drift.dart';

import '../../domain/enums.dart';
import 'categories.dart';

class Budgets extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// null = presupuesto total.
  IntColumn get categoryId => integer().nullable().references(
    Categories,
    #id,
    onDelete: KeyAction.cascade,
  )();
  IntColumn get amountCents => integer()();
  TextColumn get period => textEnum<BudgetPeriod>()();
}
