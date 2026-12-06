import 'package:drift/drift.dart';

import '../domain/categorizer.dart';
import 'database.dart';

const _expenses = <(String, String, int)>[
  ('Supermercado', 'shopping_cart', 0xFF4CAF50),
  ('Comida/Delivery', 'restaurant', 0xFFFF7043),
  ('Transporte', 'directions_bus', 0xFF42A5F5),
  ('Servicios', 'bolt', 0xFFFFCA28),
  ('Alquiler', 'home', 0xFF8D6E63),
  ('Salud', 'local_hospital', 0xFFEF5350),
  ('Salidas', 'local_bar', 0xFFAB47BC),
  ('Suscripciones', 'subscriptions', 0xFF26C6DA),
  (kTransfersToPeopleCategory, 'people', 0xFF5C6BC0),
  ('Otros', 'more_horiz', 0xFF90A4AE),
];

const _incomes = <(String, String, int)>[
  ('Sueldo', 'payments', 0xFF2E7D32),
  (kTransfersReceivedCategory, 'call_received', 0xFF00ACC1),
  (kInvestmentReturnsCategory, 'trending_up', 0xFF8E24AA),
  ('Otros ingresos', 'add_card', 0xFF7CB342),
];

/// Escalones que v5 cargó a quien ya usaba la app (migración). Una
/// instalación nueva arranca sin objetivos: cada uno pone los suyos.
const kDefaultGoals = <(String, int)>[
  ('25 mil', 2500000),
  ('50 mil', 5000000),
  ('100 mil', 10000000),
  ('250 mil', 25000000),
  ('Medio millón', 50000000),
  ('Un millón', 100000000),
];

/// Datos iniciales. "Sin categoría" es categoryId == null (no hay fila).
Future<void> seedDatabase(AppDatabase db) async {
  await db.batch((b) {
    b.insertAll(db.accounts, [
      AccountsCompanion.insert(
        name: 'Mercado Pago',
        type: AccountType.mercadoPago,
        sortOrder: const Value(0),
        color: const Value(0xFF009EE3),
      ),
      AccountsCompanion.insert(
        name: 'Efectivo',
        type: AccountType.cash,
        sortOrder: const Value(1),
        color: const Value(0xFF43A047),
      ),
    ]);
    void add(List<(String, String, int)> list, TxKind kind) {
      for (var i = 0; i < list.length; i++) {
        final (name, icon, color) = list[i];
        b.insert(
          db.categories,
          CategoriesCompanion.insert(
            name: name,
            icon: icon,
            color: color,
            kind: kind,
            sortOrder: Value(i),
          ),
        );
      }
    }

    add(_expenses, TxKind.expense);
    add(_incomes, TxKind.income);
  });
}
