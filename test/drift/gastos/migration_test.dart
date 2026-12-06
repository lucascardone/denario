// dart format width=80
// ignore_for_file: unused_local_variable, unused_import
import 'package:drift/drift.dart' hide isNull;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:gastos/data/database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v2.dart' as v2;
import 'generated/schema_v3.dart' as v3;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  group('simple database migrations', () {
    // These simple tests verify all possible schema updates with a simple (no
    // data) migration. This is a quick way to ensure that written database
    // migrations properly alter the schema.
    const versions = GeneratedHelper.versions;
    for (final (i, fromVersion) in versions.indexed) {
      group('from $fromVersion', () {
        for (final toVersion in versions.skip(i + 1)) {
          test('to $toVersion', () async {
            final schema = await verifier.schemaAt(fromVersion);
            final db = AppDatabase(schema.newConnection());
            await verifier.migrateAndValidate(db, toVersion);
            await db.close();
          });
        }
      });
    }
  });

  test('migration from v1 to v2 keeps wallets and movements', () async {
    const oldAccounts = [
      v1.AccountsData(
        id: 1,
        name: 'Mercado Pago',
        type: 'mercadoPago',
        currency: 'ARS',
        sortOrder: 0,
        archived: 0,
      ),
      v1.AccountsData(
        id: 2,
        name: 'Efectivo',
        type: 'cash',
        currency: 'ARS',
        sortOrder: 1,
        archived: 0,
      ),
    ];
    const oldTx = v1.TransactionsData(
      id: 1,
      amountCents: 950000,
      kind: 'expense',
      currency: 'ARS',
      date: '2026-10-27T21:06:00.000-03:00',
      accountId: 1,
      source: 'share',
      externalId: '123456789012',
      status: 'confirmed',
      createdAt: '2026-10-27T21:07:00.000-03:00',
    );

    await verifier.testWithDataIntegrity(
      oldVersion: 1,
      newVersion: 2,
      createOld: v1.DatabaseAtV1.new,
      createNew: v2.DatabaseAtV2.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) {
        batch.insertAll(oldDb.accounts, oldAccounts);
        batch.insert(oldDb.transactions, oldTx);
      },
      validateItems: (newDb) async {
        final accounts = await newDb.select(newDb.accounts).get();
        expect(accounts.map((a) => a.initialBalanceCents), [0, 0]);
        expect(accounts.map((a) => a.color), [0xFF009EE3, 0xFF43A047]);
        final txs = await newDb.select(newDb.transactions).get();
        expect(txs.single.amountCents, 950000);
        expect(txs.single.externalId, '123456789012');
        expect(txs.single.transferAccountId, isNull);
        expect(await newDb.select(newDb.appSettings).get(), isEmpty);
      },
    );
  });

  test('migration from v2 to v3 adds the returns category once', () async {
    await verifier.testWithDataIntegrity(
      oldVersion: 2,
      newVersion: 3,
      createOld: v2.DatabaseAtV2.new,
      createNew: v3.DatabaseAtV3.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) {
        batch.insert(
          oldDb.categories,
          const v2.CategoriesData(
            id: 1,
            name: 'Sueldo',
            icon: 'payments',
            color: 0xFF2E7D32,
            kind: 'income',
            sortOrder: 0,
            archived: 0,
          ),
        );
      },
      validateItems: (newDb) async {
        final cats = await newDb.select(newDb.categories).get();
        final returns = cats.where((c) => c.name == 'Rendimientos').toList();
        expect(returns, hasLength(1));
        expect(returns.single.kind, 'income');
        expect(returns.single.sortOrder, 1);
        expect(await newDb.select(newDb.investmentValuations).get(), isEmpty);
      },
    );
  });

  test('migration from v4 to v5 adds the steps to the million', () async {
    final schema = await verifier.schemaAt(4);
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 5);
    final goals = await db.goalsDao.allGoals();
    expect(goals, hasLength(6));
    expect(goals.last.targetUsdCents, 100000000);
    await db.close();
  });
}
