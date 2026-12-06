import 'dart:convert';

import '../core/utils/money.dart';
import 'reflection.dart';

/// Marks the block Claude answers with when asked to read the IOL portfolio
/// (see [iolSyncPrompt]). The app never talks to IOL: Claude does, through
/// its IOL connector, and the result comes back by the clipboard.
const kIolMarker = 'GASTOS_IOL_V1';

/// One position of the portfolio, valued in its own [currency].
class IolHolding {
  const IolHolding({
    required this.ticker,
    required this.name,
    required this.type,
    required this.quantity,
    required this.currency,
    required this.valueCents,
    this.dayChangePct,
    this.gainPct,
  });

  final String ticker;
  final String name;
  final String type;
  final double quantity;
  final String currency;
  final int valueCents;
  final double? dayChangePct;
  final double? gainPct;

  Map<String, Object?> toJson() => {
    'ticker': ticker,
    'name': name,
    'type': type,
    'quantity': quantity,
    'currency': currency,
    'valueCents': valueCents,
    'dayChangePct': dayChangePct,
    'gainPct': gainPct,
  };

  factory IolHolding.fromJson(Map<String, Object?> j) => IolHolding(
    ticker: j['ticker'] as String,
    name: j['name'] as String? ?? '',
    type: j['type'] as String? ?? '',
    quantity: (j['quantity'] as num).toDouble(),
    currency: j['currency'] as String? ?? kArs,
    valueCents: j['valueCents'] as int,
    dayChangePct: (j['dayChangePct'] as num?)?.toDouble(),
    gainPct: (j['gainPct'] as num?)?.toDouble(),
  );
}

/// The whole account as Claude read it from IOL.
class IolSnapshot {
  const IolSnapshot({
    required this.date,
    required this.totalArsCents,
    required this.holdings,
    this.cashArsCents = 0,
    this.cashUsdCents = 0,
    this.mepRateCents,
  });

  final DateTime date;

  /// Holdings + cash, in pesos: what the investment wallet is worth.
  final int totalArsCents;
  final List<IolHolding> holdings;
  final int cashArsCents;
  final int cashUsdCents;

  /// Dollar rate Claude used for the USD positions (cents of peso per US$ 1).
  final int? mepRateCents;

  /// Positions in pesos.
  int get holdingsArsCents => holdings
      .where((h) => h.currency != kUsd)
      .fold(0, (sum, h) => sum + h.valueCents);

  /// Everything in dollars: positions + cash.
  int get usdCents => holdings
      .where((h) => h.currency == kUsd)
      .fold(cashUsdCents, (sum, h) => sum + h.valueCents);

  /// Holdings sorted by value, biggest first (dollars converted with
  /// [mepRateCents] when there is one).
  List<IolHolding> get sortedHoldings {
    int ars(IolHolding h) => h.currency == kUsd && mepRateCents != null
        ? h.valueCents * mepRateCents! ~/ 100
        : h.valueCents;
    return [...holdings]..sort((a, b) => ars(b).compareTo(ars(a)));
  }

  String encode() => jsonEncode({
    'date': date.toIso8601String(),
    'totalArsCents': totalArsCents,
    'cashArsCents': cashArsCents,
    'cashUsdCents': cashUsdCents,
    'mepRateCents': mepRateCents,
    'holdings': [for (final h in holdings) h.toJson()],
  });

  static IolSnapshot? decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      return IolSnapshot(
        date: DateTime.parse(j['date'] as String),
        totalArsCents: j['totalArsCents'] as int,
        cashArsCents: j['cashArsCents'] as int? ?? 0,
        cashUsdCents: j['cashUsdCents'] as int? ?? 0,
        mepRateCents: j['mepRateCents'] as int?,
        holdings: [
          for (final h in j['holdings'] as List)
            IolHolding.fromJson(h as Map<String, Object?>),
        ],
      );
    } catch (_) {
      return null;
    }
  }
}

