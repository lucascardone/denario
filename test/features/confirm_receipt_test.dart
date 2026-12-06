import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/app.dart';
import 'package:gastos/core/router/app_router.dart';
import 'package:gastos/core/utils/locale.dart';
import 'package:gastos/core/utils/money.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/database_provider.dart';
import 'package:gastos/features/home/month_view.dart';
import 'package:gastos/features/transactions/widgets/transaction_list.dart';
import 'package:gastos/ingest/ingest_providers.dart';
import 'package:gastos/ingest/ocr/text_extractor.dart';
import 'package:gastos/ingest/parsers/generic_receipt_parser.dart';
import 'package:gastos/ingest/parsers/parsed_transaction.dart';
import 'package:gastos/ingest/share/pending_receipt.dart';
import 'package:gastos/ingest/share/share_intake.dart';

class _FakeExtractor implements TextExtractor {
  @override
  Future<String> extractText(File file, {String? mimeType}) async =>
      'Total \$ 2.500,00\n20/10/2026 14:32\nRappi';
}

/// Parser that always reports Rappi and (optionally) the same MP operation.
class _FixedIdParser implements TransactionParser {
  _FixedIdParser({this.externalId = '123456789', this.confidence = 0.95});

  final String? externalId;
  final double confidence;

  @override
  bool canParse(String text) => true;

  @override
  ParsedTransaction parse(String text) => ParsedTransaction(
    rawText: text,
    amountCents: 250000,
    kind: TxKind.expense,
    // Current month: Home opens on it.
    date: DateTime.now(),
    counterparty: 'Rappi',
    externalId: externalId,
    confidence: confidence,
  );
}

late AppDatabase db;
late Directory tmp;
var _n = 0;

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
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

Future<SharedReceipt> newReceipt(WidgetTester tester) async {
  final f = File('${tmp.path}${Platform.pathSeparator}r_${_n++}.png');
  await tester.runAsync(() => f.writeAsBytes([1, 2, 3]));
  return SharedReceipt(path: f.path, mimeType: 'image/png');
}

Future<ProviderContainer> pump(
  WidgetTester tester, {
  List<TransactionParser> parsers = const [GenericReceiptParser()],
}) async {
  tester.view.physicalSize = const Size(1080, 3400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      receiptProcessorProvider.overrideWith(
        (ref) => ReceiptProcessor(
          extractor: _FakeExtractor(),
          parsers: parsers,
          cacheDir: () async => tmp,
        ),
      ),
    ],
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

Future<void> share(
  WidgetTester tester,
  ProviderContainer c,
  SharedReceipt r,
) async {
  c.read(pendingReceiptProvider.notifier).set(r);
  c.read(appRouterProvider).go(Routes.confirm);
  await settle(tester);
}

/// An amount shown in a movement row (wallet cards may show the same text).
Finder inRow(String text) =>
    find.descendant(of: find.byType(TxRow), matching: find.text(text));

String? monthTotal(WidgetTester tester) => formatCents(
  tester.widget<BigAmount>(find.byKey(const ValueKey('month-total'))).cents,
);

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initLocale();
  });
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    tmp = Directory.systemTemp.createTempSync('gastos_confirm');
  });
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  testWidgets('shared receipt opens prefilled and saves in one tap', (
    tester,
  ) async {
    final c = await pump(
      tester,
      parsers: [_FixedIdParser(externalId: null, confidence: 0.5)],
    );
    await share(tester, c, await newReceipt(tester));

    expect(find.text('Confirmar gasto'), findsOneWidget);
    expect(find.textContaining('2.500'), findsOneWidget);
    final chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Comida/Delivery'),
    );
    expect(chip.selected, isTrue);
    expect(find.text('Revisá los datos'), findsOneWidget);

    await tester.tap(find.text('Guardar'));
    await settle(tester);

    expect(inRow('-${formatCents(250000)}'), findsOneWidget);
    expect(find.text('Gasto guardado'), findsOneWidget);
    expect(c.read(pendingReceiptProvider), isNull);
    await disposeApp(tester);
  });

  testWidgets('same externalId twice leaves a single transaction', (
    tester,
  ) async {
    final c = await pump(tester, parsers: [_FixedIdParser()]);
    for (var i = 0; i < 2; i++) {
      await share(tester, c, await newReceipt(tester));
      expect(find.text('Revisá los datos'), findsNothing);
      await tester.tap(find.text('Guardar'));
      await settle(tester);
    }
    final rows = await tester.runAsync(() => db.select(db.transactions).get());
    expect(rows, hasLength(1));
    expect(rows!.single.externalId, '123456789');
    await disposeApp(tester);
  });

  testWidgets('close discards without saving', (tester) async {
    final c = await pump(tester);
    await share(tester, c, await newReceipt(tester));
    await tester.tap(find.byTooltip('Cerrar'));
    await settle(tester);
    expect(c.read(pendingReceiptProvider), isNull);
    expect(find.text('Gastaste este mes'), findsOneWidget);
    final rows = await tester.runAsync(() => db.select(db.transactions).get());
    expect(rows, isEmpty);
    await disposeApp(tester);
  });
}
