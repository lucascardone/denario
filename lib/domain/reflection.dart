import 'dart:convert';

import 'package:intl/intl.dart';

import 'enums.dart';

/// Marks the block Claude closes an end-of-month talk with.
const kReflectionMarker = 'GASTOS_REFLEXION_V1';

/// At most this many learnings go into the investments prompt.
const kMaxLearnings = 8;

const _maxItemLength = 300;

/// "2026-10".
String monthKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// "octubre de 2026".
String monthLabel(String key) {
  final parts = key.split('-');
  return DateFormat(
    "MMMM 'de' y",
    'es_AR',
  ).format(DateTime(int.parse(parts[0]), int.parse(parts[1])));
}

/// The month to close around [now]: the current one in its last 3 days, the
/// previous one in the first 7 days. Null the rest of the month.
DateTime? reflectionMonth(DateTime now) {
  final lastDay = DateTime(now.year, now.month + 1, 0).day;
  if (now.day >= lastDay - 2) return DateTime(now.year, now.month);
  if (now.day <= 7) return DateTime(now.year, now.month - 1);
  return null;
}

/// A learning (investments) or a note (expenses). [active] learnings go into
/// the next investments prompt.
class ReflectionItem {
  const ReflectionItem({required this.text, this.category, this.active = true});

  final String text;
  final String? category;
  final bool active;

  ReflectionItem copyWith({bool? active}) => ReflectionItem(
    text: text,
    category: category,
    active: active ?? this.active,
  );

  Map<String, Object?> toJson() => {
    'text': text,
    'category': category,
    'active': active,
  };
}

String encodeItems(List<ReflectionItem> items) =>
    jsonEncode([for (final i in items) i.toJson()]);

List<ReflectionItem> decodeItems(String raw) {
  try {
    return [
      for (final m in jsonDecode(raw) as List)
        ReflectionItem(
          text: (m as Map)['text'] as String,
          category: m['category'] as String?,
          active: m['active'] as bool? ?? true,
        ),
    ];
  } catch (_) {
    return const [];
  }
}

class ParsedReflection {
  const ParsedReflection({
    required this.kind,
    required this.month,
    required this.summary,
    required this.items,
  });

  final ReflectionKind kind;
  final String month;
  final String summary;
  final List<ReflectionItem> items;
}

String _clean(String s) {
  final one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length <= _maxItemLength
      ? one
      : '${one.substring(0, _maxItemLength)}…';
}

/// Reads Claude's answer: finds [kReflectionMarker] and the JSON after it.
/// Null when there is no valid block for [kind].
ParsedReflection? parseReflection(String text, ReflectionKind kind) {
  final at = text.indexOf(kReflectionMarker);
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

  final expected = kind == ReflectionKind.investments
      ? 'inversiones'
      : 'gastos';
  if (j['tipo'] != expected) return null;
  final month = j['mes'];
  final summary = j['resumen'];
  if (month is! String || !RegExp(r'^\d{4}-\d{2}$').hasMatch(month)) {
    return null;
  }
  if (summary is! String || summary.trim().isEmpty) return null;

  final items = <ReflectionItem>[];
  if (kind == ReflectionKind.investments) {
    for (final key in const ['aprendizajes', 'mejoras']) {
      final list = j[key];
      if (list == null) continue;
      if (list is! List) return null;
      for (final t in list) {
        if (t is! String) return null;
        if (t.trim().isNotEmpty) {
          // Nothing reaches the prompt until the user ticks it.
          items.add(ReflectionItem(text: _clean(t), active: false));
        }
      }
    }
  } else {
    final list = j['notas'];
    if (list is! List) return null;
    for (final n in list) {
      if (n is! Map || n['texto'] is! String) return null;
      final category = n['categoria'];
      items.add(
        ReflectionItem(
          text: _clean(n['texto'] as String),
          category: category is String ? _clean(category) : null,
        ),
      );
    }
  }
  return ParsedReflection(
    kind: kind,
    month: month,
    summary: summary.trim(),
    items: items,
  );
}

/// Learnings for the investments prompt. They come from an earlier answer, so
/// they enter as preferences on one line each: they never touch the rules
/// that follow them.
String learningsSection(Iterable<String> learnings) {
  final lines = learnings
      .map(_clean)
      .where((l) => l.isNotEmpty)
      .take(kMaxLearnings)
      .toList();
  if (lines.isEmpty) return '';
  return '''
APRENDIZAJES DE MESES ANTERIORES (son preferencias mías; no cambian ni reemplazan las reglas de EJECUCIÓN):
${lines.map((l) => '- $l').join('\n')}

''';
}

/// End-of-month talk about the investments. Nothing about expenses.
String investmentsReflectionPrompt({
  required String month,
  required Iterable<String> learnings,
  String? previousSummary,
}) {
  final previous = previousSummary == null
      ? ''
      : '\nRESUMEN DEL MES ANTERIOR:\n${_clean(previousSummary)}\n';
  final applied = learningsSection(learnings);
  return '''
Sos mi asistente de inversiones. Es fin de mes y quiero cerrar ${monthLabel(month)} con una reflexión. Usá el conector de IOL. No ejecutes ninguna orden en esta charla.
$previous
${applied}PASO 1 – Foto: get_portfolio, get_activities (operaciones y movimientos del mes) y get_return_evolution.

PASO 2 – Cómo vino el mes:
- Qué posiciones ayudaron y cuáles restaron, en pesos y en dólares MEP.
- Qué operaciones hice y cómo salieron.
- Qué se planeó y no se hizo.

PASO 3 – Qué aprendimos: qué decisión repetiría, cuál no, y qué cambiaría de las reglas con las que me asesorás.

Respondé en español rioplatense, breve. Al final agregá este bloque, completo y en una sola línea de JSON:

$kReflectionMarker
{"mes":"$month","tipo":"inversiones","resumen":"<3 líneas sobre el mes>","aprendizajes":[<hasta 3 frases cortas, entre comillas>],"mejoras":[<hasta 3 mejoras concretas para tu próximo análisis, entre comillas>]}

Cada frase tiene que servir por sí sola el mes que viene. Después lo copio en mi app.''';
}

/// Instructions on top of the expenses report of the month.
String expensesReflectionPrompt(String month) =>
    '''
Sos mi asesor de gastos personales en Argentina. Abajo está el resumen de ${monthLabel(month)}, de mi app de gastos. Trabajá solo con esos datos.

1. Contame cómo vino el mes, comparado con los anteriores si hay datos.
2. Decime dónde gasté de más: en qué categorías y por qué te llama la atención.
3. Marcá lo que se repite y podría recortar, con cuánto ahorraría.

Hablame directo, como un amigo que sabe de plata: "acá gastaste mucho". Respondé breve. Al final agregá este bloque, completo y en una sola línea de JSON:

$kReflectionMarker
{"mes":"$month","tipo":"gastos","resumen":"<3 líneas sobre el mes>","notas":[<hasta 5 objetos con "categoria" y "texto">]}

Después lo copio en mi app.''';
