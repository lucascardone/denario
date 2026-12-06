import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../data/providers.dart';
import '../../ingest/ingest_providers.dart';
import '../../ingest/parsers/parsed_transaction.dart';
import '../../ingest/share/pending_receipt.dart';
import '../../ingest/share/share_intake.dart';
import 'add_edit_screen.dart';

/// Reads a shared receipt once (OCR + parser). Never throws: on any failure
/// the form opens empty so nothing is lost.
final _parsedReceiptProvider = FutureProvider.autoDispose
    .family<ParsedTransaction, SharedReceipt>((ref, receipt) async {
      try {
        final parsed = await ref
            .read(receiptProcessorProvider)
            .process(receipt);
        if (kDebugMode) {
          debugPrint('Receipt read: ${parsed.rawText.length} chars');
        }
        // Sent or received depends on who the owner is (learned on save).
        final owners = await ref.read(settingsDaoProvider).ownerNames();
        return parsed.orientedFor(owners);
      } catch (_) {
        return const ParsedTransaction(rawText: '');
      }
    });

/// Share -> Gastos -> this screen -> Guardar.
class ConfirmReceiptScreen extends ConsumerWidget {
  const ConfirmReceiptScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final receipt = ref.watch(pendingReceiptProvider);
    if (receipt == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go(Routes.home);
      });
      return const Scaffold();
    }
    final parsed = ref.watch(_parsedReceiptProvider(receipt));
    return parsed.when(
      data: (p) => AddEditScreen.fromReceipt(p, key: ValueKey(receipt.id)),
      error: (_, _) => AddEditScreen.fromReceipt(
        const ParsedTransaction(rawText: ''),
        key: ValueKey(receipt.id),
      ),
      loading: () => Scaffold(
        appBar: AppBar(
          title: const Text('Confirmar gasto'),
          leading: IconButton(
            tooltip: 'Cerrar',
            icon: const Icon(Icons.close),
            onPressed: () {
              ref.read(pendingReceiptProvider.notifier).clear();
              context.go(Routes.home);
            },
          ),
        ),
        body: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Leyendo comprobante…'),
            ],
          ),
        ),
      ),
    );
  }
}
