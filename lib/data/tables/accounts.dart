import 'package:drift/drift.dart';

import '../../domain/enums.dart';

class Accounts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get type => textEnum<AccountType>()();
  TextColumn get currency => text().withDefault(const Constant('ARS'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();

  /// Saldo al empezar a usar la app. El saldo actual es este más los
  /// movimientos confirmados; "Ajustar saldo" lo recalcula.
  IntColumn get initialBalanceCents =>
      integer().withDefault(const Constant(0))();

  /// Color ARGB de la billetera.
  IntColumn get color => integer().withDefault(const Constant(0xFF1F9E89))();
}
