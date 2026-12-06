import 'dart:convert';

import 'package:intl/intl.dart';

import '../ingest/parsers/ar_parsing.dart';
import 'categorizer.dart';
import 'enums.dart';

/// Marks the block MAGO (Mercado Pago's assistant) answers with when asked
/// for the month (see [magoPrompt]). The app never talks to Mercado Pago: the
/// user copies the prompt into MAGO and the answer back by the clipboard.
const kMagoMarker = 'GASTOS_MP_V1';

/// One movement of the Mercado Pago account, as MAGO listed it.
class MagoMovement {
  const MagoMovement({
    required this.date,
    required this.amountCents,
    required this.inflow,
    this.counterparty,
    this.type,
    this.operationId,
  });

  /// Calendar day (local midnight): MAGO rarely gives the time.
  final DateTime date;

  /// Always positive; the direction is [inflow].
  final int amountCents;

  /// Money that came into the account (income, refund, returns).
  final bool inflow;
  final String? counterparty;

  /// What MAGO called it: pago, transferencia, rendimiento...
  final String? type;

  /// Mercado Pago operation number (the app's `externalId`), when MAGO knew.
  final String? operationId;

  bool get isReturns => _has(type, 'rendimiento');

  bool get isTransfer => _has(type, 'transfer');

  /// Same movement seen in two pastes (MAGO may repeat the last rows when it
  /// sends the list in parts).
  String get key =>
      operationId ??
      '${DateFormat('yyyy-MM-dd').format(date)}|$amountCents|$inflow|'
          '${foldText(counterparty ?? '')}';

  /// Seeded category the movement type points to, before the keywords.
  String? get categoryHint {
    if (isReturns) return kInvestmentReturnsCategory;
    if (!isTransfer) return null;
    return inflow ? kTransfersReceivedCategory : kTransfersToPeopleCategory;
  }

  /// The kind it gets in the app when it is not between own wallets.
  TxKind get kind => inflow ? TxKind.income : TxKind.expense;
}

bool _has(String? s, String part) => foldText(s ?? '').contains(part);

/// Asks MAGO for every movement of [month] as a [kMagoMarker] block. It
/// carries nothing from the app: MAGO already has the data.
String magoPrompt(DateTime month, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  final first = DateTime(month.year, month.month);
  final monthEnd = DateTime(month.year, month.month + 1, 0);
  final last = monthEnd.isAfter(clock) ? clock : monthEnd;
  final name = DateFormat("MMMM 'de' y", 'es_AR').format(first);
  final f = DateFormat('d/M');
  return '''
Hola MAGO. Pasame TODOS los movimientos de mi cuenta de Mercado Pago de $name (del ${f.format(first)} al ${f.format(last)}), para cargarlos en mi app de gastos.

Incluí todo: pagos con QR, con tarjeta y online, transferencias enviadas y recibidas, débitos automáticos, pagos de servicios, recargas, extracciones, devoluciones y cobros. Los rendimientos diarios sumalos en una sola línea con fecha ${DateFormat('yyyy-MM-dd').format(last)}.

Respondé solo con este bloque, sin texto antes ni después:

$kMagoMarker
SALDO | monto
RESERVAS | monto
DD/MM/AAAA | egreso o ingreso | monto | comercio o persona | tipo | número de operación

- SALDO: el dinero disponible hoy en la cuenta. RESERVAS: lo que tengo en reservas o cajitas (0 si no tengo). Esas dos líneas van sin fecha y no son movimientos.
- Una línea por movimiento, siempre con los 6 campos separados por |.
- monto: positivo, en formato argentino (12.345,67).
- tipo: pago, transferencia, débito automático, servicio, recarga, extracción, devolución, cobro o rendimiento.
- Si no tenés el número de operación, poné -.
- Si son muchos, mandalos en partes de 30 y seguí cuando te escriba "seguí".''';
}

// ---------------------------------------------------------------------------
// Reading MAGO's answer
// ---------------------------------------------------------------------------

