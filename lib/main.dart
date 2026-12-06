import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/utils/locale.dart';
import 'ingest/share/share_intake.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await initLocale();
  // Leftovers from a crash mid-processing; receipts are never kept. Awaited
  // so it can't race with the processing of the receipt that opened the app.
  await purgeReceiptCache();
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Bricolage Grotesque'], text);
  });
  runApp(const ProviderScope(child: GastosApp()));
}
