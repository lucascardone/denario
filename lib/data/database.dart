import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../domain/enums.dart';
import 'daos/accounts_dao.dart';
import 'daos/categories_dao.dart';
import 'daos/goals_dao.dart';
import 'daos/investments_dao.dart';
import 'daos/merchant_rules_dao.dart';
import 'daos/reflections_dao.dart';
import 'daos/settings_dao.dart';
import 'daos/transactions_dao.dart';
import 'database.steps.dart';
import 'seed.dart';
import 'tables/accounts.dart';
import 'tables/app_settings.dart';
import 'tables/budgets.dart';
import 'tables/categories.dart';
import 'tables/goals.dart';
import 'tables/investment_valuations.dart';
import 'tables/merchant_rules.dart';
import 'tables/transactions.dart';

export '../domain/enums.dart';
export 'daos/accounts_dao.dart' show AccountBalance;
export 'daos/transactions_dao.dart' show TransactionWithDetails;

part 'database.g.dart';

/// Base de datos local (SQLite vía Drift).
@DriftDatabase(
  tables: [
    Accounts,
    Categories,
    Transactions,
    MerchantRules,
    Budgets,
    AppSettings,
    InvestmentValuations,
    Goals,
    NetWorthSnapshots,
    MonthlyReflections,
  ],
  daos: [
    TransactionsDao,
    CategoriesDao,
    AccountsDao,
    MerchantRulesDao,
    SettingsDao,
    InvestmentsDao,
    GoalsDao,
    ReflectionsDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// [executor] permite inyectar `NativeDatabase.memory()` en los tests.
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'gastos'));

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await seedDatabase(this);
    },
    onUpgrade: stepByStep(
      from1To2: (m, schema) async {
        // Billeteras con saldo y color, transferencias y preferencias.
        await m.addColumn(schema.accounts, schema.accounts.initialBalanceCents);
        await m.addColumn(schema.accounts, schema.accounts.color);
        await m.addColumn(
          schema.transactions,
          schema.transactions.transferAccountId,
        );
        await m.createTable(schema.appSettings);
        await customStatement(
          "UPDATE accounts SET color = 0xFF009EE3 WHERE type = 'mercadoPago'",
        );
        await customStatement(
          "UPDATE accounts SET color = 0xFF43A047 WHERE type = 'cash'",
        );
      },
      from2To3: (m, schema) async {
        // Inversiones: historial de valores y categoría de rendimientos.
        await m.createTable(schema.investmentValuations);
        await customStatement('''
INSERT INTO categories (name, icon, color, kind, sort_order, archived)
SELECT 'Rendimientos', 'trending_up', 0xFF8E24AA, 'income',
       COALESCE(MAX(sort_order), -1) + 1, 0
FROM categories WHERE kind = 'income'
  AND NOT EXISTS (SELECT 1 FROM categories WHERE name = 'Rendimientos')''');
      },
      from3To4: (m, schema) async {
        // Billeteras en dólares: lo que entra en una transferencia entre
        // monedas.
        await m.addColumn(
          schema.transactions,
          schema.transactions.transferAmountCents,
        );
      },
      from4To5: (m, schema) async {
        // Objetivos, foto mensual del patrimonio y reflexiones de fin de mes.
        await m.createTable(schema.goals);
        await m.createTable(schema.netWorthSnapshots);
        await m.createTable(schema.monthlyReflections);
        for (final (name, cents) in kDefaultGoals) {
          await customStatement(
            'INSERT INTO goals (name, target_usd_cents) VALUES (?, ?)',
            [name, cents],
          );
        }
      },
    ),
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
