import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

/// Shared by `main()` and tests so dates and numbers format the same way.
Future<void> initLocale() async {
  Intl.defaultLocale = 'es_AR';
  await initializeDateFormatting('es_AR');
}
