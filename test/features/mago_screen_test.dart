import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/core/utils/money.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/database_provider.dart';
import 'package:gastos/domain/mago.dart';
import 'package:gastos/features/mago/mago_screen.dart';
import 'package:go_router/go_router.dart';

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
  await tester.pump(const Duration(seconds: 5));
}

void mockClipboard(WidgetTester tester, String? Function() read) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async =>
        call.method == 'Clipboard.getData' ? {'text': read()} : null,
  );
}

Future<void> pumpMago(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: '/mago?month=2026-11',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(body: Text('home')),
      ),
      GoRoute(
        path: '/mago',
        builder: (_, s) => MagoScreen(
          month: magoMonthFrom(s.uri.queryParameters['month'], DateTime.now()),
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await settle(tester);
}

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initLocale();
  });
  setUp(() => db = AppDatabase(NativeDatabase.memory()));

  test('magoMonthFrom reads the query or falls back to this month', () {
    final now = DateTime(2026, 12, 6);
    expect(magoMonthFrom('2026-11', now), DateTime(2026, 11));
    expect(magoMonthFrom(null, now), DateTime(2026, 12));
    expect(magoMonthFrom('x', now), DateTime(2026, 12));
  });

  testWidgets('adds the missing, fixes the wrong one and undoes it', (
    tester,
  ) async {
    final mp = (await tester.runAsync(
      () => db.accountsDao.mercadoPagoAccount(),
    ))!;
    final wrongId = (await tester.runAsync(
      () => db.transactionsDao.insertTx(
        TransactionsCompanion.insert(
          amountCents: 15000,
          kind: TxKind.expense,
          date: DateTime(2026, 11, 3, 18),
          accountId: mp.id,
          source: TxSource.share,
          counterparty: const Value('Coto'),
          externalId: const Value('111'),
        ),
      ),
    ))!;
    mockClipboard(
      tester,
      () =>
          '$kMagoMarker\n[{"fecha":"2026-11-03","monto":1500.00,'
          '"sentido":"egreso","tipo":"pago","contraparte":"Coto",'
          '"operacion":"111"},{"fecha":"2026-11-04","monto":2500,'
          '"sentido":"egreso","tipo":"pago","contraparte":"Starbucks",'
          '"operacion":"222"},{"fecha":"2026-12-01","monto":1,'
          '"sentido":"egreso","contraparte":"Otro mes"}]',
    );

    await pumpMago(tester);

    // Read by itself on open: it carries the marker.
    expect(find.textContaining('MAGO listó 2 movimientos'), findsOneWidget);
    expect(find.textContaining('Dejé afuera 1'), findsOneWidget);
    expect(find.text('Starbucks'), findsOneWidget);
    expect(find.textContaining('Comida/Delivery'), findsOneWidget);
    expect(find.text(formatCents(15000)), findsOneWidget);
    expect(find.text(formatCents(150000)), findsOneWidget);

    await tester.tap(find.text('Agregar 1 y corregir 1'));
    await settle(tester);

    final added = (await tester.runAsync(
      () => db.transactionsDao.getByExternalId('222'),
    ))!;
    expect(added.amountCents, 250000);
    expect(added.source, TxSource.mago);
    expect(added.accountId, mp.id);
    expect(
      (await tester.runAsync(() => db.transactionsDao.getById(wrongId)))!
          .amountCents,
      150000,
    );
    expect(find.text('home'), findsOneWidget);
    expect(find.textContaining('1 agregado y 1 corregido'), findsOneWidget);

    await tester.tap(find.text('Deshacer'));
    await settle(tester);
    expect(
      await tester.runAsync(() => db.transactionsDao.getByExternalId('222')),
      isNull,
    );
    expect(
      (await tester.runAsync(() => db.transactionsDao.getById(wrongId)))!
          .amountCents,
      15000,
    );
    await disposeApp(tester);
  });

  testWidgets('a random clipboard is not taken on open', (tester) async {
    mockClipboard(tester, () => 'hola');
    await pumpMago(tester);
    expect(find.text('Pedile la lista a MAGO'), findsOneWidget);
    await tester.tap(find.text('Pegar respuesta'));
    await settle(tester);
    expect(find.textContaining('No encontré movimientos'), findsOneWidget);
    await disposeApp(tester);
  });
}
