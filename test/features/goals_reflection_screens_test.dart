import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/data/daos/settings_dao.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/seed.dart';
import 'package:gastos/data/database_provider.dart';
import 'package:gastos/domain/reflection.dart';
import 'package:gastos/features/goals/goals_screen.dart';
import 'package:gastos/features/reflection/reflection_screen.dart';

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

Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(home: screen),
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

  testWidgets('without a rate the goals screen asks for it', (tester) async {
    await pumpScreen(tester, const GoalsScreen());
    expect(find.text('Ir a Ajustes'), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('goals show the years, the steps and the warning', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await db.settingsDao.setValue(SettingsDao.usdRateKey, '150000');
      for (final (name, cents) in kDefaultGoals) {
        await db.goalsDao.addGoal(name, cents);
      }
      await db.accountsDao.insertAccount(
        AccountsCompanion.insert(
          name: 'Dólares',
          type: AccountType.investment,
          currency: const Value('USD'),
          initialBalanceCents: const Value(60000000),
        ),
      );
    });
    await pumpScreen(tester, const GoalsScreen());

    expect(find.textContaining('de tu objetivo final'), findsOneWidget);
    expect(find.text('Medio millón'), findsOneWidget);
    expect(find.textContaining('un mes completo'), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('only the ticked learnings are kept active', (tester) async {
    final parsed = parseReflection(
      'GASTOS_REFLEXION_V1 {"mes":"2026-10","tipo":"inversiones",'
      '"resumen":"Buen mes","aprendizajes":["Una","Otra"]}',
      ReflectionKind.investments,
    )!;
    await pumpScreen(
      tester,
      Scaffold(body: ReflectionReviewSheet(parsed: parsed)),
    );
    await tester.tap(find.text('Otra'));
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    await settle(tester);

    expect(await tester.runAsync(db.reflectionsDao.activeLearnings), ['Otra']);
    await disposeApp(tester);
  });

  testWidgets('pasting an answer opens the review', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {
              'text':
                  'GASTOS_REFLEXION_V1 {"mes":"2026-10","tipo":"gastos",'
                  '"resumen":"Gastaste mucho","notas":[{"categoria":"Salidas",'
                  '"texto":"Bajá un cambio"}]}',
            }
          : null,
    );
    await pumpScreen(tester, const ReflectionScreen());
    await tester.tap(find.text('Pegar respuesta').first);
    await settle(tester);

    expect(find.text('Bajá un cambio'), findsOneWidget);
    await tester.tap(find.text('Guardar'));
    await settle(tester);
    final saved = await tester.runAsync(
      () => db.reflectionsDao.all(ReflectionKind.expenses),
    );
    expect(saved!.single.summary, 'Gastaste mucho');
    await disposeApp(tester);
  });

  testWidgets('Claude notes appear only on their month', (tester) async {
    await tester.runAsync(
      () => db.reflectionsDao.save(
        month: '2026-10',
        kind: ReflectionKind.expenses,
        summary: 'Resumen del mes',
        items: encodeItems(const [
          ReflectionItem(text: 'Acá gastaste mucho', category: 'Salidas'),
        ]),
      ),
    );
    await pumpScreen(
      tester,
      Scaffold(
        body: Column(
          children: [
            ClaudeNotesCard(month: DateTime(2026, 10)),
            ClaudeNotesCard(month: DateTime(2026, 9)),
          ],
        ),
      ),
    );
    expect(find.text('Notas de Claude'), findsOneWidget);
    expect(find.textContaining('Acá gastaste mucho'), findsOneWidget);
    await disposeApp(tester);
  });
}
