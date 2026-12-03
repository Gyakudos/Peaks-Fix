import 'dart:convert';

import 'database.dart';
import 'financials.dart';

/// One item received on a [StockReceipt].
class StockReceiptLine {
  const StockReceiptLine({
    required this.partId,
    required this.name,
    required this.quantity,
    required this.unitCostCents,
  });

  final int partId;
  final String name;
  final int quantity;
  final int unitCostCents;

  int get totalCents => quantity * unitCostCents;

  Map<String, Object?> toJson() => {
        'partId': partId,
        'name': name,
        'quantity': quantity,
        'unitCostCents': unitCostCents,
      };

  static StockReceiptLine fromJson(Map<String, Object?> json) =>
      StockReceiptLine(
        partId: (json['partId'] as num).toInt(),
        name: json['name'] as String? ?? '',
        quantity: (json['quantity'] as num?)?.toInt() ?? 0,
        unitCostCents: (json['unitCostCents'] as num?)?.toInt() ?? 0,
      );
}

/// A delivery of stock: what came in, when, and what it cost with shipping.
class StockReceipt {
  const StockReceipt({
    required this.id,
    required this.receivedAt,
    required this.lines,
    this.shippingCents = 0,
    this.note = '',
    this.trackingNumber = '',
  });

  final String trackingNumber;
  final String id;
  final DateTime receivedAt;
  final List<StockReceiptLine> lines;
  final int shippingCents;
  final String note;

  int get itemsCents => lines.fold(0, (sum, line) => sum + line.totalCents);

  /// Everything spent on this delivery, shipping included.
  int get totalCents => itemsCents + shippingCents;

  Map<String, Object?> toJson() => {
        'id': id,
        'receivedAt': receivedAt.toIso8601String(),
        'shippingCents': shippingCents,
        'note': note,
        'trackingNumber': trackingNumber,
        'lines': [for (final line in lines) line.toJson()],
      };

  static StockReceipt fromJson(Map<String, Object?> json) => StockReceipt(
        id: json['id'] as String,
        receivedAt: DateTime.parse(json['receivedAt'] as String),
        shippingCents: (json['shippingCents'] as num?)?.toInt() ?? 0,
        note: json['note'] as String? ?? '',
        trackingNumber: json['trackingNumber'] as String? ?? '',
        lines: [
          for (final line in json['lines'] as List<dynamic>? ?? const [])
            StockReceiptLine.fromJson((line as Map).cast<String, Object?>()),
        ],
      );
}

const _receiptsKey = 'stock_receipts';

List<StockReceipt> decodeStockReceipts(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final receipts = [
      for (final item in jsonDecode(raw) as List<dynamic>)
        StockReceipt.fromJson((item as Map).cast<String, Object?>()),
    ];
    receipts.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    return receipts;
  } catch (_) {
    return const [];
  }
}

extension StockReceiptQueries on AppDatabase {
  Stream<List<StockReceipt>> watchStockReceipts() =>
      (select(settings)..where((row) => row.key.equals(_receiptsKey)))
          .watchSingleOrNull()
          .map((row) => decodeStockReceipts(row?.value));

  Future<List<StockReceipt>> loadStockReceipts() async =>
      decodeStockReceipts(await readSetting(_receiptsKey, '[]'));

  Future<void> saveStockReceipt(StockReceipt receipt) async {
    final all = [...await loadStockReceipts(), receipt];
    await writeSetting(
      _receiptsKey,
      jsonEncode([for (final item in all) item.toJson()]),
    );
  }
}

/// Items and shipping spent on receipts that came in during [period].
({int items, int shipping, int count}) stockSpendBreakdown(
  List<StockReceipt> receipts,
  FinancialPeriod period,
  DateTime now,
) {
  var items = 0;
  var shipping = 0;
  var count = 0;
  for (final receipt in receipts) {
    if (!period.contains(receipt.receivedAt, now)) continue;
    items += receipt.itemsCents;
    shipping += receipt.shippingCents;
    count++;
  }
  return (items: items, shipping: shipping, count: count);
}

/// Total spent on receipts that came in during [period].
int stockSpendCents(
  List<StockReceipt> receipts,
  FinancialPeriod period,
  DateTime now,
) =>
    receipts
        .where((receipt) => period.contains(receipt.receivedAt, now))
        .fold(0, (sum, receipt) => sum + receipt.totalCents);
