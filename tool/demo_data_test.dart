// Builds a backup with made-up data, for screenshots and for trying the app
// without real money in it: `flutter test tool/demo_data_test.dart` writes
// build/denario-demo.json, which Ajustes > Importar backup reads.
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/data/backup/backup_service.dart';
import 'package:gastos/data/daos/settings_dao.dart';
import 'package:gastos/data/database.dart';

void main() {
  test('demo backup', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final cats = {
      for (final c in await db.select(db.categories).get()) c.name: c.id,
    };
    final mp = (await db.accountsDao.mercadoPagoAccount())!;
    await db.accountsDao.patchAccount(
      mp.id,
      const AccountsCompanion(initialBalanceCents: Value(48000000)),
    );
    final cash = (await db.select(db.accounts).get())
        .firstWhere((a) => a.type == AccountType.cash)
        .id;
    await db.accountsDao.patchAccount(
      cash,
      const AccountsCompanion(initialBalanceCents: Value(4500000)),
    );
    final invest = await db.accountsDao.insertAccount(
      AccountsCompanion.insert(
        name: 'Inversiones',
        type: AccountType.investment,
        sortOrder: const Value(2),
        color: const Value(0xFF7E57C2),
        initialBalanceCents: const Value(320000000),
      ),
    );

    var op = 100000000000;
    Future<void> tx(
      DateTime date,
      int pesos,
      String counterparty,
      String? category, {
      TxKind kind = TxKind.expense,
      int? account,
      int? to,
    }) => db.transactionsDao.insertTx(
      TransactionsCompanion.insert(
        amountCents: pesos * 100,
        kind: kind,
        date: date,
        accountId: account ?? mp.id,
        transferAccountId: Value(to),
        source: TxSource.share,
        counterparty: Value(counterparty),
        categoryId: Value(category == null ? null : cats[category]),
        externalId: Value('${op++}'),
      ),
    );

    for (final (m, factor) in [(10, 0.9), (11, 1.0), (12, 1.0)]) {
      int p(int v) => (v * factor).round();
      DateTime d(int day, [int h = 12]) => DateTime(2026, m, day, h);
      await tx(d(1, 9), 1450000, 'Sueldo', 'Sueldo', kind: TxKind.income);
      await tx(d(1, 10), p(380000), 'Inmobiliaria Sur', 'Alquiler');
      await tx(d(2), p(62350), 'Supermercado Día', 'Supermercado');
      await tx(d(2, 21), p(18900), 'PedidosYa', 'Comida/Delivery');
      await tx(d(3, 8), p(4000), 'SUBE', 'Transporte');
      await tx(d(4), p(31200), 'Edesur', 'Servicios');
      await tx(d(4, 15), p(9990), 'Spotify', 'Suscripciones');
      await tx(d(5, 20), p(27500), 'Bar La Esquina', 'Salidas');
      await tx(d(5, 13), p(45000), 'Martina Ruiz', 'Transferencias a personas');
      await tx(d(6, 11), p(14800), 'Farmacia Central', 'Salud');
      await tx(d(6, 19), 12000, 'Verdulería', null, account: cash);
      if (m != 12) {
        await tx(d(10), p(88400), 'Coto', 'Supermercado');
        await tx(d(14, 22), p(23600), 'Rappi', 'Comida/Delivery');
        await tx(d(18), p(54000), 'Metrogas', 'Servicios');
        await tx(d(20), p(41000), 'Cine Hoyts', 'Salidas');
        await tx(
          d(22),
          25000,
          'Pablo Díaz',
          'Transferencias recibidas',
          kind: TxKind.income,
        );
        await tx(
          d(25),
          300000,
          'Inversiones',
          null,
          kind: TxKind.transfer,
          to: invest,
        );
      }
    }

    await db.investmentsDao.addValuation(
      invest,
      323500000,
      date: DateTime(2026, 11, 1),
    );
    await db.investmentsDao.addValuation(
      invest,
      392800000,
      date: DateTime(2026, 12, 5),
    );
    await db.goalsDao.addGoal('Fondo de emergencia', 500000);
    await db.goalsDao.addGoal('Viaje', 1200000);
    await db.goalsDao.addGoal('Auto', 2500000);
    await db.settingsDao.setValue(SettingsDao.usdRateKey, '166000');

    final out = File('build/denario-demo.json')..createSync(recursive: true);
    out.writeAsStringSync(await BackupService(db).exportJson());
    await db.close();
  });
}
