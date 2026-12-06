import '../../domain/categorizer.dart';
import '../../domain/enums.dart';
import 'ar_parsing.dart';
import 'parsed_transaction.dart';

/// Parses the text of a Mercado Pago receipt ("Comprobante de transferencia",
/// "Comprobante de pago", ...) as produced by OCR or PDF extraction.
///
/// Transfer layout (one value per line, reading order):
///   Comprobante de transferencia
///   27/octubre/2026 a las 21:06.
///   $ 9.500
///   Motivo: Varios
///   Origen y destino
///   `payer name` / Mercado Pago / CVU: ... / CUIT/CUIL: ...
///   `payee name` / `bank` / CVU: ... / CUIT/CUIL: ...
///   N.° de operación de Mercado Pago
///   123456789012
///   (ads, which may contain other "$" amounts)
///
/// Payments (QR, services, online) have no "Origen y destino" block: the
/// counterparty comes from a label such as "Pagaste a" or "Comercio".
///
/// The parser reads parties as they are; who the owner is (and therefore
/// whether a transfer was sent or received) is resolved later with
/// [ParsedTransaction.orientedFor].
class MercadoPagoReceiptParser implements TransactionParser {
  const MercadoPagoReceiptParser();

  @override
  bool canParse(String text) {
    final t = foldText(text);
    return t.contains('mercado') &&
        t.contains('pago') &&
        (t.contains('comprobante') || t.contains('operacion'));
  }