/// Reads MAGO's answer: the JSON list after [kMagoMarker] (or anywhere, code
/// fences and text around ignored). When MAGO answers with a table or plain
/// lines instead, each line with a date and a `$` amount counts.
///
/// With [strict] only a text holding the marker is read, so a random
/// clipboard is never taken for MAGO's answer. Empty when nothing is found.
List<MagoMovement> parseMagoAnswer(
  String text, {
  DateTime? now,
  bool strict = false,
}) {
  final at = text.indexOf(kMagoMarker);
  if (strict && at < 0) return const [];
  final body = at < 0 ? text : text.substring(at + kMagoMarker.length);
  final clock = now ?? DateTime.now();
  final fromJson = _parseJson(body, clock);
  final found = fromJson != null && fromJson.isNotEmpty
      ? fromJson
      : _parseRecords(body, clock);
  final all = found.isNotEmpty ? found : _parseLines(body, clock);
  final balance = parseMagoBalance(text);
  return [
    for (final m in all)
      if (!_isBalanceLine(m, balance)) m,
  ];
}

/// The balance is never a movement, however MAGO writes it (it once sent
/// "30/11/2026 | ingreso | 1.019.411,34 | dinero disponible ahora en la
/// cuenta", which added the whole balance as an income).
bool _isBalanceLine(MagoMovement m, ({int available, int reserved})? b) {
  final words = foldText('${m.counterparty ?? ''} ${m.type ?? ''}');
  const markers = [
    'saldo',
    'disponible',
    'reserva',
    'cajita',
    'comercio o persona',
    'numero de operacion',
  ];
  if (markers.any(words.contains)) return true;
  return b != null &&
      (m.amountCents == b.available ||
          (b.reserved > 0 && m.amountCents == b.reserved));
}

List<MagoMovement>? _parseJson(String text, DateTime now) {
  final start = text.indexOf(RegExp(r'[\[{]'));
  if (start < 0) return null;
  final close = text[start] == '[' ? ']' : '}';
  final end = text.lastIndexOf(close);
  if (end <= start) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(text.substring(start, end + 1));
  } catch (_) {
    return null;
  }
  if (decoded is Map) {
    decoded = decoded.values.firstWhere((v) => v is List, orElse: () => null);
  }
  if (decoded is! List) return null;
  return [
    for (final item in decoded)
      if (item is Map) ?_fromMap(item, now),
  ];
}

Object? _field(Map item, List<String> names) {
  final byFold = {for (final e in item.entries) foldText('${e.key}'): e.value};
  for (final n in names) {
    final v = byFold[n];
    if (v != null && '$v'.trim().isNotEmpty) return v;
  }
  return null;
}

MagoMovement? _fromMap(Map item, DateTime now) {
  final date = _date(_field(item, ['fecha', 'date', 'dia']), now);
  final rawAmount = _field(item, ['monto', 'importe', 'amount', 'valor']);
  final amount = _amount(rawAmount);
  if (date == null || amount == null || amount == 0) return null;
  final type = _text(_field(item, ['tipo', 'type', 'categoria']));
  final counterparty = _text(
    _field(item, [
      'contraparte',
      'comercio',
      'nombre',
      'descripcion',
      'detalle',
      'concepto',
    ]),
  );
  final direction = _text(_field(item, ['sentido', 'direccion', 'movimiento']));
  final inflow = direction != null
      ? _isInflowWord(direction)
      : amount < 0
      ? false
      : _isInflowWord('${type ?? ''} ${counterparty ?? ''}');
  final op = _text(
    _field(item, [
      'operacion',
      'numero de operacion',
      'nro de operacion',
      'numero_operacion',
      'id',
    ]),
  )?.replaceAll(RegExp(r'[^\dA-Za-z]'), '');
  return MagoMovement(
    date: date,
    amountCents: amount.abs(),
    inflow: inflow,
    counterparty: counterparty,
    type: type,
    operationId: op == null || op.isEmpty || op == '0' ? null : op,
  );
}

String? _text(Object? v) {
  final s = v == null ? '' : '$v'.trim();
  return s.isEmpty ? null : s;
}

