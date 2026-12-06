import 'package:drift/drift.dart';

import 'categories.dart';

class MerchantRules extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Patrón normalizado (lowercase, trim).
  TextColumn get pattern => text().unique()();
  IntColumn get categoryId =>
      integer().references(Categories, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();
}
