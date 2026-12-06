import 'package:intl/intl.dart';

/// Amounts are always stored as integer cents. This is the single place
/// that turns them into the Argentine display format: `$ 12.345,67`.
/// Integer-only (no `double`), with a non-breaking space after `$` so the
/// symbol never wraps away from the number.
final NumberFormat _thousands = NumberFormat('#,##0', 'es_AR');

String formatCents(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final pesos = _thousands.format(abs ~/ 100);
  final centavos = (abs % 100).toString().padLeft(2, '0');
  return '$sign\$ $pesos,$centavos';
}

/// Currencies a wallet can hold.
const kArs = 'ARS';
const kUsd = 'USD';

/// "$ 12.345,67" for pesos, "US$ 900,00" for dollars.
String formatMoney(int cents, String currency) {
  if (currency != kUsd) return formatCents(cents);
  return formatCents(cents).replaceFirst(r'$', r'US$');
}

/// Symbol shown before a typed amount.
String currencySymbol(String currency) => currency == kUsd ? r'US$' : r'$';

/// [cents] of [currency] in pesos, using [usdRateCents] (pesos cents per
/// dollar, e.g. 154500 = $ 1.545,00). Null if it is dollars and there is no
/// rate yet.
int? toArsCents(int cents, String currency, int? usdRateCents) {
  if (currency != kUsd) return cents;
  if (usdRateCents == null) return null;
  return (cents * usdRateCents / 100).round();
}

/// The other way: pesos to dollars (cents), null without a rate.
int? fromArsCents(int arsCents, String currency, int? usdRateCents) {
  if (currency != kUsd) return arsCents;
  if (usdRateCents == null || usdRateCents == 0) return null;
  return (arsCents * 100 / usdRateCents).round();
}