/// Signed cents: MAGO may write `-12345.67`, `"$ 12.345,67"` or `12345`.
int? _amount(Object? v) {
  if (v is num) return (v * 100).round();
  if (v is! String) return null;
  final cents = parseArsAmountToCents(v.contains(',') ? v : _dotted(v));
  if (cents == null) return null;
  return RegExp(r'-\s*\$|^\s*-|\$\s*-').hasMatch(v) ? -cents : cents;
}

/// "12345.67" (JSON style) to "12345,67", which [parseArsAmountToCents]
/// reads as decimals. "12.345" stays (Argentine thousands).
String _dotted(String s) {
  final m = RegExp(r'^(.*\d)\.(\d{1,2})(\D*)$').firstMatch(s.trim());
  return m == null ? s : '${m[1]},${m[2]}${m[3]}';
}

DateTime? _date(Object? v, DateTime now) {
  if (v == null) return null;
  final s = '$v'.trim();
  final d = DateTime.tryParse(s) ?? parseArDate(s, now: now);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

const _inflowWords = [
  'ingreso',
  'entrada',
  'recib',
  'cobr',
  'rendimiento',
  'devolucion',
  'reintegro',
  'reembolso',
  'acreditacion',
  'deposito',
  'te enviaron',
  'te transfirieron',
];

bool _isInflowWord(String s) {
  final t = foldText(s);
  return _inflowWords.any(t.contains);
}

/// A movement line starts with its date: `03/11/2026 | egreso | ...`.
final _recordStart = RegExp(
  r'^\W{0,3}(\d{1,2})\s*/\s*(\d{1,2})(?:\s*/\s*(\d{2,4}))?\b',
);

/// The asked-for format: `DD/MM/AAAA | egreso | 12.345,67 | Coto | pago |
/// 123`. Survives a chat bubble that wraps a movement into several lines
/// (lines that don't start with a date continue the previous movement) and
/// screenshots read by OCR (a `|` read as `I`, `l` or `!`).
List<MagoMovement> _parseRecords(String text, DateTime now) {
  final records = <String>[];
  var continuations = 0;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw
        .replaceAll(RegExp(r'\s[Il!¦]\s'), ' | ')
        .replaceAll(RegExp(r'\s*\|\s*'), ' | ')
        .trim();
    if (line.isEmpty) continue;
    if (_recordStart.hasMatch(line) && line.contains('|')) {
      records.add(line);
      continuations = 0;
    } else if (records.isNotEmpty &&
        continuations < 2 &&
        // Fewer than the 6 fields (a trailing "|" is not one more).
        '|'.allMatches(records.last.replaceAll(RegExp(r'[\s|]+$'), '')).length <
            5) {
      // Wrapped by the chat bubble: glue it back.
      records[records.length - 1] = '${records.last} $line';
      continuations++;
    }
  }
  final out = <MagoMovement>[];
  for (final r in records) {
    final f = r
        .replaceAll(RegExp(r'^[\s|]+|[\s|]+$'), '')
        .split('|')
        .map((c) => c.trim())
        .toList();
    if (f.length < 3) continue;
    final d = _recordStart.firstMatch(f[0]);
    if (d == null) continue;
    final day = int.parse(d[1]!);
    final month = int.parse(d[2]!);
    if (month < 1 || month > 12 || day < 1 || day > 31) continue;
    var year = d[3] == null ? now.year : int.parse(d[3]!);
    if (year < 100) year += 2000;
    var date = DateTime(year, month, day);
    if (d[3] == null && date.isAfter(now.add(const Duration(days: 1)))) {
      date = DateTime(year - 1, month, day);
    }
    // Direction and amount, in whichever order MAGO left them.
    int? amount;
    bool? inflow;
    var rest = 1;
    for (; rest < f.length && rest <= 2; rest++) {
      final c = f[rest];
      final folded = foldText(c);
      if (amount == null && RegExp(r'\d').hasMatch(c)) {
        amount = _amount(c);
        if (amount != null && amount < 0) inflow ??= false;
      } else if (inflow == null &&
          (folded.contains('egreso') ||
              folded.contains('ingreso') ||
              folded.contains('salida') ||
              folded.contains('entrada'))) {
        inflow = folded.contains('ingreso') || folded.contains('entrada');
      } else {
        break;
      }
    }
    if (amount == null || amount == 0) continue;
    String? field(int i) {
      if (i >= f.length) return null;
      final v = f[i].trim();
      return v.isEmpty || v == '-' ? null : v;
    }

    final counterparty = field(rest);
    final type = field(rest + 1);
    final op = field(rest + 2)?.replaceAll(RegExp(r'\D'), '');
    out.add(
      MagoMovement(
        date: date,
        amountCents: amount.abs(),
        inflow: inflow ?? _isInflowWord('${type ?? ''} ${counterparty ?? ''}'),
        counterparty: counterparty,
        type: type,
        operationId: op == null || op.length < 6 ? null : op,
      ),
    );
  }
  return out;
}

