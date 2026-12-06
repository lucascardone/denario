import 'package:drift/drift.dart';

import '../database.dart';
import '../tables/merchant_rules.dart';

part 'merchant_rules_dao.g.dart';

String normalizeMerchant(String s) => s.trim().toLowerCase();

@DriftAccessor(tables: [MerchantRules])
class MerchantRulesDao extends DatabaseAccessor<AppDatabase>
    with _$MerchantRulesDaoMixin {
  MerchantRulesDao(super.db);

  /// Categoría de la regla cuyo pattern está contenido en la contraparte
  /// (la más larga gana). null si no hay match.
  Future<int?> categoryFor(String counterparty) async {
    final text = normalizeMerchant(counterparty);
    if (text.isEmpty) return null;
    final rules = await select(merchantRules).get();
    MerchantRule? best;
    for (final r in rules) {
      if (text.contains(r.pattern) &&
          (best == null || r.pattern.length > best.pattern.length)) {
        best = r;
      }
    }
    return best?.categoryId;
  }

  /// Aprende (upsert por pattern) que [counterparty] va a [categoryId].
  Future<void> learn(String counterparty, int categoryId) async {
    final pattern = normalizeMerchant(counterparty);
    if (pattern.isEmpty) return;
    await into(merchantRules).insert(
      MerchantRulesCompanion.insert(pattern: pattern, categoryId: categoryId),
      onConflict: DoUpdate(
        (_) => MerchantRulesCompanion(categoryId: Value(categoryId)),
        target: [merchantRules.pattern],
      ),
    );
  }
}
