import 'dart:convert';

import 'package:drift/drift.dart';

import '../database.dart';
import '../tables/app_settings.dart';

part 'settings_dao.g.dart';

@DriftAccessor(tables: [AppSettings])
class SettingsDao extends DatabaseAccessor<AppDatabase>
    with _$SettingsDaoMixin {
  SettingsDao(super.db);

  static const ownerNamesKey = 'ownerNames';
  static const themeSeedKey = 'themeSeed';

  /// Pesos (en centavos) por dólar, para los totales en pesos.
  static const usdRateKey = 'usdRate';

  /// Última foto del portfolio de IOL de una billetera (JSON de
  /// `IolSnapshot`).
  static String iolSnapshotKey(int accountId) => 'iolSnapshot:$accountId';

  /// Perfil de riesgo para "Consultar a Claude".
  static const investRiskKey = 'investRisk';

  /// Supuestos de la proyección de objetivos (JSON de `GoalAssumptions`).
  static const goalAssumptionsKey = 'goalAssumptions';

  /// Como mucho tantos nombres: alcanza para "Juan Pérez" y sus variantes.
  static const maxOwnerNames = 5;

  Future<String?> getValue(String key) async => (await (select(
    appSettings,
  )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Stream<String?> watchValue(String key) => (select(
    appSettings,
  )..where((s) => s.key.equals(key))).watchSingleOrNull().map((s) => s?.value);

  Future<void> setValue(String key, String value) =>
      into(appSettings)
          .insertOnConflictUpdate(AppSetting(key: key, value: value));

  Future<void> deleteValue(String key) =>
      (delete(appSettings)..where((s) => s.key.equals(key))).go();

  /// Los nombres con los que el usuario figura en los comprobantes de MP.
  Future<List<String>> ownerNames() async {
    final raw = await getValue(ownerNamesKey);
    if (raw == null) return const [];
    try {
      return [for (final n in jsonDecode(raw) as List) n as String];
    } catch (_) {
      return const [];
    }
  }

  /// Suma [name] a los nombres del dueño (sin duplicar, el más reciente
  /// primero).
  Future<void> addOwnerName(String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    final key = n.toLowerCase();
    final current = await ownerNames();
    final next = [
      n,
      for (final o in current)
        if (o.toLowerCase() != key) o,
    ].take(maxOwnerNames).toList();
    await setValue(ownerNamesKey, jsonEncode(next));
  }
}
