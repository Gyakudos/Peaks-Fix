import 'package:flutter_test/flutter_test.dart';
import 'package:vola_fix/data/deposit_rules.dart';

void main() {
  test('deposit rules use the category amount, else the default', () {
    final rules = const DepositRules(defaultCents: 4500)
        .withCategory('E-Bike', 15000)
        .withCategory('Console', 4500);
    expect(rules.centsFor('E-Bike'), 15000);
    expect(rules.centsFor('Console'), 4500);
    expect(rules.byCategory.containsKey('Console'), isFalse);
    expect(rules.centsFor(null), 4500);

    final restored = DepositRules.fromJson(rules.toJson());
    expect(restored.centsFor('E-Bike'), 15000);
    expect(DepositRules.fromJson('junk').centsFor('x'), 4500);
  });
}
