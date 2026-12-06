/// Pure helpers to read Argentine amounts and dates out of noisy text
/// (OCR, PDF text layers, notifications). No Flutter, no plugins.
library;

// ---------------------------------------------------------------------------
// Amounts
// ---------------------------------------------------------------------------

/// A numeric run: digits (or OCR'd `O`/`o`) with `.`/`,` separators. A single
/// space is tolerated only next to a separator (`1 .500`, `1. 500`), so that
/// "1.500 2 cuotas" is not glued into one number.
final _numberToken = RegExp(
  r'(?<![A-RT-Za-rt-zÀ-ÿ\d])[\dOo](?:[\dOo]|[.,](?:\s(?=[\dOo]))?|\s(?=[.,]\s?[\dOo]))*',
);

/// Currency marker right before a number: `$`, `ARS`, or a lone `S` (OCR
/// often reads `$` as `S`).
final _currencyMarker = RegExp(r'(?:\$|\bARS|(?<![A-Za-z])[Ss])\s*-?\s*$');

/// Parses an Argentine money amount into cents.
///
/// "$ 12.345,67" -> 1234567, "$12.345" -> 1234500, "$ 1.500,5" -> 150050,
/// "12345,67" -> 1234567. Tolerates OCR noise: spaces around separators
/// ("$ 1 .500,00"), `S` instead of `$`, `O` instead of `0` inside numbers.
///
/// When the text holds several numbers, the first one preceded by a currency
/// marker wins; otherwise the first number. The sign is ignored (always
/// returns a non-negative amount). Returns null if no number is found.
int? parseArsAmountToCents(String s) {
  final tokens = <_Token>[];
  for (final m in _numberToken.allMatches(s)) {
    final cleaned = m[0]!
        .replaceAll(RegExp(r'\s'), '')
        .replaceAll(RegExp('[Oo]'), '0')
        .replaceAll(RegExp(r'[.,]+$'), '');
    // Must contain at least one real digit (avoid words like "o").
    if (!RegExp(r'\d').hasMatch(m[0]!) || cleaned.isEmpty) continue;
    final prefix = s.substring(0, m.start);
    tokens.add(_Token(cleaned, _currencyMarker.hasMatch(prefix)));
  }
  if (tokens.isEmpty) return null;
  final chosen = tokens.firstWhere((t) => t.hasMarker, orElse: () => tokens[0]);
  return _toCents(chosen.text);
}

class _Token {
  const _Token(this.text, this.hasMarker);
  final String text;
  final bool hasMarker;
}

/// [n] has only digits, `.` and `,`, with no trailing separator.
/// The last separator is the decimal one iff 1–2 digits follow it; otherwise
/// every separator is a thousands separator ("12.345" -> 12345 pesos).
int? _toCents(String n) {
  final lastSep = n.lastIndexOf(RegExp('[.,]'));
  String intPart;
  var decPart = '';
  if (lastSep >= 0 && n.length - lastSep - 1 <= 2) {
    intPart = n.substring(0, lastSep);
    decPart = n.substring(lastSep + 1);
  } else {
    intPart = n;
  }
  intPart = intPart.replaceAll(RegExp('[.,]'), '');
  if (intPart.isEmpty) intPart = '0';
  final pesos = int.tryParse(intPart);
  if (pesos == null) return null;
  final cents = decPart.isEmpty ? 0 : int.parse(decPart.padRight(2, '0'));
  return pesos * 100 + cents;
}

// ---------------------------------------------------------------------------
// Dates
// ---------------------------------------------------------------------------

const _months = <String, int>{
  'enero': 1,
  'ene': 1,
  'febrero': 2,
  'feb': 2,
  'marzo': 3,
  'mar': 3,
  'abril': 4,
  'abr': 4,
  'mayo': 5,
  'may': 5,
  'junio': 6,
  'jun': 6,
  'julio': 7,
  'jul': 7,
  'agosto': 8,
  'ago': 8,
  'septiembre': 9,
  'setiembre': 9,
  'sept': 9,
  'sep': 9,
  'set': 9,
  'octubre': 10,
  'oct': 10,
  'noviembre': 11,
  'nov': 11,
  'diciembre': 12,
  'dic': 12,
};

/// "20 de octubre de 2026", "20 de octubre 2026", "20 oct. 2026",
/// "27/octubre/2026" (MP receipts), "20 de octubre" (no year).
final _textualDate = RegExp(
  r'(?<!\d)(\d{1,2})\s*(?:de\s+|[/\-]\s*)?([a-z]{3,10})\.?(?:\s*(?:de|del|[/\-])?\s*(\d{4})(?!\d))?',
);

/// "20/10/2026", "20/10/26", "20-10-2026", "20.10.2026".
final _numericDate = RegExp(
  r'(?<!\d)(\d{1,2})([/.\-])(\d{1,2})\2(\d{4}|\d{2})(?!\d)',
);

/// "2026-10-20".
final _isoDate = RegExp(r'(?<!\d)(\d{4})-(\d{2})-(\d{2})(?!\d)');

