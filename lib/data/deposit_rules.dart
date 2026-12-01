import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;

import 'database.dart';

const depositRulesKey = 'deposit_rules';
const defaultDepositCents = 4500;

/// Minimum intake deposit: a shop-wide default with optional per-category
/// amounts (for example e-bikes or consoles).
class DepositRules {
  const DepositRules({
    this.defaultCents = defaultDepositCents,
    this.byCategory = const {},
  });

  final int defaultCents;
  final Map<String, int> byCategory;

  int centsFor(String? category) =>
      category == null ? defaultCents : (byCategory[category] ?? defaultCents);

  DepositRules withCategory(String category, int? cents) {
    final next = {...byCategory};
    if (cents == null || cents == defaultCents) {
      next.remove(category);
    } else {
      next[category] = cents;
    }
    return DepositRules(defaultCents: defaultCents, byCategory: next);
  }

  Map<String, Object?> toJson() => {
        'default': defaultCents,
        'categories': byCategory,
      };

  static DepositRules fromJson(Object? decoded) {
    if (decoded is! Map) return const DepositRules();
    final fallback = decoded['default'];
    final categories = decoded['categories'];
    return DepositRules(
      defaultCents: fallback is int && fallback > 0 ? fallback : 4500,
      byCategory: {
        if (categories is Map)
          for (final entry in categories.entries)
            if (entry.key is String && entry.value is int && entry.value > 0)
              entry.key as String: entry.value as int,
      },
    );
  }
}

Future<DepositRules> loadDepositRules(AppDatabase database) async {
  try {
    return DepositRules.fromJson(
      jsonDecode(await database.readSetting(depositRulesKey, '{}')),
    );
  } catch (_) {
    return const DepositRules();
  }
}

Future<void> saveDepositRules(AppDatabase database, DepositRules rules) =>
    database.writeSetting(depositRulesKey, jsonEncode(rules.toJson()));

Future<List<String>> depositCategoryNames(AppDatabase database) async {
  final rows = await (database.select(database.deviceCategories)
        ..orderBy([
          (c) => OrderingTerm.asc(c.sortOrder),
          (c) => OrderingTerm.asc(c.name),
        ]))
      .get();
  return [for (final row in rows) row.name];
}
