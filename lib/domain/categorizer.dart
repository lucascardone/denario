/// Seeded categories that receipts point to directly.
const kTransfersToPeopleCategory = 'Transferencias a personas';
const kTransfersReceivedCategory = 'Transferencias recibidas';

/// Interest, dividends and coupons (also MP's daily returns).
const kInvestmentReturnsCategory = 'Rendimientos';

/// Keyword heuristics used when no merchant rule matches.
///
/// Returns the *name* of a seeded category, or null for "Sin categoría".
/// Order matters: the first group with a matching keyword wins.
const _keywords = <String, List<String>>{
  'Supermercado': [
    'coto',
    'carrefour',
    'dia %',
    'supermercado',
    'jumbo',
    'disco',
    'vea',
    'chango',
    'la anonima',
    'la anónima',
    'walmart',
    'makro',
    'vital',
    'diarco',
    'autoservicio',
    'almacen',
    'almacén',
    'verduleria',
    'verdulería',
    'carniceria',
    'carnicería',
    'dietetica',
    'dietética',
  ],
  'Comida/Delivery': [
    'rappi',
    'pedidosya',
    'pedidos ya',
    'mcdonald',
    'burger',
    'mostaza',
    'starbucks',
    'cafe',
    'café',
    'panaderia',
    'panadería',
    'pizzeria',
    'pizzería',
    'restaurant',
    'resto',
    'parrilla',
    'sushi',
    'empanadas',
    'heladeria',
    'heladería',
    'grido',
    'kiosco',
    'kiosko',
  ],
  'Transporte': [
    'sube',
    'uber',
    'cabify',
    'didi',
    'ypf',
    'shell',
    'axion',
    'puma energy',
    'estacionamiento',
    'peaje',
    'autopista',
    'tren',
    'subte',
    'colectivo',
    'nafta',
    'combustible',
  ],
  'Servicios': [
    'edenor',
    'edesur',
    'metrogas',
    'naturgy',
    'aysa',
    'telecentro',
    'personal',
    'movistar',
    'claro',
    'fibertel',
    'flow',
    'telecom',
    'expensas',
    'abl',
    'arba',
    'agip',
    'municipalidad',
    'edea',
    'epe',
    'camuzzi',
    'ecogas',
    'recarga',
  ],
  'Alquiler': ['alquiler', 'inmobiliaria'],
  'Salud': [
    'farmacia',
    'farmacity',
    'osde',
    'swiss medical',
    'galeno',
    'medife',
    'omint',
    'hospital',
    'clinica',
    'clínica',
    'sanatorio',
    'odontologia',
    'odontología',
    'odontologo',
    'odontólogo',
    'laboratorio',
    'optica',
    'óptica',
  ],
  'Salidas': [
    'cine',
    'cinemark',
    'hoyts',
    'teatro',
    'bar ',
    'cerveceria',
    'cervecería',
    'boliche',
    'ticketek',
    'passline',
    'entradas',
  ],
  'Suscripciones': [
    'netflix',
    'spotify',
    'disney',
    'hbo',
    'max ',
    'prime video',
    'amazon prime',
    'youtube',
    'google one',
    'icloud',
    'apple.com',
    'chatgpt',
    'openai',
    'paramount',
    'star+',
    'crunchyroll',
    'gimnasio',
    'megatlon',
  ],
};

/// Keywords match whole words only ("abl" must not match "Pablo"), with
/// accented letters counted as word characters.
final _patterns = {
  for (final entry in _keywords.entries)
    entry.key: [
      for (final keyword in entry.value)
        RegExp(
          '(?<![a-z0-9áéíóúüñ])${RegExp.escape(keyword.trim())}'
          '(?![a-z0-9áéíóúüñ])',
        ),
    ],
};

String? suggestCategoryName(String text) {
  final haystack = text.toLowerCase();
  for (final entry in _patterns.entries) {
    for (final pattern in entry.value) {
      if (pattern.hasMatch(haystack)) return entry.key;
    }
  }
  return null;
}
