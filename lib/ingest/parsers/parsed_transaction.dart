import '../../domain/categorizer.dart';
import '../../domain/enums.dart';
import 'ar_parsing.dart';

/// What a parser could extract from a receipt or notification.
///
/// Every field is optional: when the parser is unsure, the confirmation
/// screen opens prefilled with whatever was found so no data is lost.
class ParsedTransaction {
  const ParsedTransaction({
    required this.rawText,
    this.amountCents,
    this.kind,
    this.date,
    this.counterparty,
    this.description,
    this.externalId,
    this.payer,
    this.payee,
    this.categoryHint,
    this.confidence = 0,
  });

  /// The text the parser received (OCR / PDF / notification). Never persisted.
  final String rawText;
  final int? amountCents;
  final TxKind? kind;
  final DateTime? date;
  final String? counterparty;
  final String? description;

  /// Mercado Pago operation number, used to dedupe receipt vs. notification.
  final String? externalId;

  /// Who sent and who got the money, as printed on a transfer receipt.
  final String? payer;
  final String? payee;

  /// Name of a seeded category the receipt type points to (e.g. a transfer
  /// to a person). Used after the learned merchant rules.
  final String? categoryHint;

  /// 0..1. Below ~0.8 (or missing amount/date) the UI must ask for review.
  final double confidence;

  bool get isComplete => amountCents != null && date != null;

  bool get isTransferReceipt => payer != null && payee != null;

  /// Resolves the direction of a transfer knowing the owner's names (as
  /// they appear on MP receipts):
  /// - to the owner from someone else: income from the payer;
  /// - from the owner to someone else: expense to the payee;
  /// - between two of the owner's accounts: a transfer between wallets.
  /// Unknown names keep what the parser read.
  ParsedTransaction orientedFor(Iterable<String> ownerNames) {
    final owners = [
      for (final n in ownerNames)
        if (foldText(n).isNotEmpty) n,
    ];
    if (owners.isEmpty || !isTransferReceipt) return this;
    final payerIsOwner = owners.any((o) => sameOwnerName(o, payer!));
    final payeeIsOwner = owners.any((o) => sameOwnerName(o, payee!));
    if (payerIsOwner && payeeIsOwner) {
      return _copy(kind: TxKind.transfer, counterparty: null, hint: null);
    }
    if (payeeIsOwner) {
      return _copy(
        kind: TxKind.income,
        counterparty: payer,
        hint: kTransfersReceivedCategory,
      );
    }
    if (payerIsOwner && kind != TxKind.expense) {
      return _copy(
        kind: TxKind.expense,
        counterparty: payee,
        hint: kTransfersToPeopleCategory,
      );
    }
    return this;
  }

  ParsedTransaction _copy({
    required TxKind kind,
    required String? counterparty,
    required String? hint,
  }) => ParsedTransaction(
    rawText: rawText,
    amountCents: amountCents,
    kind: kind,
    date: date,
    counterparty: counterparty,
    description: description,
    externalId: externalId,
    payer: payer,
    payee: payee,
    categoryHint: hint,
    confidence: confidence,
  );
}

/// Turns raw text into a [ParsedTransaction]. Pure Dart, no plugins.
abstract interface class TransactionParser {
  /// Whether this parser recognizes the text at all (e.g. it's from MP).
  bool canParse(String text);

  ParsedTransaction parse(String text);
}