/// A line (or table row) with a date and a `$` amount.
List<MagoMovement> _parseLines(String text, DateTime now) {
  final out = <MagoMovement>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (!line.contains(r'$')) continue;
    final date = _date(line, now) ?? _shortDate(line, now);
    final cents = parseArsAmountToCents(line.substring(line.indexOf(r'$')));
    if (date == null || cents == null || cents == 0) continue;
    final signed = RegExp(r'-\s*\$|\$\s*-').hasMatch(line);
    final positive = RegExp(r'\+\s*\$|\$\s*\+').hasMatch(line);
    final cells = line.contains('|')
        ? line.split('|').map((c) => c.trim()).where((c) => c.isNotEmpty)
        : [line];
    String? counterparty;
    for (final c in cells) {
      if (cells.length > 1 && parseArDate(c, now: now) != null) continue;
      final words = c
          .replaceAll(RegExp(r'[-+]?\s*\$\s*[-+]?\s*[\d.,]+'), '')
          .replaceAll(RegExp(r'\d{1,4}[/-]\d{1,2}(?:[/-]\d{2,4})?'), '')
          .replaceAll(RegExp(r'^[\s\-–•*:]+|[\s\-–•*:]+$'), '')
          .trim();
      if (words.length > (counterparty?.length ?? 0)) counterparty = words;
    }
    out.add(
      MagoMovement(
        date: date,
        amountCents: cents,
        inflow: signed ? false : positive || _isInflowWord(line),
        counterparty: counterparty == null || counterparty.isEmpty
            ? null
            : counterparty,
      ),
    );
  }
  return out;
}

