import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ocr/mlkit_text_extractor.dart';
import 'ocr/text_extractor.dart';
import 'parsers/generic_receipt_parser.dart';
import 'parsers/mercado_pago_receipt_parser.dart';
import 'parsers/parsed_transaction.dart';
import 'share/share_intake.dart';

/// On-device text extraction (ML Kit / pdfrx). Overridden with a fake in tests.
final textExtractorProvider = Provider<TextExtractor>(
  (ref) => DeviceTextExtractor(),
);

/// Parsers tried in order; the first whose `canParse` is true wins.
/// Specific parsers (Mercado Pago) go before the generic fallback.
final receiptParsersProvider = Provider<List<TransactionParser>>(
  (ref) => const [MercadoPagoReceiptParser(), GenericReceiptParser()],
);

final receiptProcessorProvider = Provider<ReceiptProcessor>(
  (ref) => ReceiptProcessor(
    extractor: ref.watch(textExtractorProvider),
    parsers: ref.watch(receiptParsersProvider),
  ),
);

/// Lives for the whole app (non-autoDispose = keepAlive).
final shareIntakeProvider = Provider<ShareIntake>((ref) {
  final intake = ShareIntake();
  ref.onDispose(intake.dispose);
  return intake;
});
