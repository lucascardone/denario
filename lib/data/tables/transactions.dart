import 'package:drift/drift.dart';

import '../../domain/enums.dart';
import 'accounts.dart';
import 'categories.dart';

@TableIndex(name: 'transactions_date_idx', columns: {#date})
@TableIndex(name: 'transactions_status_idx', columns: {#status})
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Siempre positivo; el signo lo da [kind].
  IntColumn get amountCents => integer()();
  TextColumn get kind => textEnum<TxKind>()();
  TextColumn get currency => text().withDefault(const Constant('ARS'))();
  DateTimeColumn get date => dateTime()();
  TextColumn get description => text().nullable()();
  TextColumn get counterparty => text().nullable()();
  IntColumn get categoryId => integer().nullable().references(
    Categories,
    #id,
    onDelete: KeyAction.setNull,
  )();
  IntColumn get accountId => integer().references(Accounts, #id)();

  /// Solo en [TxKind.transfer]: la billetera que recibe la plata
  /// ([accountId] es la que la manda).
  @ReferenceName('incomingTransfers')
  IntColumn get transferAccountId =>
      integer().nullable().references(Accounts, #id)();

  /// Solo en transferencias entre monedas distintas (comprar dólares): lo que
  /// entró en la billetera destino, en su moneda. null = igual a
  /// [amountCents].
  IntColumn get transferAmountCents => integer().nullable()();
  TextColumn get source => textEnum<TxSource>()();

  /// Nº de operación de Mercado Pago; clave de dedupe.
  TextColumn get externalId => text().nullable().unique()();
  TextColumn get status =>
      textEnum<TxStatus>().withDefault(Constant(TxStatus.confirmed.name))();
  DateTimeColumn get createdAt => dateTime().clientDefault(DateTime.now)();
}
