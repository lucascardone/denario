import 'package:intl/intl.dart';

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// "Hoy", "Ayer" or [fallback] formatted.
String _relative(DateTime d, DateTime now, DateFormat fallback) {
  final diff = dayOf(now).difference(dayOf(d)).inDays;
  if (diff == 0) return 'Hoy';
  if (diff == 1) return 'Ayer';
  return fallback.format(d);
}

/// "Hoy", "Ayer", "lunes 20 de octubre" (group headers in the list).
String dayHeader(DateTime d, [DateTime? now]) =>
    _relative(d, now ?? DateTime.now(), DateFormat("EEEE d 'de' MMMM"));

/// "Hoy", "Ayer", "20 oct" (date chip).
String shortDate(DateTime d, [DateTime? now]) =>
    _relative(d, now ?? DateTime.now(), DateFormat('d MMM'));
