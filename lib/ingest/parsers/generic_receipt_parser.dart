import '../../domain/enums.dart';
import 'ar_parsing.dart';
import 'parsed_transaction.dart';

/// `$`, `ARS`, or a lone `S` before a number (OCR often reads `$` as `S`).
final _moneyMarker = RegExp(r'\$|\bARS\b|(?<![A-Za-z])S\s*\d');

/// Last-resort parser for any receipt: grabs the first `$` amount and the
/// first date it can find. Low confidence on purpose, so the confirmation
/// screen always asks for review. Specific parsers (Mercado Pago) go first.
class GenericReceiptParser implements TransactionParser {
  const GenericReceiptParser();

  @override
  bool canParse(String text) => text.trim().isNotEmpty;

  @override
  ParsedTransaction parse(String text) {
    final amount = _firstMoneyAmount(text);
    return ParsedTransaction(
      rawText: text,
      amountCents: amount,
      kind: TxKind.expense,
      date: parseArDate(text),
      confidence: amount == null ? 0 : 0.3,
    );
  }

  /// Prefers a line with an explicit `$` so dates or operation numbers
  /// aren't mistaken for the amount.
  int? _firstMoneyAmount(String text) {
    for (final line in text.split('\n')) {
      if (_moneyMarker.hasMatch(line)) {
        final cents = parseArsAmountToCents(line);
        if (cents != null && cents > 0) return cents;
      }
    }
    return null;
  }
}
