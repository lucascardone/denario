import 'package:drift/drift.dart';

import '../../domain/enums.dart';

class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();

  /// Nombre de un Material Icon (ej. 'shopping_cart'); la UI lo mapea.
  TextColumn get icon => text()();

  /// Color ARGB.
  IntColumn get color => integer()();
  TextColumn get kind => textEnum<TxKind>()();
  IntColumn get parentId => integer().nullable().references(
    Categories,
    #id,
    onDelete: KeyAction.setNull,
  )();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// Archivada: se oculta de los selectores pero conserva sus movimientos.
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
}
