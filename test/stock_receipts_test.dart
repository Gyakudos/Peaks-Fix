import 'package:flutter_test/flutter_test.dart';
import 'package:vola_fix/data/financials.dart';
import 'package:vola_fix/data/stock_receipts.dart';

void main() {
  final receipt = StockReceipt(
    id: '1',
    receivedAt: DateTime(2026, 5, 10),
    shippingCents: 500,
    trackingNumber: '1Z999',
    lines: const [
      StockReceiptLine(
          partId: 1, name: 'Screen', quantity: 2, unitCostCents: 1000),
    ],
  );

  test('total includes shipping and round-trips tracking', () {
    expect(receipt.totalCents, 2500);
    final back = StockReceipt.fromJson(receipt.toJson());
    expect(back.trackingNumber, '1Z999');
    expect(back.totalCents, 2500);
  });

  test('stock spend respects the period', () {
    final now = DateTime(2026, 5, 20);
    expect(stockSpendCents([receipt], FinancialPeriod.thisMonth, now), 2500);
    expect(
        stockSpendCents(
            [receipt], FinancialPeriod.thisMonth, DateTime(2026, 6, 20)),
        0);
  });
}
