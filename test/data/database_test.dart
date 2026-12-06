import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/data/database.dart';

TransactionsCompanion tx({
  required int accountId,
  int amount = 1000,
  TxKind kind = TxKind.expense,
  DateTime? date,
  TxStatus status = TxStatus.confirmed,
  String? externalId,
  int? categoryId,
  String? counterparty,
  String? description,
}) => TransactionsCompanion.insert(
  amountCents: amount,
  kind: kind,
  date: date ?? DateTime(2026, 5, 10),
  accountId: accountId,
  source: TxSource.manual,
  status: Value(status),
  externalId: Value(externalId),
  categoryId: Value(categoryId),
  counterparty: Value(counterparty),
  description: Value(description),
);

void main() {
  late AppDatabase db;
  late int accId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    accId = (await db.accountsDao.defaultAccount()).id;
  });
  tearDown(() => db.close());

  test('seed: 2 cuentas, 10 gastos, 4 ingresos', () async {
    expect(db.schemaVersion, 5);
    final accs = await db.accountsDao.watchAll().first;
    expect(accs.map((a) => a.name), ['Mercado Pago', 'Efectivo']);
    expect(
      (await db.accountsDao.defaultAccount()).type,
      AccountType.mercadoPago,
    );
    expect(
      (await db.categoriesDao.watchAll(kind: TxKind.expense).first).length,
      10,
    );
    expect(
      (await db.categoriesDao.watchAll(kind: TxKind.income).first).length,
      4,
    );
    expect((await db.categoriesDao.watchAll().first).length, 14);
  });

  test('watchMonthTotal excluye otros meses, pending e ingresos', () async {
    final t = db.transactionsDao;
    await t.insertTx(
      tx(accountId: accId, amount: 1000, date: DateTime(2026, 5, 1)),
    );
    await t.insertTx(
      tx(accountId: accId, amount: 2500, date: DateTime(2026, 5, 31, 23, 59)),
    );
    await t.insertTx(
      tx(accountId: accId, amount: 999, date: DateTime(2026, 4, 30, 23, 59)),
    );
    await t.insertTx(
      tx(accountId: accId, amount: 999, date: DateTime(2026, 6, 1)),
    );
    await t.insertTx(
      tx(accountId: accId, amount: 777, status: TxStatus.pending),
    );
    await t.insertTx(tx(accountId: accId, amount: 5000, kind: TxKind.income));
    expect(await t.watchMonthTotal(DateTime(2026, 5, 15)).first, 3500);
    expect(
      await t.watchMonthTotal(DateTime(2026, 5), kind: TxKind.income).first,
      5000,
    );
    expect(await t.watchMonthTotal(DateTime(2025, 1)).first, 0);
  });

  test('watchRecent: orden, join y filtro por status', () async {
    final t = db.transactionsDao;
    final cat = (await db.categoriesDao.watchAll().first).first;
    await t.insertTx(
      tx(accountId: accId, date: DateTime(2026, 5, 1), description: 'viejo'),
    );
    await t.insertTx(
      tx(
        accountId: accId,
        date: DateTime(2026, 5, 2),
        categoryId: cat.id,
        description: 'nuevo',
      ),
    );
    await t.insertTx(tx(accountId: accId, status: TxStatus.pending));
    final list = await t.watchRecent().first;
    expect(list.map((e) => e.transaction.description), ['nuevo', 'viejo']);
    expect(list.first.category?.id, cat.id);
    expect(list.last.category, isNull);
    expect(list.first.account.id, accId);
    expect((await t.watchRecent(status: TxStatus.pending).first).length, 1);
  });

  test('upsertByExternalId: inserta, actualiza sin duplicar, conserva '
      'categoría', () async {
    final t = db.transactionsDao;
    final cat = (await db.categoriesDao.watchAll().first).first;
    final id1 = await t.upsertByExternalId(
      tx(
        accountId: accId,
        externalId: 'OP1',
        amount: 100,
        status: TxStatus.pending,
        categoryId: cat.id,
      ),
    );
    final id2 = await t.upsertByExternalId(
      tx(
        accountId: accId,
        externalId: 'OP1',
        amount: 150,
        counterparty: 'Kiosco',
      ),
    );
    expect(id2, id1);
    final row = (await t.getById(id1))!;
    expect(row.amountCents, 150);
    expect(row.counterparty, 'Kiosco');
    expect(row.categoryId, cat.id);
    expect(row.status, TxStatus.confirmed);
    expect((await t.watchRecent().first).length, 1);
    expect((await t.watchRecent(status: TxStatus.pending).first).length, 0);
  });

  test('externalId es UNIQUE en insert directo', () async {
    final t = db.transactionsDao;
    await t.insertTx(tx(accountId: accId, externalId: 'X'));
    await expectLater(
      t.insertTx(tx(accountId: accId, externalId: 'X')),
      throwsA(anything),
    );
    await t.insertTx(tx(accountId: accId));
    await t.insertTx(tx(accountId: accId)); // nulls permitidos
  });

  test('borrar categoría deja categoryId null', () async {
    final t = db.transactionsDao;
    final cat = (await db.categoriesDao.watchAll().first).first;
    final id = await t.insertTx(tx(accountId: accId, categoryId: cat.id));
    await db.categoriesDao.deleteCategory(cat.id);
    expect((await t.getById(id))!.categoryId, isNull);
  });

  test(
    'merchant rules: learn / categoryFor case-insensitive y upsert',
    () async {
      final cats = await db.categoriesDao.watchAll().first;
      final r = db.merchantRulesDao;
      await r.learn('  Carrefour ', cats[0].id);
      expect(await r.categoryFor('CARREFOUR EXPRESS SUC 3'), cats[0].id);
      expect(await r.categoryFor('Disco'), isNull);
      await r.learn('carrefour', cats[1].id);
      expect(await r.categoryFor('carrefour'), cats[1].id);
      expect((await db.select(db.merchantRules).get()).length, 1);
    },
  );
}
