import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/stock_receipts.dart';
import '../../data/tickets_repository.dart';
import 'add_inventory_part_dialog.dart';
import 'labour_tab.dart';

/// Receives a delivery into inventory: adds the stock, records the day it came
/// in and what it cost (items plus shipping). [onSaveReceipt] stores the
/// receipt record.
Future<bool?> showReceiveStockDialog(
  BuildContext context, {
  required TicketsRepository repository,
  required Future<void> Function(StockReceipt receipt) onSaveReceipt,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => ReceiveStockDialog(
      repository: repository,
      onSaveReceipt: onSaveReceipt,
    ),
  );
}

class _Line {
  int? partId;
  final quantity = TextEditingController(text: '1');
  final cost = TextEditingController();

  void dispose() {
    quantity.dispose();
    cost.dispose();
  }
}

class ReceiveStockDialog extends StatefulWidget {
  const ReceiveStockDialog({
    super.key,
    required this.repository,
    required this.onSaveReceipt,
  });

  final TicketsRepository repository;
  final Future<void> Function(StockReceipt receipt) onSaveReceipt;

  @override
  State<ReceiveStockDialog> createState() => _ReceiveStockDialogState();
}

class _ReceiveStockDialogState extends State<ReceiveStockDialog> {
  late final Stream<List<InventoryPart>> _parts =
      widget.repository.watchInventoryParts().asBroadcastStream();
  final List<_Line> _lines = [_Line()];
  final _shipping = TextEditingController(text: '0.00');
  final _note = TextEditingController();
  final _tracking = TextEditingController();
  DateTime _receivedAt = DateTime.now();
  List<InventoryPart> _known = const [];
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    _shipping.dispose();
    _note.dispose();
    _tracking.dispose();
    super.dispose();
  }

  int? _cents(String text) {
    final value = double.tryParse(
      text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    if (value == null || !value.isFinite || value < 0) return null;
    return (value * 100).round();
  }

  InventoryPart? _part(int? id) {
    for (final part in _known) {
      if (part.id == id) return part;
    }
    return null;
  }

  int get _itemsCents {
    var total = 0;
    for (final line in _lines) {
      final quantity = int.tryParse(line.quantity.text.trim()) ?? 0;
      total += quantity * (_cents(line.cost.text) ?? 0);
    }
    return total;
  }

  Future<void> _pickMany() async {
    final used = {
      for (final l in _lines)
        if (l.partId != null) l.partId!
    };
    final chosen = <int>{};
    final search = TextEditingController();
    final picked = await showDialog<Set<int>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) {
          final terms = search.text.toLowerCase().trim();
          final shown = [
            for (final p in _known)
              if (!used.contains(p.id) &&
                  (terms.isEmpty ||
                      '${p.sku ?? ''} ${p.name} ${p.brand ?? ''}'
                          .toLowerCase()
                          .contains(terms)))
                p,
          ];
          return AlertDialog(
            title: const Text('Add items to this shipment'),
            content: SizedBox(
              width: 520,
              height: 440,
              child: Column(
                children: [
                  TextField(
                    key: const Key('receive-pick-search'),
                    controller: search,
                    onChanged: (_) => setLocal(() {}),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final p in shown)
                          CheckboxListTile(
                            key: Key('receive-pick-${p.id}'),
                            dense: true,
                            value: chosen.contains(p.id),
                            title: Text(p.name),
                            subtitle: Text(
                              [if (p.sku != null) p.sku!, 'On hand ${p.stock}']
                                  .join(' · '),
                            ),
                            onChanged: (v) => setLocal(() {
                              v == true
                                  ? chosen.add(p.id)
                                  : chosen.remove(p.id);
                            }),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('receive-pick-done'),
                onPressed: () => Navigator.of(dialogContext).pop(chosen),
                child: Text('Add ${chosen.length}'),
              ),
            ],
          );
        },
      ),
    );
    search.dispose();
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      // Reuse an untouched blank line first.
      if (_lines.length == 1 &&
          _lines.first.partId == null &&
          _lines.first.cost.text.isEmpty) {
        _lines.removeAt(0).dispose();
      }
      for (final id in picked) {
        final line = _Line()..partId = id;
        final part = _part(id);
        if (part != null) {
          line.cost.text = (part.rawCostCents / 100).toStringAsFixed(2);
        }
        _lines.add(line);
      }
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _receivedAt,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) setState(() => _receivedAt = picked);
  }

  Future<void> _save() async {
    final receiptLines = <StockReceiptLine>[];
    final seen = <int>{};
    for (final line in _lines) {
      final part = _part(line.partId);
      final quantity = int.tryParse(line.quantity.text.trim());
      final cost = _cents(line.cost.text);
      if (part == null || quantity == null || quantity < 1 || cost == null) {
        setState(() => _error = 'Each line needs an item, a quantity of 1 or '
            'more and a unit cost.');
        return;
      }
      if (!seen.add(part.id)) {
        setState(() => _error = '${part.name} is on more than one line.');
        return;
      }
      receiptLines.add(StockReceiptLine(
        partId: part.id,
        name: part.name,
        quantity: quantity,
        unitCostCents: cost,
      ));
    }
    final shipping = _cents(_shipping.text);
    if (shipping == null) {
      setState(() => _error = 'Enter the shipping cost (0 if none).');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      for (final line in receiptLines) {
        final part = _part(line.partId)!;
        // Tubes are bought whole; stock counts uses.
        final added = part.purchaseType == PartPurchaseType.tube
            ? line.quantity * part.bulkQuantity
            : line.quantity;
        await widget.repository.updateInventoryPart(
          partId: part.id,
          name: part.name,
          description: part.description,
          sku: part.sku,
          vendorId: part.vendorId,
          vendorSku: part.vendorSku,
          category: part.category,
          location: part.location,
          stock: part.stock + added,
          rawCostCents: part.purchaseType == PartPurchaseType.single
              ? line.unitCostCents
              : part.rawCostCents,
          retailPriceCents: part.retailPriceCents,
          purchaseType: part.purchaseType,
          bulkQuantity: part.bulkQuantity,
          bulkTotalCents: part.bulkTotalCents,
          minimumStock: part.minimumStock,
          chargeShopSupply: part.chargeShopSupply,
          brand: part.brand,
          jobLevel: part.jobLevel,
        );
      }
      await widget.onSaveReceipt(
        StockReceipt(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          receivedAt: _receivedAt,
          lines: receiptLines,
          shippingCents: shipping,
          note: _note.text.trim(),
          trackingNumber: _tracking.text.trim(),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not receive the stock: $error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shipping = _cents(_shipping.text) ?? 0;
    final date = '${_receivedAt.year}-'
        '${_receivedAt.month.toString().padLeft(2, '0')}-'
        '${_receivedAt.day.toString().padLeft(2, '0')}';
    return AlertDialog(
      title: const Text('Receive Stock'),
      content: SizedBox(
        width: 640,
        child: StreamBuilder<List<InventoryPart>>(
          stream: _parts,
          builder: (context, snapshot) {
            _known = [
              for (final part in snapshot.data ?? const <InventoryPart>[])
                if (!LabourTab.isLabour(part)) part,
            ];
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      OutlinedButton.icon(
                        key: const Key('receive-date'),
                        onPressed: _pickDate,
                        icon: const Icon(Icons.event),
                        label: Text('Received $date'),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.tonalIcon(
                        key: const Key('receive-pick-many'),
                        onPressed: _pickMany,
                        icon: const Icon(Icons.checklist),
                        label: const Text('Add many items'),
                      ),
                      const SizedBox(width: 12),
                      TextButton.icon(
                        key: const Key('receive-new-item'),
                        onPressed: () => showAddInventoryPartDialog(
                          context,
                          repository: widget.repository,
                        ),
                        icon: const Icon(Icons.add),
                        label: const Text('New item'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < _lines.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 5,
                            child: DropdownButtonFormField<int>(
                              key: Key('receive-part-$i'),
                              isExpanded: true,
                              initialValue: _lines[i].partId,
                              decoration: const InputDecoration(
                                labelText: 'Item',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: [
                                for (final part in _known)
                                  DropdownMenuItem(
                                    value: part.id,
                                    child: Text(
                                      [
                                        if (part.sku != null &&
                                            part.sku!.isNotEmpty)
                                          part.sku!,
                                        part.name,
                                      ].join(' · '),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (id) => setState(() {
                                _lines[i].partId = id;
                                final part = _part(id);
                                if (part != null) {
                                  _lines[i].cost.text =
                                      (part.rawCostCents / 100)
                                          .toStringAsFixed(2);
                                }
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              key: Key('receive-qty-$i'),
                              controller: _lines[i].quantity,
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Qty',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 3,
                            child: TextField(
                              key: Key('receive-cost-$i'),
                              controller: _lines[i].cost,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Unit cost',
                                prefixText: '\$',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove line',
                            onPressed: _lines.length == 1
                                ? null
                                : () => setState(() {
                                      _lines.removeAt(i).dispose();
                                    }),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('receive-add-line'),
                      onPressed: () => setState(() => _lines.add(_Line())),
                      icon: const Icon(Icons.add),
                      label: const Text('Add another item'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('receive-shipping'),
                          controller: _shipping,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Shipping cost',
                            prefixText: '\$',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const Key('receive-note'),
                          controller: _note,
                          decoration: const InputDecoration(
                            labelText: 'Supplier / note (optional)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('receive-tracking'),
                    controller: _tracking,
                    decoration: const InputDecoration(
                      labelText: 'Tracking number (optional)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Items ${_money(_itemsCents)} + shipping '
                    '${_money(shipping)} = ${_money(_itemsCents + shipping)}',
                    key: const Key('receive-total'),
                    style: theme.textTheme.titleSmall,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('receive-save'),
          onPressed: _saving ? null : _save,
          child: const Text('Receive'),
        ),
      ],
    );
  }
}

String _money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';