/// Time right after the date: " 14:32", " - 14:32 hs", " a las 14:32",
/// "T14:32:05", " 2:32 p. m.".
final _timeAfter = RegExp(
  r'^[\s,\-–|·t]*(?:a\s+las?\s+|hora:?\s*)?(\d{1,2})(?::|\.(?=\d{2}\s*h))(\d{2})(?::(\d{2}))?\s*(?:(a|p)\.?\s?m\b\.?)?',
);

/// Time right before the date: "14:32 hs - 20/10/2026".
final _timeBefore = RegExp(
  r'(?<!\d)(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(?:hs?\.?)?[\s,\-–|·]*$',
);

/// Parses the first date in [s] using the formats Mercado Pago uses in
/// Argentina, including the time when present (local time).
///
/// Supports "20 de octubre de 2026", "20 de octubre 2026 - 14:32 hs",
/// "lunes, 20 de octubre de 2026 a las 14:32", "20/10/2026 14:32",
/// "20/10/26", "2026-10-20". Month names in Spanish, with or without
/// accents, abbreviated or not (setiembre/septiembre).
///
/// If the year is missing ("20 de octubre"), it is taken from [now]
/// (default: `DateTime.now()`), moving to the previous year when the result
/// would be more than a day in the future. Returns null if nothing valid.
DateTime? parseArDate(String s, {DateTime? now}) {
  final text = _normalize(s);
  final candidates = <_DateMatch>[];

  for (final m in _textualDate.allMatches(text)) {
    final month = _months[m[2]!];
    if (month == null) continue;
    candidates.add(
      _DateMatch(
        m.start,
        m.end,
        int.parse(m[1]!),
        month,
        m[3] == null ? null : int.parse(m[3]!),
      ),
    );
  }
  for (final m in _numericDate.allMatches(text)) {
    candidates.add(
      _DateMatch(
        m.start,
        m.end,
        int.parse(m[1]!),
        int.parse(m[3]!),
        _fullYear(int.parse(m[4]!)),
      ),
    );
  }
  for (final m in _isoDate.allMatches(text)) {
    candidates.add(
      _DateMatch(
        m.start,
        m.end,
        int.parse(m[3]!),
        int.parse(m[2]!),
        int.parse(m[1]!),
      ),
    );
  }
  candidates.sort((a, b) => a.start.compareTo(b.start));

  for (final c in candidates) {
    final date = _build(c, text, now ?? DateTime.now());
    if (date != null) return date;
  }
  return null;
}

class _DateMatch {
  const _DateMatch(this.start, this.end, this.day, this.month, this.year);
  final int start;
  final int end;
  final int day;
  final int month;
  final int? year;
}

DateTime? _build(_DateMatch c, String text, DateTime now) {
  if (c.month < 1 || c.month > 12 || c.day < 1 || c.day > 31) return null;

  var hour = 0, minute = 0, second = 0;
  final after = _timeAfter.firstMatch(text.substring(c.end));
  final before = after == null
      ? _timeBefore.firstMatch(text.substring(0, c.start))
      : null;
  final t = after ?? before;
  if (t != null) {
    hour = int.parse(t[1]!);
    minute = int.parse(t[2]!);
    second = t[3] == null ? 0 : int.parse(t[3]!);
    final ampm = after?[4];
    if (ampm == 'p' && hour < 12) hour += 12;
    if (ampm == 'a' && hour == 12) hour = 0;
    if (hour > 23 || minute > 59 || second > 59) {
      hour = minute = second = 0;
    }
  }

  DateTime make(int year) =>
      DateTime(year, c.month, c.day, hour, minute, second);
  bool valid(DateTime d, int year) =>
      d.year == year && d.month == c.month && d.day == c.day;

  if (c.year != null) {
    final d = make(c.year!);
    return valid(d, c.year!) ? d : null;
  }
  var year = now.year;
  var d = make(year);
  if (d.isAfter(now.add(const Duration(days: 1)))) {
    year -= 1;
    d = make(year);
  }
  return valid(d, year) ? d : null;
}

int _fullYear(int y) => y < 100 ? 2000 + y : y;

String _normalize(String s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛ';
  const to = 'aaaaeeeeiiiioooouuuuAAAAEEEEIIIIOOOOUUUU';
  final buffer = StringBuffer();
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    final i = from.indexOf(ch);
    buffer.write(i >= 0 ? to[i] : ch);
  }
  return buffer.toString().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

/// Lowercase, without accents and with single spaces: for matching labels
/// and names in a way that survives OCR.
String foldText(String s) => _normalize(s).trim();

/// Whether two person names are the same person as banks print them:
/// "GOMEZ, ANA" and "Ana Lucía Gómez" are. Word order, case,
/// accents and middle names don't matter, but the shorter one needs at least
/// two words (a lone "Ana" is anybody).
bool sameOwnerName(String a, String b) {
  if (foldText(a).isNotEmpty && foldText(a) == foldText(b)) return true;
  Set<String> words(String s) => {
    for (final w in foldText(s).split(RegExp(r'[^a-z0-9ñ]+')))
      if (w.length >= 2) w,
  };
  final x = words(a);
  final y = words(b);
  final (small, big) = x.length <= y.length ? (x, y) : (y, x);
  return small.length >= 2 && big.containsAll(small);
}
