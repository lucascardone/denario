import 'package:drift/drift.dart';

import '../database.dart';
import '../tables/accounts.dart';
import '../tables/categories.dart';
import '../tables/transactions.dart';

part 'transactions_dao.g.dart';

class TransactionWithDetails {
  const TransactionWithDetails({
    required this.transaction,
    required this.category,
    required this.account,
    this.toAccount,
  });

  final Transaction transaction;
  final Category? category;
  final Account account;

  /// Billetera destino de una transferencia.
  final Account? toAccount;
}

@DriftAccessor(tables: [Transactions, Categories, Accounts])
class TransactionsDao extends DatabaseAccessor<AppDatabase>
    with _$TransactionsDaoMixin {
  TransactionsDao(super.db);

  /// Epoch en segundos: comparable aunque el texto guardado tenga offsets
  /// distintos (Z / -03:00).
  Expression<int> get _dateEpoch => transactions.date.unixepoch;

  late final $AccountsTable _toAccounts = alias(accounts, 'to_account');

  JoinedSelectStatement<HasResultSet, dynamic> _detailsQuery() =>
      select(transactions).join([
        leftOuterJoin(
          categories,
          categories.id.equalsExp(transactions.categoryId),
        ),
        innerJoin(accounts, accounts.id.equalsExp(transactions.accountId)),
        leftOuterJoin(
          _toAccounts,
          _toAccounts.id.equalsExp(transactions.transferAccountId),
        ),
      ]);

  List<TransactionWithDetails> _mapDetails(List<TypedResult> rows) => [
    for (final r in rows)
      TransactionWithDetails(
        transaction: r.readTable(transactions),
        category: r.readTableOrNull(categories),
        account: r.readTable(accounts),
        toAccount: r.readTableOrNull(_toAccounts),
      ),
  ];

  static int _epoch(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

  /// Con [accountId], solo los de esa billetera (incluye las transferencias
  /// que entran).
  Stream<List<TransactionWithDetails>> watchRecent({
    int limit = 50,
    TxStatus status = TxStatus.confirmed,
    int? accountId,
  }) {
    final q = _detailsQuery()
      ..where(transactions.status.equalsValue(status))
      ..orderBy([
        OrderingTerm.desc(_dateEpoch),
        OrderingTerm.desc(transactions.createdAt.unixepoch),
        OrderingTerm.desc(transactions.id),
      ])
      ..limit(limit);
    if (accountId != null) {
      q.where(
        transactions.accountId.equals(accountId) |
            transactions.transferAccountId.equals(accountId),
      );
    }
    return q.watch().map(_mapDetails);
  }

  /// Todos los confirmados del mes calendario local de [month], date desc.
  Stream<List<TransactionWithDetails>> watchMonth(DateTime month) {
    final start = DateTime(month.year, month.month);
    final end = DateTime(month.year, month.month + 1);
    final q = _detailsQuery()
      ..where(
        transactions.status.equalsValue(TxStatus.confirmed) &
            _dateEpoch.isBiggerOrEqualValue(_epoch(start)) &
            _dateEpoch.isSmallerThanValue(_epoch(end)),
      )
      ..orderBy([
        OrderingTerm.desc(_dateEpoch),
        OrderingTerm.desc(transactions.createdAt.unixepoch),
        OrderingTerm.desc(transactions.id),
      ]);
    return q.watch().map(_mapDetails);
  }

  /// Fechas del primer y del último confirmado (null si no hay ninguno):
  /// el rango de meses que muestra el Home.
  Stream<(DateTime, DateTime)?> watchDateRange() {
    final first = _dateEpoch.min();
    final last = _dateEpoch.max();
    final q = selectOnly(transactions)
      ..addColumns([first, last])
      ..where(transactions.status.equalsValue(TxStatus.confirmed));
    return q.watchSingle().map((row) {
      final a = row.read(first);
      final b = row.read(last);
      if (a == null || b == null) return null;
      DateTime d(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);
      return (d(a), d(b));
    });
  }

  /// Confirmados con fecha en [from, to), fecha asc.
  Future<List<TransactionWithDetails>> getRange(DateTime from, DateTime to) {
    final q = _detailsQuery()
      ..where(
        transactions.status.equalsValue(TxStatus.confirmed) &
            _dateEpoch.isBiggerOrEqualValue(_epoch(from)) &
            _dateEpoch.isSmallerThanValue(_epoch(to)),
      )
      ..orderBy([
        OrderingTerm.asc(_dateEpoch),
        OrderingTerm.asc(transactions.id),
      ]);
    return q.get().then(_mapDetails);
  }

  /// Suma (centavos) de confirmados del mes calendario local de [month].
  Stream<int> watchMonthTotal(DateTime month, {TxKind kind = TxKind.expense}) {
    final start = DateTime(month.year, month.month);
    final end = DateTime(month.year, month.month + 1);
    final sum = transactions.amountCents.sum();
    final q = selectOnly(transactions)
      ..addColumns([sum])
      ..where(
        transactions.status.equalsValue(TxStatus.confirmed) &
            transactions.kind.equalsValue(kind) &
            _dateEpoch.isBiggerOrEqualValue(_epoch(start)) &
            _dateEpoch.isSmallerThanValue(_epoch(end)),
      );
    return q.watchSingle().map((row) => row.read(sum) ?? 0);
  }

  TransactionsCompanion _localDate(TransactionsCompanion e) =>
      e.date.present ? e.copyWith(date: Value(e.date.value.toLocal())) : e;

  Future<int> insertTx(TransactionsCompanion entry) =>
      into(transactions).insert(_localDate(entry));

  Future<void> updateTx(Transaction tx) =>
      update(transactions).replace(tx.copyWith(date: tx.date.toLocal()));

  /// Escribe solo los campos presentes en [changes] (no pisa el resto de la
  /// fila con lo leído al abrir la pantalla).
  Future<void> patchTx(int id, TransactionsCompanion changes) =>
      (update(transactions)..where((t) => t.id.equals(id))).write(
        _localDate(changes.copyWith(id: const Value.absent())),
      );

  Future<void> deleteTx(int id) =>
      (delete(transactions)..where((t) => t.id.equals(id))).go();

  Future<List<Transaction>> getByIds(Iterable<int> ids) =>
      (select(transactions)..where((t) => t.id.isIn(ids))).get();

  /// Borra varios de una vez y devuelve las filas, para poder deshacer.
  Future<List<Transaction>> deleteMany(Iterable<int> ids) =>
      transaction(() async {
        final rows = await getByIds(ids);
        await (delete(transactions)..where((t) => t.id.isIn(ids))).go();
        return rows;
      });

  /// Deshace un [deleteMany].
  Future<void> restoreMany(List<Transaction> rows) => transaction(() async {
    for (final r in rows) {
      await restoreTx(r);
    }
  });

  /// Deshace un cambio en lote dejando las filas como estaban.
  Future<void> replaceMany(List<Transaction> rows) => transaction(() async {
    for (final r in rows) {
      await updateTx(r);
    }
  });

  /// Pone [categoryId] a los de [ids] que sean de tipo [kind] (una categoría
  /// de gasto no va en un ingreso). null = "Sin categoría" en gastos e
  /// ingresos. Las transferencias nunca tienen categoría. Devuelve cuántos.
  Future<int> setCategoryMany(
    Iterable<int> ids,
    int? categoryId,
    TxKind? kind,
  ) {
    final q = update(transactions)
      ..where(
        (t) =>
            t.id.isIn(ids) &
            (kind == null
                ? t.kind.equalsValue(TxKind.transfer).not()
                : t.kind.equalsValue(kind)),
      );
    return q.write(TransactionsCompanion(categoryId: Value(categoryId)));
  }

  /// Mueve a la billetera [accountId] los de [ids], salvo transferencias que
  /// quedarían con el mismo origen y destino. Devuelve cuántos.
  /// Moving to a wallet in another currency re-labels the amounts in it.
  Future<int> setAccountMany(Iterable<int> ids, int accountId) async {
    final account = await (select(
      accounts,
    )..where((a) => a.id.equals(accountId))).getSingle();
    final q = update(transactions)
      ..where(
        (t) =>
            t.id.isIn(ids) &
            (t.transferAccountId.isNull() |
                t.transferAccountId.equals(accountId).not()),
      );
    return q.write(
      TransactionsCompanion(
        accountId: Value(accountId),
        currency: Value(account.currency),
      ),
    );
  }

  Future<Transaction?> getByExternalId(String externalId) => (select(
    transactions,
  )..where((t) => t.externalId.equals(externalId))).getSingleOrNull();

  Future<Transaction?> getById(int id) =>
      (select(transactions)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Restaura un movimiento borrado (Deshacer), conservando su id. Si otra
  /// fila ocupa el mismo externalId (p. ej. volvió a llegar la notificación),
  /// esa fila se descarta y gana la restaurada.
  Future<void> restoreTx(Transaction t) {
    return transaction(() async {
      final ext = t.externalId;
      if (ext != null) {
        await (delete(
              transactions,
            )..where((r) => r.externalId.equals(ext) & r.id.equals(t.id).not()))
            .go();
      }
      await into(transactions)
          .insertOnConflictUpdate(t.copyWith(date: t.date.toLocal()));
    });
  }

  static bool _blank(String? s) => s == null || s.trim().isEmpty;

  /// Inserta, o si ya existe una con el mismo externalId la combina:
  /// - externalId vacío/null: insert directo.
  /// - Existente `pending` y nuevo `confirmed` (el usuario confirmó): el nuevo
  ///   gana en todos los campos presentes no nulos.
  /// - Cualquier otro caso: fill-only (solo completa counterparty,
  ///   description y categoryId vacíos). Nunca baja confirmed a pending ni toca
  ///   monto/tipo/fecha/cuenta de un confirmado.
  /// Devuelve el id de la fila resultante.
  Future<int> upsertByExternalId(TransactionsCompanion entry) {
    return transaction(() async {
      final raw = entry.externalId.present ? entry.externalId.value : null;
      final ext = raw?.trim();
      if (ext == null || ext.isEmpty) {
        return insertTx(entry.copyWith(externalId: const Value(null)));
      }
      entry = entry.copyWith(externalId: Value(ext));
      final existing = await (select(
        transactions,
      )..where((t) => t.externalId.equals(ext))).getSingleOrNull();
      if (existing == null) return insertTx(entry);

      final newStatus = entry.status.present
          ? entry.status.value
          : TxStatus.confirmed;
      final isConfirmation =
          existing.status == TxStatus.pending &&
          newStatus == TxStatus.confirmed;

      TransactionsCompanion patch;
      if (isConfirmation) {
        Value<T> keep<T extends Object>(Value<T?> v) =>
            v.present && v.value != null
            ? Value(v.value as T)
            : Value<T>.absent();
        patch = TransactionsCompanion(
          amountCents: entry.amountCents,
          kind: entry.kind,
          currency: entry.currency,
          date: entry.date.present
              ? Value(entry.date.value.toLocal())
              : const Value.absent(),
          description: keep(entry.description),
          counterparty: keep(entry.counterparty),
          categoryId: keep(entry.categoryId),
          accountId: entry.accountId,
          transferAccountId: entry.transferAccountId,
          transferAmountCents: entry.transferAmountCents,
          source: entry.source,
          status: const Value(TxStatus.confirmed),
        );
      } else {
        patch = TransactionsCompanion(
          description:
              _blank(existing.description) && !_blank(_s(entry.description))
              ? Value(_s(entry.description))
              : const Value.absent(),
          counterparty:
              _blank(existing.counterparty) && !_blank(_s(entry.counterparty))
              ? Value(_s(entry.counterparty))
              : const Value.absent(),
          categoryId:
              existing.categoryId == null &&
                  entry.categoryId.present &&
                  entry.categoryId.value != null
              ? entry.categoryId
              : const Value.absent(),
        );
      }
      await (update(
        transactions,
      )..where((t) => t.id.equals(existing.id))).write(patch);
      return existing.id;
    });
  }

  static String? _s(Value<String?> v) => v.present ? v.value : null;
}
