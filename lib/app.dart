import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'data/providers.dart';
import 'ingest/ingest_providers.dart';
import 'ingest/share/pending_receipt.dart';
import 'ingest/share/share_intake.dart';

class GastosApp extends ConsumerStatefulWidget {
  const GastosApp({super.key, this.listenToShares = true});

  /// Off in widget tests, where the share_handler platform channel is absent.
  final bool listenToShares;

  @override
  ConsumerState<GastosApp> createState() => _GastosAppState();
}

class _GastosAppState extends ConsumerState<GastosApp> {
  StreamSubscription<SharedReceipt>? _shares;

  @override
  void initState() {
    super.initState();
    if (!widget.listenToShares) return;
    final intake = ref.read(shareIntakeProvider);
    // Subscribe before start() so a cold-start share is not missed.
    _shares = intake.receipts.listen(_openConfirmation);
    unawaited(intake.start());
  }

  /// Straight to confirmation, no stop at Home: share -> Gastos -> Guardar.
  void _openConfirmation(SharedReceipt receipt) {
    ref.read(pendingReceiptProvider.notifier).set(receipt);
    ref.read(appRouterProvider).go(Routes.confirm);
  }

  @override
  void dispose() {
    unawaited(_shares?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seedValue = ref.watch(themeSeedProvider);
    // One frame while the stored color loads, so it never flashes the default.
    if (!seedValue.hasValue && !seedValue.hasError) {
      return const SizedBox.shrink();
    }
    final stored = seedValue.value;
    final seed = stored == null ? null : Color(stored);
    return MaterialApp.router(
      title: 'Denario',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(seed),
      darkTheme: AppTheme.dark(seed),
      themeMode: ThemeMode.system,
      locale: const Locale('es', 'AR'),
      supportedLocales: const [Locale('es', 'AR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(appRouterProvider),
    );
  }
}