/// Reads Claude's answer: finds [kIolMarker] and the JSON object after it,
/// ignoring code fences and any text around. Null when there is no valid
/// block (so a random clipboard never gets applied).
///
/// The total is always added up here (positions + all the cash, dollars at
/// `dolarMep` or else [usdRateCents]): a total typed by Claude is ignored,
/// because it tends to skip committed cash or price bonds per lot.
IolSnapshot? parseIolSnapshot(String text, {DateTime? now, int? usdRateCents}) {
  final at = text.indexOf(kIolMarker);
  if (at < 0) return null;
  final start = text.indexOf('{', at);
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  final Map<String, Object?> j;
  try {
    j = jsonDecode(text.substring(start, end + 1)) as Map<String, Object?>;
  } catch (_) {
    return null;
  }

  final rawHoldings = j['tenencias'];
  if (rawHoldings is! List) return null;
  final holdings = <IolHolding>[];
  for (final item in rawHoldings) {
    if (item is! Map) return null;
    final ticker = item['ticker'];
    final quantity = _number(item['cantidad']);
    final price = _number(item['precio']);
    // Price per unit (bonds quote per 100 nominals: IOL's unit_price is
    // already divided). Without a price, take Claude's value.
    final value = price != null && quantity != null
        ? (quantity * price * 100).round()
        : _cents(item['valor']);
    if (ticker is! String || ticker.trim().isEmpty) return null;
    if (quantity == null || value == null) return null;
    holdings.add(
      IolHolding(
        ticker: ticker.trim().toUpperCase(),
        name: (item['nombre'] as String?)?.trim() ?? '',
        type: (item['tipo'] as String?)?.trim() ?? '',
        quantity: quantity,
        currency: _currency(item['moneda']),
        valueCents: value,
        dayChangePct: _number(item['variacionDia']),
        gainPct: _number(item['gananciaPct']),
      ),
    );
  }

  final cashArs = _cents(j['efectivoArs']) ?? 0;
  final cashUsd = _cents(j['efectivoUsd']) ?? 0;
  final mep = _cents(j['dolarMep']) ?? usdRateCents;
  var total = cashArs;
  var usd = cashUsd;
  for (final h in holdings) {
    if (h.currency == kUsd) {
      usd += h.valueCents;
    } else {
      total += h.valueCents;
    }
  }
  if (usd != 0) {
    if (mep == null || mep <= 0) return null; // dollars need a rate
    total += usd * mep ~/ 100;
  }
  if (total <= 0) return null;

  final clock = now ?? DateTime.now();
  var date = DateTime.tryParse('${j['fecha'] ?? ''}') ?? clock;
  if (date.isAfter(clock)) date = clock;

  return IolSnapshot(
    date: date,
    totalArsCents: total,
    holdings: holdings,
    cashArsCents: cashArs,
    cashUsdCents: cashUsd,
    mepRateCents: mep,
  );
}

double? _number(Object? v) {
  if (v is num) return v.toDouble();
  if (v is! String) return null;
  var s = v.replaceAll(RegExp(r'[^\d,.\-]'), '');
  // "1.234,56" (argentino) -> "1234.56"
  if (s.contains(',')) s = s.replaceAll('.', '').replaceAll(',', '.');
  return double.tryParse(s);
}

int? _cents(Object? v) {
  final n = _number(v);
  return n == null ? null : (n * 100).round();
}

String _currency(Object? v) {
  final s = '${v ?? ''}'.toLowerCase();
  return s.contains('usd') || s.contains('dolar') || s.contains('dólar')
      ? kUsd
      : kArs;
}