/// "03/11" (day/month, no year), the year of [now].
DateTime? _shortDate(String line, DateTime now) {
  final m = RegExp(r'(?<![\d/])(\d{1,2})/(\d{1,2})(?![\d/])').firstMatch(line);
  if (m == null) return null;
  final day = int.parse(m[1]!);
  final month = int.parse(m[2]!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  var d = DateTime(now.year, month, day);
  if (d.isAfter(now.add(const Duration(days: 1)))) {
    d = DateTime(now.year - 1, month, day);
  }
  return d;
}

/// [incoming] added to [current] without the movements already there (MAGO
/// repeats rows when it sends the list in parts). Within one paste, two equal
/// rows stay: two coffees the same day are two coffees.
List<MagoMovement> mergeMagoMovements(
  List<MagoMovement> current,
  List<MagoMovement> incoming,
) {
  final seen = {for (final m in current) m.key};
  return [
    ...current,
    for (final m in incoming)
      if (!seen.contains(m.key)) m,
  ];
}

// ---------------------------------------------------------------------------
// Comparing with the app
// ---------------------------------------------------------------------------

/// A movement of the app that touches the Mercado Pago wallet, seen from it:
/// a transfer out of MP is an outflow, one into MP an inflow.
class AppMovement {
  const AppMovement({
    required this.id,
    required this.date,
    required this.amountCents,
    required this.inflow,
    required this.kind,
    this.counterparty,
    this.externalId,
  });

  final int id;
  final DateTime date;
  final int amountCents;
  final bool inflow;
  final TxKind kind;
  final String? counterparty;
  final String? externalId;
}

/// Same operation, but the app has it different. Only what differs is set.
class MagoMismatch {
  const MagoMismatch({
    required this.mago,
    required this.app,
    required this.amount,
    required this.date,
    required this.direction,
  });

  final MagoMovement mago;
  final AppMovement app;
  final bool amount;
  final bool date;

  /// Expense in the app, income in MP (or the other way round).
  final bool direction;
}

class MagoMatch {
  const MagoMatch(this.mago, this.app);

  final MagoMovement mago;
  final AppMovement app;

  /// The app does not have the operation number yet: saving it makes the
  /// next comparison (and a later shared receipt) exact.
  bool get canLink => mago.operationId != null && app.externalId == null;
}

class MagoReconciliation {
  const MagoReconciliation({
    required this.missing,
    required this.mismatches,
    required this.matches,
    required this.onlyInApp,
  });

  /// In Mercado Pago, not in the app.
  final List<MagoMovement> missing;
  final List<MagoMismatch> mismatches;
  final List<MagoMatch> matches;

  /// In the app's MP wallet, not in MAGO's list.
  final List<AppMovement> onlyInApp;
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

int daysApart(DateTime a, DateTime b) =>
    (_day(a).difference(_day(b)).inHours / 24).round().abs();

/// Counterparties that look like the same one ("COTO CICSA" vs "Coto").
bool sameCounterparty(String? a, String? b) {
  final x = foldText(a ?? '');
  final y = foldText(b ?? '');
  if (x.isEmpty || y.isEmpty) return false;
  if (x.contains(y) || y.contains(x)) return true;
  Set<String> words(String s) => {
    for (final w in s.split(RegExp(r'[^a-z0-9]+')))
      if (w.length >= 4) w,
  };
  return words(x).intersection(words(y)).isNotEmpty;
}

/// Compares MAGO's list with the app's MP movements of the same month.
///
/// 1. Same operation number: the same movement (a mismatch if amount,
///    direction or day differ).
/// 2. Same direction and amount, up to 2 days apart: the same movement
///    (closest day first, then counterparty).
/// 3. Same counterparty and direction-or-amount, up to 1 day apart: the app
///    has it wrong (an OCR misread, an expense saved as income).
/// What is left is missing in the app, or only in the app.
MagoReconciliation reconcileMago(
  List<MagoMovement> mago,
  List<AppMovement> app,
) {
  final freeApp = [...app];
  final pending = <MagoMovement>[];
  final mismatches = <MagoMismatch>[];
  final matches = <MagoMatch>[];

  void pair(MagoMovement m, AppMovement a) {
    freeApp.remove(a);
    final amount = m.amountCents != a.amountCents;
    final direction = m.inflow != a.inflow;
    final date = daysApart(m.date, a.date) > 1;
    if (amount || direction || date) {
      mismatches.add(
        MagoMismatch(
          mago: m,
          app: a,
          amount: amount,
          date: date,
          direction: direction,
        ),
      );
    } else {
      matches.add(MagoMatch(m, a));
    }
  }

  // 1. Operation number.
  for (final m in mago) {
    final a = m.operationId == null
        ? null
        : freeApp.where((a) => a.externalId == m.operationId).firstOrNull;
    if (a != null) {
      pair(m, a);
    } else {
      pending.add(m);
    }
  }

  // Two different operation numbers are never the same movement.
  bool compatible(MagoMovement m, AppMovement a) =>
      m.operationId == null ||
      a.externalId == null ||
      m.operationId == a.externalId;

  AppMovement? best(MagoMovement m, bool Function(AppMovement) ok) {
    AppMovement? found;
    for (final a in freeApp) {
      if (!compatible(m, a) || !ok(a)) continue;
      if (found == null) {
        found = a;
        continue;
      }
      final d = daysApart(m.date, a.date) - daysApart(m.date, found.date);
      if (d < 0 ||
          (d == 0 &&
              sameCounterparty(m.counterparty, a.counterparty) &&
              !sameCounterparty(m.counterparty, found.counterparty))) {
        found = a;
      }
    }
    return found;
  }

  // 2. Same amount and direction, close in time.
  final left = <MagoMovement>[];
  for (final m in pending) {
    final a = best(
      m,
      (a) =>
          a.inflow == m.inflow &&
          a.amountCents == m.amountCents &&
          daysApart(m.date, a.date) <= 2,
    );
    if (a != null) {
      matches.add(MagoMatch(m, a));
      freeApp.remove(a);
    } else {
      left.add(m);
    }
  }

  // 3. Same counterparty and day, something else differs.
  final missing = <MagoMovement>[];
  for (final m in left) {
    final a = best(
      m,
      (a) =>
          daysApart(m.date, a.date) <= 1 &&
          sameCounterparty(m.counterparty, a.counterparty) &&
          // A transfer's direction is not wrong, it is another movement.
          (a.inflow == m.inflow || a.kind != TxKind.transfer),
    );
    if (a != null) {
      pair(m, a);
    } else {
      missing.add(m);
    }
  }

  int byDate(DateTime a, DateTime b) => a.compareTo(b);
  return MagoReconciliation(
    missing: missing..sort((a, b) => byDate(a.date, b.date)),
    mismatches: mismatches..sort((a, b) => byDate(a.mago.date, b.mago.date)),
    matches: matches,
    onlyInApp: freeApp..sort((a, b) => byDate(a.date, b.date)),
  );
}

/// Whether [m] went to (or came from) the owner themself: probably between
/// their own wallets, not an expense.
bool isToSelf(MagoMovement m, Iterable<String> ownerNames) {
  final cp = m.counterparty ?? '';
  if (foldText(cp).isEmpty) return false;
  // "Ana Gómez - Banco": the name may come with extra words around.
  final parts = [cp, ...cp.split(RegExp(r'\s[-–|]\s|[(),]'))];
  return ownerNames.any(
    (o) =>
        parts.any((p) => sameOwnerName(o, p)) ||
        (foldText(o).length > 3 && foldText(cp).contains(foldText(o))),
  );
}

/// Banks, brokers and wallets by the names they print on a transfer, with
/// words that name the same place in a wallet's name.
const _walletAliases = <String, List<String>>{
  'invertironline': ['iol', 'invertironline', 'invertir online'],
  'invertir online': ['iol', 'invertironline', 'invertir online'],
  'naranja': ['naranja'],
  'supervielle': ['supervielle'],
  'binance': ['binance'],
  'brubank': ['brubank'],
  'uala': ['uala'],
  'lemon': ['lemon'],
  'belo': ['belo'],
  'galicia': ['galicia'],
  'santander': ['santander'],
  'bbva': ['bbva', 'frances'],
  'macro': ['macro'],
  'nacion': ['nacion'],
  'provincia': ['provincia'],
  'personal pay': ['personal pay'],
  'cocos': ['cocos'],
  'balanz': ['balanz'],
  'ppi': ['ppi', 'portfolio personal'],
};

/// The wallet (id) a movement with [counterparty] went to or came from when
/// the counterparty is one of the user's own banks or brokers: "Invertironline
/// S.a." is the wallet "Inversiones (IOL)". Null when none matches.
int? ownWalletFor(String? counterparty, Map<int, String> wallets) {
  final cp = foldText(counterparty ?? '');
  if (cp.isEmpty) return null;
  bool word(String haystack, String w) =>
      RegExp('(?<![a-z0-9])${RegExp.escape(w)}(?![a-z0-9])').hasMatch(haystack);
  for (final e in _walletAliases.entries) {
    if (!cp.contains(e.key)) continue;
    for (final w in wallets.entries) {
      final name = foldText(w.value);
      if (e.value.any((alias) => word(name, alias))) return w.key;
    }
  }
  return null;
}

/// Mercado Pago's own balance as MAGO gave it: the `SALDO` line (money
/// available) plus the `RESERVAS` one (money set aside, still in the
/// account). Null without a `SALDO` line.
({int available, int reserved})? parseMagoBalance(String text) {
  int? read(String label) {
    final m = RegExp(
      '$label'
      r'\W{0,12}?(-?\s*\$?\s*[\d.,]+)',
    ).firstMatch(foldText(text));
    return m == null ? null : _amount(m[1]!)?.abs();
  }

  final available = read('saldo');
  if (available == null) return null;
  return (available: available, reserved: read('reservas') ?? 0);
}
