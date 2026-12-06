import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/data/daos/settings_dao.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/database_provider.dart';
import 'package:gastos/features/accounts/iol_sync_sheet.dart';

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

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initLocale();
  });
  setUp(() => db = AppDatabase(NativeDatabase.memory()));

  testWidgets('applies the copied IOL answer and undoes it', (tester) async {
    final id = (await tester.runAsync(
      () => db.accountsDao.insertAccount(
        AccountsCompanion.insert(
          name: 'IOL',
          type: AccountType.investment,
          initialBalanceCents: const Value(100000000),
        ),
      ),
    ))!;
    mockClipboard(
      tester,
      () =>
          'Listo:\n```\nGASTOS_IOL_V1\n{"fecha":"2026-11-01T12:00:00Z",'
          '"totalArs":1100000,"efectivoArs":0,"efectivoUsd":0,"tenencias":'
          '[{"ticker":"GGAL","nombre":"Galicia","tipo":"Acciones",'
          '"cantidad":10,"moneda":"ARS","valor":1100000}]}\n```',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showIolSyncSheet(context, id, 'ARS'),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await settle(tester);

    expect(find.textContaining('1 activos'), findsOneWidget);
    await tester.tap(find.text('Aplicar'));
    await settle(tester);

    expect(
      await tester.runAsync(() => db.accountsDao.balanceOf(id)),
      110000000,
    );
    expect(
      await tester.runAsync(
        () => db.settingsDao.getValue(SettingsDao.iolSnapshotKey(id)),
      ),
      contains('GGAL'),
    );
    final values = await tester.runAsync(
      () => db.investmentsDao.watchValuations(id).first,
    );
    // Baseline (the old balance) + the new value.
    expect(values!.map((v) => v.valueCents), [110000000, 100000000]);

    await tester.tap(find.text('Deshacer'));
    await settle(tester);
    expect(
      await tester.runAsync(() => db.accountsDao.balanceOf(id)),
      100000000,
    );
    expect(
      await tester.runAsync(
        () => db.settingsDao.getValue(SettingsDao.iolSnapshotKey(id)),
      ),
      isNull,
    );
    await disposeApp(tester);
  });

  testWidgets('a clipboard without the block is not applied', (tester) async {
    mockClipboard(tester, () => 'otra cosa');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(
          home: Scaffold(body: IolSyncSheet(accountId: 1, currency: 'ARS')),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Aplicar'), findsNothing);
    await tester.tap(find.text('Pegar resultado'));
    await settle(tester);
    expect(find.textContaining('No encontré'), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('Consultar a Claude remembers the risk', (tester) async {
    mockClipboard(tester, () => null);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => consultInvestments(context),
                child: const Text('consultar'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('consultar'));
    await settle(tester);
    await tester.tap(find.text('Agresivo'));
    await tester.pump();
    await tester.tap(find.text('Abrir Claude'));
    await settle(tester);

    expect(find.text('Abrir Claude'), findsNothing);
    expect(
      await tester.runAsync(
        () => db.settingsDao.getValue(SettingsDao.investRiskKey),
      ),
      'agresivo',
    );
    await disposeApp(tester);
  });
}
