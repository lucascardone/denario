import 'package:drift/drift.dart';

import '../database.dart';
import '../tables/categories.dart';
import '../tables/transactions.dart';

part 'categories_dao.g.dart';

@DriftAccessor(tables: [Categories, Transactions])
class CategoriesDao extends DatabaseAccessor<AppDatabase>
    with _$CategoriesDaoMixin {
  CategoriesDao(super.db);

  /// Por defecto excluye las archivadas.
  Stream<List<Category>> watchAll({
    TxKind? kind,
    bool includeArchived = false,
  }) {
    final q = select(categories);
    if (kind != null) q.where((c) => c.kind.equalsValue(kind));
    if (!includeArchived) q.where((c) => c.archived.equals(false));
    q.orderBy([(c) => OrderingTerm.asc(c.sortOrder)]);
    return q.watch();
  }

  Future<Category?> getById(int id) =>
      (select(categories)..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<int> insertCategory(CategoriesCompanion entry) =>
      into(categories).insert(entry);

  Future<void> updateCategory(Category category) =>
      update(categories).replace(category);

  Future<void> deleteCategory(int id) =>
      (delete(categories)..where((c) => c.id.equals(id))).go();

  Future<void> archiveCategory(int id) => _setArchived(id, true);

  Future<void> unarchiveCategory(int id) => _setArchived(id, false);

  Future<void> _setArchived(int id, bool value) =>
      (update(categories)..where((c) => c.id.equals(id))).write(
        CategoriesCompanion(archived: Value(value)),
      );

  /// Cantidad de movimientos (de cualquier estado) con esta categoría.
  Future<int> countTransactionsForCategory(int id) async {
    final count = transactions.id.count();
    final q = selectOnly(transactions)
      ..addColumns([count])
      ..where(transactions.categoryId.equals(id));
    return (await q.getSingle()).read(count) ?? 0;
  }
}
