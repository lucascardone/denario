import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/app.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/core/utils/money.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/database_provider.dart';
import 'package:gastos/features/home/month_view.dart';
import 'package:gastos/features/home/home_screen.dart';
import 'package:gastos/features/transactions/widgets/transaction_list.dart';

late AppDatabase db;

Future<void> pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 3400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const GastosApp(listenToShares: false),
    ),
  );
  await settle(tester);
}

/// Lets drift streams and async handlers run without pumpAndSettle (which
/// never settles with live streams).
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Disposes the tree so drift's stream-cleanup timers fire, then closes the db.
Future<void> disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pump(const Duration(seconds: 1));
}

Future<void> typeAmount(WidgetTester tester, String digits) async {
  for (final d in digits.split('')) {
    await tester.tap(find.byKey(Key('key_$d')));
    await tester.pump();
  }
}

/// An amount shown in a movement row (wallet cards may show the same text).
Finder inRow(String text) =>
    find.descendant(of: find.byType(TxRow), matching: find.text(text));

/// Scrolls a movement row into view (the summary cards come first) and taps.
Future<void> tapRow(WidgetTester tester, String amount) async {
  final f = inRow(amount);
  // The floating "guardado" snackbar would take the tap.
  tester
      .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
      .removeCurrentSnackBar();
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
}

String? monthTotal(WidgetTester tester) => formatCents(
  tester.widget<BigAmount>(find.byKey(const ValueKey('month-total'))).cents,
);

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initLocale();
  });
  setUp(() => db = AppDatabase(NativeDatabase.memory()));

  testWidgets('home shows the monthly summary card', (tester) async {
    await pumpApp(tester);
    expect(find.text('Gastaste este mes'), findsOneWidget);
    expect(
      find.text(monthTabLabel(DateTime.now(), DateTime.now())),
      findsOneWidget,
    );
    expect(monthTotal(tester), formatCents(0));
    await disposeApp(tester);
  });

  testWidgets('add an expense shows it in home with the month total', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);

    await typeAmount(tester, '1500');
    await tester.tap(find.text('Supermercado'));
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    await settle(tester);

    expect(inRow('-${formatCents(150000)}'), findsOneWidget);
    expect(monthTotal(tester), formatCents(150000));
    expect(find.text('Gasto guardado'), findsOneWidget);
    expect(find.text('Hoy'), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('edit changes the amount', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);
    await typeAmount(tester, '1500');
    await tester.tap(find.text('Guardar'));
    await settle(tester);

    await tapRow(tester, '-${formatCents(150000)}');
    await settle(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('key_backspace')));
      await tester.pump();
    }
    await typeAmount(tester, '900');
    await tester.tap(find.text('Guardar'));
    await settle(tester);

    expect(inRow('-${formatCents(190000)}'), findsOneWidget);
    expect(monthTotal(tester), formatCents(190000));
    await disposeApp(tester);
  });

  testWidgets('delete removes the transaction', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);
    await typeAmount(tester, '800');
    await tester.tap(find.text('Guardar'));
    await settle(tester);
    expect(inRow('-${formatCents(80000)}'), findsOneWidget);

    await tapRow(tester, '-${formatCents(80000)}');
    await settle(tester);
    await tester.tap(find.byTooltip('Borrar'));
    await settle(tester);
    expect(find.text('¿Borrar este gasto?'), findsOneWidget);
    await tester.tap(find.text('Borrar'));
    await settle(tester);

    expect(inRow('-${formatCents(80000)}'), findsNothing);
    expect(find.text('Todavía no cargaste nada'), findsOneWidget);
    await disposeApp(tester);
  });
}
