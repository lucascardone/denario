import 'package:drift/drift.dart';

import '../database.dart';
import '../tables/accounts.dart';
import '../tables/transactions.dart';

part 'accounts_dao.g.dart';

/// Una billetera con su saldo actual (saldo inicial + movimientos
/// confirmados; las transferencias restan en el origen y suman en el
/// destino).
class AccountBalance {
  const AccountBalance(this.account, this.balanceCents);

  final Account account;
  final int balanceCents;
}

@DriftAccessor(tables: [Accounts, Transactions])
class AccountsDao extends DatabaseAccessor<AppDatabase>
    with _$AccountsDaoMixin {
  AccountsDao(super.db);

  /// Por defecto excluye las archivadas.
  Stream<List<Account>> watchAll({bool includeArchived = false}) {
    final q = select(accounts);
    if (!includeArchived) q.where((a) => a.archived.equals(false));
    q.orderBy([(a) => OrderingTerm.asc(a.sortOrder)]);
    return q.watch();
  }

  static const _balanceSql = '''
SELECT a.*, a.initial_balance_cents
  + COALESCE((SELECT SUM(CASE t.kind WHEN 'income' THEN t.amount_cents
                                     ELSE -t.amount_cents END)
              FROM transactions t
              WHERE t.account_id = a.id AND t.status = 'confirmed'), 0)
  + COALESCE((SELECT SUM(COALESCE(t.transfer_amount_cents, t.amount_cents))
              FROM transactions t
              WHERE t.transfer_account_id = a.id AND t.kind = 'transfer'
                AND t.status = 'confirmed'), 0) AS balance
FROM accounts a''';

  Selectable<AccountBalance> _balances(String where, List<Variable> vars) =>
      customSelect(
        '$_balanceSql $where ORDER BY a.sort_order, a.id',
        variables: vars,
        readsFrom: {accounts, transactions},
      ).map(
        (row) =>
            AccountBalance(accounts.map(row.data), row.read<int>('balance')),
      );

  /// Billeteras activas (o todas) con su saldo, en orden.
  Stream<List<AccountBalance>> watchBalances({bool includeArchived = false}) =>
      _balances(
        includeArchived ? '' : 'WHERE a.archived = 0',
        const [],
      ).watch();

  Future<int> balanceOf(int id) async => (await _balances('WHERE a.id = ?', [
    Variable.withInt(id),
  ]).getSingle()).balanceCents;

  Future<int> insertAccount(AccountsCompanion entry) async {
    final next = await customSelect(
      'SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM accounts',
      readsFrom: {accounts},
    ).getSingle();
    return into(accounts).insert(
      entry.sortOrder.present
          ? entry
          : entry.copyWith(sortOrder: Value(next.read<int>('n'))),
    );
  }

  /// Cambia la moneda de una billetera: sus movimientos pasan a esa moneda y
  /// el saldo queda en [balanceCents] (ya expresado en la nueva moneda). El
  /// historial de valores de una inversión empieza de nuevo.
  Future<void> changeCurrency(int id, String currency, int balanceCents) =>
      transaction(() async {
        await patchAccount(id, AccountsCompanion(currency: Value(currency)));
        await (update(transactions)..where((t) => t.accountId.equals(id)))
            .write(TransactionsCompanion(currency: Value(currency)));
        await customStatement(
          'DELETE FROM investment_valuations WHERE account_id = ?',
          [id],
        );
        await setBalance(id, balanceCents);
      });

  Future<void> patchAccount(int id, AccountsCompanion changes) =>
      (update(accounts)..where((a) => a.id.equals(id))).write(
        changes.copyWith(id: const Value.absent()),
      );

  /// Deja el saldo actual en [targetCents] moviendo el saldo inicial: no
  /// inventa un gasto ni un ingreso.
  Future<void> setBalance(int id, int targetCents) => transaction(() async {
    final account = await (select(
      accounts,
    )..where((a) => a.id.equals(id))).getSingle();
    final movements = await balanceOf(id) - account.initialBalanceCents;
    await patchAccount(
      id,
      AccountsCompanion(initialBalanceCents: Value(targetCents - movements)),
    );
  });

  /// Mercado Pago si existe; si no, la cuenta activa de menor sortOrder. Si
  /// no hay ninguna activa, recrea "Efectivo" (nunca devuelve null ni tira).
  Future<Account> defaultAccount() async {
    final mp = await mercadoPagoAccount();
    if (mp != null) return mp;
    final existing =
        await (select(accounts)
              ..where((a) => a.archived.equals(false))
              ..orderBy([(a) => OrderingTerm.asc(a.sortOrder)])
              ..limit(1))
            .getSingleOrNull();
    if (existing != null) return existing;
    final id = await into(accounts).insert(
      AccountsCompanion.insert(name: 'Efectivo', type: AccountType.cash),
    );
    return (select(accounts)..where((a) => a.id.equals(id))).getSingle();
  }

  /// La cuenta Mercado Pago no archivada, o null si no existe.
  Future<Account?> mercadoPagoAccount() =>
      (select(accounts)
            ..where(
              (a) =>
                  a.type.equalsValue(AccountType.mercadoPago) &
                  a.archived.equals(false),
            )
            ..orderBy([(a) => OrderingTerm.asc(a.sortOrder)])
            ..limit(1))
          .getSingleOrNull();

  Future<void> archiveAccount(int id) => _setArchived(id, true);

  Future<void> unarchiveAccount(int id) => _setArchived(id, false);

  Future<void> _setArchived(int id, bool value) =>
      (update(accounts)..where((a) => a.id.equals(id))).write(
        AccountsCompanion(archived: Value(value)),
      );
}
