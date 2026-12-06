import 'package:drift/drift.dart';

/// Preferencias simples clave/valor (p. ej. los nombres del dueño, que el
/// lector de comprobantes aprende solo).
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}
