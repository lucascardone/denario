import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/export/claude_report.dart';
import 'package:gastos/domain/categorizer.dart';

void main() {
  late AppDatabase db;
  late int mp;
  final now = DateTime(2026, 10, 31, 12);

  setUpAll(initLocale);
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    mp = (await db.accountsDao.mercadoPagoAccount())!.id;
  });
  tearDown(() => db.close());

  Future<int> category(String name) async =>
      (await db.categoriesDao.watchAll().first)
          .firstWhere((c) => c.name == name)
          .id;

  Future<void> add(
    int cents,
    TxKind kind,
    DateTime date, {
    String? counterparty,
    int? categoryId,
    int? accountId,
    int? to,
  }) => db.transactionsDao.insertTx(
    TransactionsCompanion.insert(
      amountCents: cents,
      kind: kind,
      date: date,
      accountId: accountId ?? mp,
      source: TxSource.manual,
      counterparty: Value(counterparty),
      categoryId: Value(categoryId),
      transferAccountId: Value(to),
    ),
  );

  test('report has the prompt, repeated expenses and hides people', () async {
    final food = await category('Comida/Delivery');
    final people = await category(kTransfersToPeopleCategory);
    for (var d = 1; d <= 4; d++) {
      await add(
        150000,
        TxKind.expense,
        DateTime(2026, 10, d),
        counterparty: 'Kiosco El Sol',
        categoryId: food,
      );
    }
    await add(
      950000,
      TxKind.expense,
      DateTime(2026, 10, 20),
      counterparty: 'María Laura Gómez',
      categoryId: people,
    );

    final md = await ClaudeReportService(db).build(months: 3, now: now);
    expect(md, contains('Sos mi asesor de finanzas personales'));
    expect(md, contains('## Resumen por mes'));
    expect(md, contains('| Kiosco El Sol | Comida/Delivery | 4 |'));
    expect(md, contains('Persona 1'));
    expect(md, isNot(contains('María')));
    expect(md, contains('fecha;tipo;monto;moneda;categoria;billetera'));

    final open = await ClaudeReportService(db)
        .build(months: 3, now: now, hidePeople: false);
    expect(open, contains('María Laura Gómez'));
  });

  test('investments show contributions, value and gain', () async {
    final iol = await db.accountsDao.insertAccount(
      AccountsCompanion.insert(name: 'IOL', type: AccountType.investment),
    );
    await db.investmentsDao.ensureBaseline(iol); // value 0
    await add(1000000, TxKind.transfer, DateTime.now(), to: iol);
    await db.investmentsDao.addValuation(
      iol,
      1120000,
      date: DateTime.now().add(const Duration(minutes: 1)),
    );
    final p = await db.investmentsDao.performance(iol);
    expect(p.contributedCents, 1000000);
    expect(p.valueCents, 1120000);
    expect(p.gainCents, 120000);
    expect(p.returnPct, closeTo(12, 0.001));

    final returns = await category(kInvestmentReturnsCategory);
    await add(5000, TxKind.income, now, categoryId: returns);
    final md = await ClaudeReportService(db).build(months: 1, now: now);
    expect(md, contains('## Inversiones'));
    expect(md, contains('| IOL |'));
    expect(md, contains('12.0%'));
    expect(md, contains('Rendimientos cobrados'));
  });
}
