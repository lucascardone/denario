import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/data/backup/backup_service.dart';
import 'package:gastos/data/database.dart';

void main() {
  late AppDatabase db;
  late int mp;
  late int cash;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final accounts = await db.accountsDao.watchAll().first;
    mp = accounts.firstWhere((a) => a.type == AccountType.mercadoPago).id;
    cash = accounts.firstWhere((a) => a.type == AccountType.cash).id;
  });
  tearDown(() => db.close());

  Future<void> add(
    int accountId,
    int cents,
    TxKind kind, {
    int? to,
    TxStatus status = TxStatus.confirmed,
  }) => db.transactionsDao.insertTx(
    TransactionsCompanion.insert(
      amountCents: cents,
      kind: kind,
      date: DateTime(2026, 10, 20),
      accountId: accountId,
      source: TxSource.manual,
      status: Value(status),
      transferAccountId: Value(to),
    ),
  );

  Future<Map<int, int>> balances() async => {
    for (final b in await db.accountsDao.watchBalances().first)
      b.account.id: b.balanceCents,
  };

  test('balance = initial + incomes - expenses, pending ignored', () async {
    await db.accountsDao.patchAccount(
      mp,
      const AccountsCompanion(initialBalanceCents: Value(100000)),
    );
    await add(mp, 30000, TxKind.expense);
    await add(mp, 5000, TxKind.income);
    await add(mp, 99999, TxKind.expense, status: TxStatus.pending);
    expect((await balances())[mp], 75000);
  });

  test('a transfer moves money and is not an expense of the month', () async {
    await add(mp, 20000, TxKind.transfer, to: cash);
    final b = await balances();
    expect(b[mp], -20000);
    expect(b[cash], 20000);
    final spent = await db.transactionsDao
        .watchMonthTotal(DateTime(2026, 10))
        .first;
    expect(spent, 0);
  });

  test('setBalance adjusts the initial balance, not the movements', () async {
    await add(mp, 30000, TxKind.expense);
    await db.accountsDao.setBalance(mp, 500000);
    expect((await balances())[mp], 500000);
    final txs = await db.select(db.transactions).get();
    expect(txs, hasLength(1));
  });

  test('wallet movements include incoming transfers', () async {
    await add(mp, 20000, TxKind.transfer, to: cash);
    await add(cash, 1000, TxKind.expense);
    final rows = await db.transactionsDao.watchRecent(accountId: cash).first;
    expect(rows, hasLength(2));
    final transfer = rows.firstWhere(
      (r) => r.transaction.kind == TxKind.transfer,
    );
    expect(transfer.account.id, mp);
    expect(transfer.toAccount?.id, cash);
  });

  test('new wallets go last', () async {
    final id = await db.accountsDao.insertAccount(
      AccountsCompanion.insert(name: 'Banco', type: AccountType.bank),
    );
    final all = await db.accountsDao.watchAll().first;
    expect(all.last.id, id);
  });

  group('owner names', () {
    test('are deduplicated and the newest goes first', () async {
      final s = db.settingsDao;
      expect(await s.ownerNames(), isEmpty);
      await s.addOwnerName('Juan Pérez');
      await s.addOwnerName('  ');
      await s.addOwnerName('Juan Pérez de Tal');
      await s.addOwnerName('juan pérez');
      expect(await s.ownerNames(), ['juan pérez', 'Juan Pérez de Tal']);
    });
  });

  group('backup v2', () {
    test('round-trips balances, transfers and settings', () async {
      await db.accountsDao.patchAccount(
        mp,
        const AccountsCompanion(initialBalanceCents: Value(12345)),
      );
      await add(mp, 20000, TxKind.transfer, to: cash);
      await db.settingsDao.addOwnerName('Juan Pérez');
      final service = BackupService(db);
      final json = await service.exportJson();

      final other = AppDatabase(NativeDatabase.memory());
      addTearDown(other.close);
      await BackupService(other).importJson(json);
      final b = {
        for (final x in await other.accountsDao.watchBalances().first)
          x.account.id: x.balanceCents,
      };
      expect(b[mp], 12345 - 20000);
      expect(b[cash], 20000);
      expect(await other.settingsDao.ownerNames(), ['Juan Pérez']);
    });

    test('a v1 backup imports with zero balances', () async {
      final map = jsonDecode(
        await BackupService(db).exportJson(),
      ) as Map<String, Object?>;
      map['schemaVersion'] = 1;
      map.remove('settings');
      for (final a in map['accounts']! as List) {
        (a as Map)
          ..remove('initialBalanceCents')
          ..remove('color');
      }
      await BackupService(db).importJson(jsonEncode(map));
      expect((await balances()).values, everyElement(0));
    });

    test('CSV marks transfers and their destination', () async {
      await add(mp, 20000, TxKind.transfer, to: cash);
      final csv = await BackupService(db).exportCsv();
      expect(csv, contains('transferencia;200,00;;Mercado Pago;;;Efectivo'));
    });
  });

  group('bulk edits', () {
    test('category only for matching kinds, never transfers', () async {
      await add(mp, 100, TxKind.expense);
      await add(mp, 200, TxKind.income);
      await add(mp, 300, TxKind.transfer, to: cash);
      final ids = (await db.select(db.transactions).get()).map((t) => t.id);
      final cat =
          (await db.categoriesDao.watchAll(kind: TxKind.expense).first).first;
      final n = await db.transactionsDao.setCategoryMany(
        ids,
        cat.id,
        TxKind.expense,
      );
      expect(n, 1);
      expect(await db.transactionsDao.setCategoryMany(ids, null, null), 2);
    });

    test('move wallet skips a transfer that would point to itself', () async {
      await add(mp, 100, TxKind.expense);
      await add(mp, 300, TxKind.transfer, to: cash);
      final ids = (await db.select(db.transactions).get()).map((t) => t.id);
      expect(await db.transactionsDao.setAccountMany(ids, cash), 1);
    });

    test('deleteMany + restoreMany round-trip', () async {
      await add(mp, 100, TxKind.expense);
      await add(mp, 200, TxKind.expense);
      final ids = (await db.select(db.transactions).get()).map((t) => t.id);
      final rows = await db.transactionsDao.deleteMany(ids.toList());
      expect(await db.select(db.transactions).get(), isEmpty);
      await db.transactionsDao.restoreMany(rows);
      expect(await db.select(db.transactions).get(), hasLength(2));
    });
  });

  group('dollars', () {
    test('buying dollars moves pesos out and dollars in', () async {
      final usd = await db.accountsDao.insertAccount(
        AccountsCompanion.insert(
          name: 'Dólar billete',
          type: AccountType.cash,
          currency: const Value('USD'),
        ),
      );
      await db.transactionsDao.insertTx(
        TransactionsCompanion.insert(
          amountCents: 15450000,
          kind: TxKind.transfer,
          date: DateTime(2026, 10, 20),
          accountId: mp,
          source: TxSource.manual,
          transferAccountId: Value(usd),
          transferAmountCents: const Value(10000),
        ),
      );
      final b = await balances();
      expect(b[mp], -15450000);
      expect(b[usd], 10000);
    });

    test('changing a wallet currency keeps the typed balance', () async {
      await add(mp, 5000, TxKind.expense);
      await db.accountsDao.changeCurrency(mp, 'USD', 90000);
      final acc = (await db.accountsDao.watchAll().first).firstWhere(
        (a) => a.id == mp,
      );
      expect(acc.currency, 'USD');
      expect((await balances())[mp], 90000);
      final txs = await db.select(db.transactions).get();
      expect(txs.single.currency, 'USD');
    });

    test('Mercado Pago is the default wallet', () async {
      await db.accountsDao.patchAccount(
        mp,
        const AccountsCompanion(sortOrder: Value(5)),
      );
      expect((await db.accountsDao.defaultAccount()).id, mp);
    });
  });
}
