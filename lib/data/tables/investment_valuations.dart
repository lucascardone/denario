import 'package:drift/drift.dart';

import 'accounts.dart';

/// What an investment wallet was worth on a date ("Actualizar valor").
/// The history gives the gain: value change minus money moved in or out.
class InvestmentValuations extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get accountId =>
      integer().references(Accounts, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get date => dateTime()();
  IntColumn get valueCents => integer()();
}
