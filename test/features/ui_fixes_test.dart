import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/app.dart';
import 'package:gastos/core/router/app_router.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/core/theme/app_theme.dart';
import 'package:gastos/core/utils/money.dart';
import 'package:gastos/data/daos/settings_dao.dart';
import 'package:gastos/features/home/home_screen.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/database_provider.dart';

late AppDatabase db;

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump(const Duration(seconds: 1));
}

Future<ProviderContainer> pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 3400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [appDatabaseProvider.overrideWithValue(db)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const GastosApp(listenToShares: false),
    ),
  );
  await settle(tester);
  return container;
}

Future<void> addTx(WidgetTester tester, int cents, DateTime date) async {
  await tester.runAsync(() async {
    final acc = await db.accountsDao.defaultAccount();
    await db.transactionsDao.insertTx(
      TransactionsCompanion.insert(
        amountCents: cents,
        kind: TxKind.expense,
        date: date,
        accountId: acc.id,
        source: TxSource.manual,
      ),
    );
  });
}

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initLocale();
  });
  setUp(() => db = AppDatabase(NativeDatabase.memory()));

  testWidgets('double tap on Guardar saves one transaction', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);
    for (final d in '1500'.split('')) {
      await tester.tap(find.byKey(Key('key_$d')));
      await tester.pump();
    }
    final save = find.byType(FilledButton).last;
    await tester.tap(save, warnIfMissed: false);
    await tester.tap(save, warnIfMissed: false);
    await settle(tester);
    final rows = await tester.runAsync(() => db.select(db.transactions).get());
    expect(rows, hasLength(1));
    await disposeApp(tester);
  });

  testWidgets('home is split by month; tabs switch the month', (tester) async {
    final now = DateTime.now();
    final prev = DateTime(now.year, now.month - 1);
    await addTx(tester, 111100, DateTime(now.year, now.month, now.day, 10));
    await addTx(tester, 222200, DateTime(prev.year, prev.month, 15, 10));
    await pumpApp(tester);

    expect(find.text('-${formatCents(111100)}'), findsWidgets);
    expect(find.text('-${formatCents(222200)}'), findsNothing);

    await tester.tap(find.text(monthTabLabel(prev, now)));
    await settle(tester);
    expect(find.text('-${formatCents(222200)}'), findsWidgets);
    expect(find.text('-${formatCents(111100)}'), findsNothing);

    await tester.tap(find.text(monthTabLabel(now, now)));
    await settle(tester);
    expect(find.text('-${formatCents(111100)}'), findsWidgets);
    await disposeApp(tester);
  });

  testWidgets('archive a category and undo', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Categorías'));
    await settle(tester);

    await tester.tap(find.byTooltip('Archivar Supermercado'));
    await settle(tester);
    expect(find.text('Categoría archivada'), findsOneWidget);
    expect(find.byTooltip('Archivar Supermercado'), findsNothing);
    await tester.scrollUntilVisible(
      find.textContaining('Archivadas'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Archivadas'), findsOneWidget);

    await tester.tap(find.text('Deshacer'));
    await settle(tester);
    expect(find.byTooltip('Archivar Supermercado'), findsOneWidget);
    expect(find.textContaining('Archivadas'), findsNothing);
    await disposeApp(tester);
  });

  testWidgets('settings shows the data tiles', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Ajustes'));
    await settle(tester);
    expect(find.text('Exportar backup (JSON)'), findsOneWidget);
    expect(find.text('Importar backup'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Exportar CSV'),
      200,
      scrollable: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    expect(find.text('Exportar CSV'), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('invalid edit id redirects to home', (tester) async {
    final c = await pumpApp(tester);
    c.read(appRouterProvider).go('/edit/abc');
    await settle(tester);
    expect(find.text('Gastaste este mes'), findsOneWidget);
    await disposeApp(tester);
  });

  test('patchTx only writes the given fields', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final acc = await database.accountsDao.defaultAccount();
    final id = await database.transactionsDao.insertTx(
      TransactionsCompanion.insert(
        amountCents: 1000,
        kind: TxKind.expense,
        date: DateTime(2026, 5, 10),
        accountId: acc.id,
        source: TxSource.manual,
        counterparty: const Value('Rappi'),
      ),
    );
    await database.transactionsDao.patchTx(
      id,
      const TransactionsCompanion(amountCents: Value(2500)),
    );
    final tx = await database.transactionsDao.getById(id);
    expect(tx!.amountCents, 2500);
    expect(tx.counterparty, 'Rappi');
  });

  testWidgets('picking a color in Ajustes saves it', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Ajustes'));
    await settle(tester);
    await tester.tap(find.text('Coral'));
    await settle(tester);
    final seed = await tester.runAsync(
      () => db.settingsDao.getValue(SettingsDao.themeSeedKey),
    );
    expect(
      seed,
      kPalettes.firstWhere((p) => p.name == 'Coral').seed.toARGB32().toString(),
    );
    await disposeApp(tester);
  });

  group('quick edit from the list', () {
    Finder row(int cents) => find.ancestor(
      of: find.text('-${formatCents(cents)}'),
      matching: find.byType(ListTile),
    );

    /// Rows sit below the month summary: scroll them into view first.
    Future<Finder> visible(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      return f;
    }

    Future<List<Transaction>> rows(WidgetTester tester) async =>
        (await tester.runAsync(() => db.select(db.transactions).get()))!;

    testWidgets('swipe left deletes and Deshacer brings it back', (
      tester,
    ) async {
      final now = DateTime.now();
      await addTx(tester, 123400, DateTime(now.year, now.month, now.day, 9));
      await pumpApp(tester);

      await tester.drag(
        await visible(tester, row(123400)),
        const Offset(-600, 0),
      );
      await settle(tester);
      expect(find.text('-${formatCents(123400)}'), findsNothing);
      expect(await rows(tester), isEmpty);

      await tester.tap(find.text('Deshacer'));
      await settle(tester);
      expect(await rows(tester), hasLength(1));
      await disposeApp(tester);
    });

    testWidgets('long press selects several and deletes them at once', (
      tester,
    ) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 9);
      await addTx(tester, 100, today);
      await addTx(tester, 200, today);
      await addTx(tester, 300, today);
      await pumpApp(tester);

      await tester.longPress(await visible(tester, row(100)));
      await settle(tester);
      expect(find.text('1 seleccionado'), findsOneWidget);
      await tester.tap(await visible(tester, row(200)));
      await settle(tester);
      expect(find.text('2 seleccionados'), findsOneWidget);

      await tester.tap(find.byTooltip('Borrar seleccionados'));
      await settle(tester);
      final left = await rows(tester);
      expect(left.map((t) => t.amountCents), [300]);
      expect(find.text('2 movimientos borrados'), findsOneWidget);
      await disposeApp(tester);
    });

    testWidgets('select the whole day and change the category', (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 9);
      await addTx(tester, 100, today);
      await addTx(tester, 200, today);
      await pumpApp(tester);

      await tester.longPress(await visible(tester, row(100)));
      await settle(tester);
      await tester.tap(await visible(tester, find.text('Seleccionar día')));
      await settle(tester);
      expect(find.text('2 seleccionados'), findsOneWidget);

      await tester.tap(find.byTooltip('Cambiar categoría'));
      await settle(tester);
      await tester.tap(find.text('Supermercado').last);
      await settle(tester);

      final cats = await tester.runAsync(
        () => db.categoriesDao.watchAll(kind: TxKind.expense).first,
      );
      final superId = cats!.firstWhere((c) => c.name == 'Supermercado').id;
      expect((await rows(tester)).map((t) => t.categoryId), [superId, superId]);
      expect(find.text('2 seleccionados'), findsNothing);
      await disposeApp(tester);
    });
  });

  testWidgets('help and Claude export open from Ajustes', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Ajustes'));
    await settle(tester);
    await tester.tap(find.text('Cómo usar Denario'));
    await settle(tester);
    expect(find.text('Editá rápido'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await tester.tap(find.text('Analizar con Claude'));
    await settle(tester);
    expect(find.text('Copiar para pegar en Claude'), findsOneWidget);
    expect(find.text('Ocultar nombres de personas'), findsOneWidget);
    await disposeApp(tester);
  });

  group('wallet in the form', () {
    testWidgets('"Sale de" starts on Mercado Pago and can be changed', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await settle(tester);
      expect(find.text('Sale de'), findsOneWidget);
      final mpChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Mercado Pago'),
      );
      expect(mpChip.selected, isTrue);

      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Efectivo'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Efectivo'));
      await tester.tap(find.byKey(const Key('key_5')));
      await tester.pump();
      await tester.tap(find.text('Guardar'));
      await settle(tester);
      final rows = await tester.runAsync(
        () => db.select(db.transactions).get(),
      );
      final cash = await tester.runAsync(() => db.accountsDao.watchAll().first);
      expect(
        rows!.single.accountId,
        cash!.firstWhere((a) => a.name == 'Efectivo').id,
      );
      await disposeApp(tester);
    });

    testWidgets('buying dollars suggests what comes in from the rate', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await db.accountsDao.insertAccount(
          AccountsCompanion.insert(
            name: 'Dólares',
            type: AccountType.cash,
            currency: const Value('USD'),
          ),
        );
        await db.settingsDao.setValue(SettingsDao.usdRateKey, '150000');
      });
      await pumpApp(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await settle(tester);
      await tester.tap(find.text('Transferencia'));
      await settle(tester);
      final usdChip = find.widgetWithText(ChoiceChip, r'Dólares · US$').last;
      await tester.ensureVisible(usdChip);
      await tester.pumpAndSettle();
      await tester.tap(usdChip);
      await settle(tester);
      for (final d in ['1', '5', '0', '0', '0']) {
        await tester.tap(find.byKey(Key('key_$d')));
        await tester.pump();
      }
      expect(find.text('Entra en Dólares'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Entra en Dólares'),
      );
      expect(field.controller!.text, '10');
      await tester.tap(find.text('Guardar'));
      await settle(tester);
      final tx = (await tester.runAsync(
        () => db.select(db.transactions).get(),
      ))!.single;
      expect(tx.amountCents, 1500000);
      expect(tx.transferAmountCents, 1000);
      await disposeApp(tester);
    });
  });
}
