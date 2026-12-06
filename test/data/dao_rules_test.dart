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

  group('upsertByExternalId', () {
    test('externalId vacío inserta siempre; trim dedupe', () async {
      final t = db.transactionsDao;
      final a = await t.upsertByExternalId(
        tx(accountId: accId, externalId: ' '),
      );
      final b = await t.upsertByExternalId(
        tx(accountId: accId, externalId: ''),
      );
      expect(a, isNot(b));
      expect((await t.getById(a))!.externalId, isNull);
      final c = await t.upsertByExternalId(
        tx(accountId: accId, externalId: ' Z1 '),
      );
      final d = await t.upsertByExternalId(
        tx(accountId: accId, externalId: 'Z1'),
      );
      expect(d, c);
      expect((await t.getById(c))!.externalId, 'Z1');
    });

    test(
      'confirmado existente + nuevo pending: solo completa vacíos',
      () async {
        final t = db.transactionsDao;
        final cat = (await db.categoriesDao.watchAll().first).first;
        final id = await t.upsertByExternalId(
          tx(
            accountId: accId,
            externalId: 'A',
            amount: 500,
            description: 'mío',
          ),
        );
        final id2 = await t.upsertByExternalId(
          tx(
            accountId: accId,
            externalId: 'A',
            amount: 999,
            status: TxStatus.pending,
            counterparty: 'Kiosco',
            description: 'otra',
            categoryId: cat.id,
          ),
        );
        expect(id2, id);
        final row = (await t.getById(id))!;
        expect(row.amountCents, 500);
        expect(row.status, TxStatus.confirmed);
        expect(row.description, 'mío');
        expect(row.counterparty, 'Kiosco');
        expect(row.categoryId, cat.id);
      },
    );

    test('pending existente + pending nuevo: fill-only', () async {
      final t = db.transactionsDao;
      final id = await t.upsertByExternalId(
        tx(
          accountId: accId,
          externalId: 'B',
          amount: 100,
          status: TxStatus.pending,
        ),
      );
      await t.upsertByExternalId(
        tx(
          accountId: accId,
          externalId: 'B',
          amount: 200,
          status: TxStatus.pending,
          counterparty: 'X',
        ),
      );
      final row = (await t.getById(id))!;
      expect(row.amountCents, 100);
      expect(row.counterparty, 'X');
      expect(row.status, TxStatus.pending);
    });

    test('pending existente + confirmed nuevo: gana el nuevo, sin pisar '
        'con null', () async {
      final t = db.transactionsDao;
      final id = await t.upsertByExternalId(
        tx(
          accountId: accId,
          externalId: 'C',
          amount: 100,
          status: TxStatus.pending,
          counterparty: 'Notif',
        ),
      );
      await t.upsertByExternalId(
        tx(
          accountId: accId,
          externalId: 'C',
          amount: 123,
          description: 'desde comprobante',
        ),
      );
      final row = (await t.getById(id))!;
      expect(row.amountCents, 123);
      expect(row.status, TxStatus.confirmed);
      expect(row.counterparty, 'Notif');
      expect(row.description, 'desde comprobante');
    });

    test('share confirmado y editado, llega notificación pending: nada '
        'cambia', () async {
      final t = db.transactionsDao;
      final id = await t.upsertByExternalId(
        tx(accountId: accId, externalId: 'D', amount: 700, counterparty: 'Ed'),
      );
      final row0 = (await t.getById(id))!;
      await t.updateTx(
        row0.copyWith(amountCents: 800, description: const Value('editado')),
      );
      final before = (await t.getById(id))!;
      final id2 = await t.upsertByExternalId(
        tx(
          accountId: accId,
          externalId: 'D',
          amount: 700,
          status: TxStatus.pending,
          counterparty: 'Otro',
          description: 'otro',
          date: DateTime(2026, 1, 1),
        ),
      );
      expect(id2, id);
      expect(await t.getById(id), before);
    });
  });

  test('fechas: UTC se normaliza a local y cuenta en el mes local', () async {
    final t = db.transactionsDao;
    final utc = DateTime.utc(2026, 11, 1, 1, 0);
    final local = utc.toLocal();
    final id = await t.insertTx(tx(accountId: accId, amount: 1234, date: utc));
    final row = (await t.getById(id))!;
    expect(row.date.isUtc, isFalse);
    expect(row.date.isAtSameMomentAs(utc), isTrue);
    final month = DateTime(local.year, local.month);
    final other = DateTime(local.year, local.month + 1);
    expect(await t.watchMonthTotal(month).first, 1234);
    expect(await t.watchMonthTotal(other).first, 0);
    expect((await t.watchMonth(month).first).length, 1);
    if (local.timeZoneOffset == const Duration(hours: -3)) {
      // Argentina: 01:00Z del 1/11 es 22:00 del 31/10.
      expect(await t.watchMonthTotal(DateTime(2026, 10)).first, 1234);
    }
  });

  test('watchRecent ordena por instante con offsets mezclados', () async {
    final t = db.transactionsDao;
    for (final (h, d) in [(12, 'a'), (13, 'b'), (11, 'c')]) {
      await t.insertTx(
        tx(
          accountId: accId,
          date: DateTime.utc(2026, 5, 10, h),
          description: d,
        ),
      );
    }
    final l = await t.watchRecent().first;
    expect(l.map((e) => e.transaction.description), ['b', 'a', 'c']);
  });

  test('watchMonth: solo confirmados del mes, date desc', () async {
    final t = db.transactionsDao;
    await t.insertTx(
      tx(accountId: accId, date: DateTime(2026, 5, 3), description: 'x'),
    );
    await t.insertTx(
      tx(accountId: accId, date: DateTime(2026, 5, 20), description: 'y'),
    );
    await t.insertTx(
      tx(
        accountId: accId,
        date: DateTime(2026, 5, 21),
        status: TxStatus.pending,
      ),
    );
    await t.insertTx(tx(accountId: accId, date: DateTime(2026, 6, 1)));
    final l = await t.watchMonth(DateTime(2026, 5, 9)).first;
    expect(l.map((e) => e.transaction.description), ['y', 'x']);
  });

  test('createdAt se completa con hora local', () async {
    final t = db.transactionsDao;
    final id = await t.insertTx(tx(accountId: accId));
    final c = (await t.getById(id))!.createdAt;
    expect(DateTime.now().difference(c).inMinutes.abs() < 1, isTrue);
  });

  test('categorías: archivar, contar movimientos, parentId setNull', () async {
    final cd = db.categoriesDao;
    final cat = (await cd.watchAll().first).first;
    final child = await cd.insertCategory(
      CategoriesCompanion.insert(
        name: 'Hija',
        icon: 'x',
        color: 1,
        kind: TxKind.expense,
        parentId: Value(cat.id),
      ),
    );
    await db.transactionsDao.insertTx(tx(accountId: accId, categoryId: cat.id));
    expect(await cd.countTransactionsForCategory(cat.id), 1);
    await cd.archiveCategory(cat.id);
    expect((await cd.watchAll().first).any((c) => c.id == cat.id), isFalse);
    expect(
      (await cd.watchAll(includeArchived: true).first).any(
        (c) => c.id == cat.id,
      ),
      isTrue,
    );
    await cd.unarchiveCategory(cat.id);
    expect((await cd.watchAll().first).any((c) => c.id == cat.id), isTrue);
    await cd.deleteCategory(cat.id);
    expect((await cd.getById(child))!.parentId, isNull);
  });

  test(
    'cuentas: defaultAccount no tira sin cuentas; mercadoPagoAccount',
    () async {
      final a = db.accountsDao;
      expect((await a.mercadoPagoAccount())!.type, AccountType.mercadoPago);
      for (final acc in await a.watchAll().first) {
        await a.archiveAccount(acc.id);
      }
      expect(await a.mercadoPagoAccount(), isNull);
      final d = await a.defaultAccount();
      expect(d.type, AccountType.cash);
      expect((await a.watchAll().first).length, 1);
    },
  );

  test('restoreTx: conserva id y no tira si el externalId ya existe', () async {
    final t = db.transactionsDao;
    final id = await t.insertTx(
      tx(accountId: accId, externalId: 'R', amount: 42),
    );
    final orig = (await t.getById(id))!;
    await t.deleteTx(id);
    await t.insertTx(tx(accountId: accId, externalId: 'R', amount: 1));
    await t.restoreTx(orig);
    expect(await t.getById(id), orig);
    await t.restoreTx(orig);
    expect((await t.watchRecent().first).length, 1);
  });
}