/// Asks Claude for the portfolio as a [kIolMarker] block, as cheaply as
/// possible: two tool calls and no commentary.
String iolSyncPrompt() =>
    '''
Usá el conector de IOL. Llamá SOLO a: get_portfolio (argentina), get_balance y get_asset_quote de AL30 y AL30D (BCBA, t1) para el dólar MEP. No analices nada, no busques en la web y no escribas texto extra.

Respondé únicamente con este bloque, completo con mis datos reales:

$kIolMarker
{"fecha":"<ISO 8601 de ahora>","efectivoArs":<get_balance arg_ars: suma de totals t0+t1+t2+t3, que incluye lo comprometido en órdenes>,"efectivoUsd":<lo mismo con arg_usd + eeuu_usd>,"dolarMep":<unit_price de AL30 / unit_price de AL30D>,"tenencias":[{"ticker":"<symbol>","nombre":"<description>","tipo":"<type>","cantidad":<quantity>,"precio":<unit_price, NO lot_price>,"moneda":"<currency: ARS o USD>","variacionDia":<daily_change_pct>}]}

Incluí TODAS las posiciones, también los fondos (FCI) y las que están en dólares. No calcules totales: la app los suma. Números con punto decimal y sin separador de miles.''';

/// Risk profiles for [iolAdvisorPrompt].
const kRiskProfiles = ['conservador', 'moderado', 'agresivo'];

/// Opens an on-demand advisory session about the portfolio. It gets the
/// goals, what the user gave it and the portfolio: never the expenses.
/// Operations are always confirmed in the chat and then approved by mail.
String iolAdvisorPrompt({
  required String risk,
  int? nextGoalUsdCents,
  int? finalGoalUsdCents,
  Iterable<String> learnings = const [],
}) {
  final goal = [
    if (nextGoalUsdCents != null && nextGoalUsdCents != finalGoalUsdCents)
      'próximo escalón ${formatMoney(nextGoalUsdCents, kUsd)}',
    if (finalGoalUsdCents != null)
      'objetivo final ${formatMoney(finalGoalUsdCents, kUsd)}',
  ].join('; ');
  return '''
Sos mi asistente de inversiones. Usá el conector de IOL.
Meta: ${goal.isEmpty ? 'hacer crecer mi patrimonio' : goal} (en dólares de hoy). Riesgo: $risk.

CARTERA OBJETIVO: proponé una distribución por bloques (por ejemplo
CEDEARs de índice, CEDEARs individuales, dólar líquido, bonos, acciones
argentinas y pesos) acorde a mi riesgo y a mi meta, con un margen de
±5 puntos por bloque. Mostrámela antes de seguir.

PASO 1 – Foto: get_portfolio, get_balance y get_activities
(órdenes pendientes y depósitos nuevos). Valuá todo en ARS y USD MEP
y compará cada bloque con el objetivo.

PASO 2 – Contexto: noticias de mis 5 posiciones más grandes, MEP/CCL,
riesgo país, tasas (caución, plazo fijo) e inflación. Solo lo que
cambie una decisión.

PASO 3 – Plan de órdenes. Reglas:
- Actuá solo si un bloque se sale de su margen, si hay efectivo
  sin usar que pese en la cartera, o si una noticia cambia la razón
  por la que tengo un activo.
- Toda venta tiene destino: qué compro con esa plata, cuánto y
  por qué. Nunca "vender" suelto.
- Rebalanceá primero con plata nueva y vendé solo si no alcanza.
- Venta y compra en el mismo plazo de liquidación, para que la
  plata esté disponible cuando hay que pagar.
- Nada tan chico que las comisiones se coman la operación.
- Siempre con precio límite, nunca a mercado.
- Si no hay que hacer nada, decilo y explicá por qué.

${learningsSection(learnings)}FORMATO:
1. Resumen en 3 líneas.
2. Tabla de órdenes en el orden en que se ejecutan: operación |
   activo | cantidad | precio límite | monto | plazo | de dónde
   sale la plata.
3. Efectivo antes y después.
4. Por qué y riesgos de cada orden; marcá las especulativas.
5. Cartera resultante vs objetivo.

EJECUCIÓN:
- NUNCA ejecutes sin mi confirmación explícita en el chat.
- Validá cada orden (validate_order / validate_multiple_orders)
  y mostrame el resultado antes de pedirme confirmación.
- Recordame que IOL me pide aprobar por mail.
- No es asesoramiento profesional.
''';
}