  @override
  ParsedTransaction parse(String text) {
    final lines = [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    final folded = lines.map(foldText).toList();
    final header = _header(folded);

    final amount = _amount(lines, folded);
    final date = parseArDate(text);
    final externalId = _operationNumber(lines, folded);
    final description = _motive(lines, folded);
    final parties = _parties(lines, folded);
    final payer = parties.isNotEmpty ? parties[0] : null;
    final payee = parties.length > 1 ? parties[1] : null;

    final received = _receivedMarkers.any(header.contains);
    final isTransfer = header.contains('transferencia') || parties.isNotEmpty;

    final kind = received ? TxKind.income : TxKind.expense;
    String? counterparty;
    String? categoryHint;
    if (isTransfer) {
      counterparty = (received ? payer : payee)?.name;
      final other = received ? payer : payee;
      if (received) {
        categoryHint = kTransfersReceivedCategory;
      } else if (other == null || !other.isCompany) {
        categoryHint = kTransfersToPeopleCategory;
      }
    } else {
      counterparty = _labeledValue(
        lines,
        folded,
        _payeeLabels,
        _bodyEnd(folded),
      );
    }

    final complete = amount != null && date != null;
    return ParsedTransaction(
      rawText: text,
      amountCents: amount,
      kind: kind,
      date: date,
      counterparty: counterparty,
      description: description,
      externalId: externalId,
      payer: payer?.name,
      payee: payee?.name,
      categoryHint: categoryHint,
      confidence: complete
          ? (externalId != null ? 0.95 : 0.85)
          : (amount != null ? 0.5 : 0.2),
    );
  }

  /// The first lines, before the amount: where MP says what the receipt is
  /// ("Comprobante de transferencia", "Recibiste dinero", ...).
  String _header(List<String> folded) {
    final end = folded.indexWhere(_amountOnly.hasMatch);
    return folded.take(end < 0 ? 6 : end).join(' ');
  }

  /// The receipt amount is alone on its line ("$ 9.500"), before the parties
  /// and the operation number. Ads below it also contain "$" amounts.
  int? _amount(List<String> lines, List<String> folded) {
    final ends = [
      _indexWhere(folded, (l) => l.startsWith('origen')),
      _indexWhere(folded, (l) => l.contains('operacion')),
    ].where((i) => i >= 0);
    final limit = ends.isEmpty
        ? lines.length
        : ends.reduce((a, b) => a < b ? a : b);
    for (var i = 0; i < limit; i++) {
      if (_amountOnly.hasMatch(lines[i])) {
        final cents = _amountWithSplitCents(lines[i]);
        if (cents != null && cents > 0) return cents;
      }
    }
    for (var i = 0; i < limit; i++) {
      if (_moneyMarker.hasMatch(lines[i])) {
        final cents = parseArsAmountToCents(lines[i]);
        if (cents != null && cents > 0) return cents;
      }
    }
    return null;
  }

  /// MP prints the cents small and raised ("$ 9.500⁵⁰"), which OCR reads as
  /// "$ 9.500 50".
  int? _amountWithSplitCents(String line) {
    final m = _splitCents.firstMatch(line);
    if (m != null) {
      final pesos = parseArsAmountToCents(m[1]!);
      if (pesos != null && pesos % 100 == 0) {
        return pesos + int.parse(m[2]!.replaceAll(RegExp('[Oo]'), '0'));
      }
    }
    return parseArsAmountToCents(line);
  }

  /// Digits following the "N.° de operación" label, same line or next ones.
  String? _operationNumber(List<String> lines, List<String> folded) {
    final i = _indexWhere(folded, (l) => l.contains('operacion'));
    if (i < 0) return null;
    for (var j = i; j < lines.length && j <= i + 2; j++) {
      final m = _operationDigits.firstMatch(lines[j].replaceAll(' ', ''));
      if (m != null) return m[0];
    }
    return null;
  }

  String? _motive(List<String> lines, List<String> folded) {
    final value = _labeledValue(lines, folded, const [
      'motivo',
      'concepto',
    ], _bodyEnd(folded));
    // "Varios" is MP's default motive: it says nothing.
    if (value == null || foldText(value) == 'varios') return null;
    return value;
  }

  /// Where the receipt itself ends: ads come after the operation number.
  int _bodyEnd(List<String> folded) {
    final i = _indexWhere(folded, (l) => l.contains('operacion'));
    return i < 0 ? folded.length : i;
  }

  /// The value of the first line (before [end]) starting with one of
  /// [labels]: after the ":" on the same line, or the next line when the
  /// label stands alone.
  String? _labeledValue(
    List<String> lines,
    List<String> folded,
    List<String> labels,
    int end,
  ) {
    for (var i = 0; i < end; i++) {
      final f = folded[i];
      final label = labels.where(f.startsWith).firstOrNull;
      if (label == null) continue;
      var value = lines[i].substring(label.length).trim();
      if (value.startsWith(':')) value = value.substring(1).trim();
      if (value.isEmpty && i + 1 < end && !_isLabel(folded[i + 1])) {
        value = lines[i + 1];
      }
      if (value.isNotEmpty) return value;
    }
    return null;
  }

  /// Party blocks inside "Origen y destino": the first name line of each,
  /// with its CUIT. Blocks end at their "CUIT/CUIL" line; labels are skipped.
  List<_Party> _parties(List<String> lines, List<String> folded) {
    final start = _indexWhere(folded, (l) => l.startsWith('origen'));
    if (start < 0) return const [];
    final end = _indexWhere(folded, (l) => l.contains('operacion'), start);
    final parties = <_Party>[];
    String? name;
    for (var i = start + 1; i < (end < 0 ? lines.length : end); i++) {
      final f = folded[i];
      if (_partyTerminator.hasMatch(f)) {
        if (name != null) parties.add(_Party(name, _cuitPrefix(f)));
        name = null;
        continue;
      }
      if (name == null && !_isLabel(f)) name = lines[i];
    }
    // A last block whose CUIT line OCR missed.
    if (name != null) parties.add(_Party(name, null));
    return parties;
  }

  static String? _cuitPrefix(String folded) =>
      RegExp(r'(\d{2})\s*-?\s*\d').firstMatch(folded)?[1];

  bool _isLabel(String folded) =>
      folded.startsWith('cvu') ||
      folded.startsWith('cbu') ||
      folded.startsWith('alias') ||
      folded.startsWith('cuit') ||
      folded.startsWith('cuil') ||
      folded == 'mercado pago';

  static int _indexWhere(
    List<String> list,
    bool Function(String) test, [
    int start = 0,
  ]) {
    for (var i = start; i < list.length; i++) {
      if (test(list[i])) return i;
    }
    return -1;
  }
}

class _Party {
  const _Party(this.name, this.cuitPrefix);

  final String name;

  /// First two digits of the CUIT/CUIL: 20/23/24/27 are people, 30/33/34
  /// are companies.
  final String? cuitPrefix;

  bool get isCompany => const {'30', '33', '34'}.contains(cuitPrefix);
}

/// Header phrases of a receipt for money that came in.
const _receivedMarkers = [
  'recibiste',
  'te transfirio',
  'te envio',
  'transferencia recibida',
  'ingreso de dinero',
  'cobraste',
];

/// Labels before the merchant in payment receipts (QR, services, online).
const _payeeLabels = [
  'pagaste a',
  'pago a',
  'le pagaste a',
  'comercio',
  'destinatario',
  'destino',
  'empresa',
  'servicio',
];

final _amountOnly = RegExp(r'^(?:\$|s|S|ARS|ars)\s*[\dOo][\dOo.,\s]*$');
final _splitCents = RegExp(r'^(?:\$|S|ARS)\s*([\dOo][\dOo.]*)\s+([\dOo]{2})$');
final _moneyMarker = RegExp(r'\$|\bARS\b|(?<![A-Za-z])S\s*\d');
final _operationDigits = RegExp(r'\d{8,16}');
final _partyTerminator = RegExp(r'^(cuit|cuil)');
