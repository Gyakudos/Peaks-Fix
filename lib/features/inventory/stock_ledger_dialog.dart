import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/stock_receipts.dart';

/// Ledger of every stock delivery, newest first.
Future<void> showStockLedgerDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const StockLedgerDialog(),
  );
}

class StockLedgerDialog extends StatelessWidget {
  const StockLedgerDialog({super.key, this.receipts});

  /// Overrides the database stream (used by tests).
  final Stream<List<StockReceipt>>? receipts;

  static String _money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

  static String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Stock ledger'),
      content: SizedBox(
        width: 680,
        height: 460,
        child: StreamBuilder<List<StockReceipt>>(
          stream: receipts ?? AppDatabase.instance.watchStockReceipts(),
          builder: (context, snapshot) {
            final list = snapshot.data ?? const <StockReceipt>[];
            if (list.isEmpty) {
              return const Center(child: Text('No stock received yet.'));
            }
            return ListView(
              children: [
                for (final r in list)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(_date(r.receivedAt),
                                  style: theme.textTheme.titleSmall),
                              const Spacer(),
                              Text(_money(r.totalCents),
                                  style: theme.textTheme.titleSmall),
                            ],
                          ),
                          if (r.trackingNumber.isNotEmpty)
                            Text('Tracking: ${r.trackingNumber}'),
                          if (r.note.isNotEmpty) Text(r.note),
                          const SizedBox(height: 4),
                          for (final l in r.lines)
                            Text('${l.quantity} × ${l.name} @ '
                                '${_money(l.unitCostCents)}'),
                          Text('Shipping ${_money(r.shippingCents)}',
                              style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
