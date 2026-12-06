import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/data/backup/backup_service.dart';
import 'package:gastos/data/database.dart';

String _strip(String json) =>
    json.replaceAll(RegExp(r'"exportedAt": "[^"]*"'), '');

void main() {
  late AppDatabase a;
  late AppDatabase b;

  setUp(() {
    a = AppDatabase(NativeDatabase.memory());
    b = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() async {
    await a.close();
    await b.close();
  });

  Future<void> fill() async {
    final acc = await a.accountsDao.defaultAccount();
    final cat = (await a.categoriesDao.watchAll().first).first;
    await a.transactionsDao.insertTx(
      TransactionsCompanion.insert(
        amountCents: 1234567,
        kind: TxKind.expense,
        date: DateTime(2026, 5, 10, 14, 30),
        accountId: acc.id,
        source: TxSource.share,
        categoryId: Value(cat.id),
        externalId: const Value('OP1'),
        description: const Value('Compra; "rara"'),
        counterparty: const Value('Kiosco'),
      ),
    );
    await a.transactionsDao.insertTx(
      TransactionsCompanion.insert(
        amountCents: 500,
        kind: TxKind.income,
        date: DateTime(2026, 5, 11),
        accountId: acc.id,
        source: TxSource.manual,
        status: const Value(TxStatus.pending),
      ),
    );
    await a.merchantRulesDao.learn('kiosco', cat.id);
    await a
        .into(a.budgets)
        .insert(
          BudgetsCompanion.insert(
            amountCents: 100000,
            period: BudgetPeriod.monthly,
            categoryId: Value(cat.id),
          ),
        );
    await a.categoriesDao.archiveCategory(cat.id);
  }

  test('roundtrip export -> import deja todo igual', () async {
    await fill();
    final json = await BackupService(a).exportJson();
    await BackupService(b).importJson(json);
    expect(_strip(await BackupService(b).exportJson()), _strip(json));
    final tx = await b.select(b.transactions).get();
    expect(tx.length, 2);
    expect(tx.first.amountCents, 1234567);
    expect(
      tx.first.date.isAtSameMomentAs(DateTime(2026, 5, 10, 14, 30)),
      isTrue,
    );
    expect((await b.select(b.categories).get()).any((c) => c.archived), isTrue);
  });

  test('import inválido no toca nada', () async {
    await fill();
    final svc = BackupService(a);
    final before = _strip(await svc.exportJson());
    for (final bad in [
      'no es json',
      '{"format":"otro"}',
      '{"format":"gastos-backup","schemaVersion":99}',
      '{"format":"gastos-backup","schemaVersion":1,"accounts":[]}',
    ]) {
      await expectLater(svc.importJson(bad), throwsA(isA<BackupException>()));
    }
    // Referencia rota: falla dentro de la transacción -> rollback.
    final good = await svc.exportJson();
    final broken = good.replaceFirst('"accountId": 1', '"accountId": 777');
    expect(broken, isNot(good));
    await expectLater(svc.importJson(broken), throwsA(isA<BackupException>()));
    expect(_strip(await svc.exportJson()), before);
  });

  test('exportCsv: BOM, separador ; y coma decimal', () async {
    await fill();
    final csv = await BackupService(a).exportCsv();
    expect(csv.startsWith('﻿'), isTrue);
    final lines = csv.trim().split('\r\n');
    expect(lines.length, 2);
    expect(lines[1], contains('12345,67'));
    expect(lines[1], contains('gasto'));
    expect(lines[1], contains('"Compra; ""rara"""'));
  });
}
