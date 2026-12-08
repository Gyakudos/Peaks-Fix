import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/partner_tracking.dart';
import '../../data/shop_scope.dart';
import '../../data/tickets_repository.dart';
import 'required_parts_dialog.dart';

/// Partner units are bought and resold: the parts used and what the unit
/// should retail for, in place of payments and due dates.
class PartnerResalePanel extends StatefulWidget {
  const PartnerResalePanel({super.key, required this.ticketId});

  final int ticketId;

  @override
  State<PartnerResalePanel> createState() => _PartnerResalePanelState();
}

class _PartnerResalePanelState extends State<PartnerResalePanel> {
  final _price = TextEditingController();
  final _note = TextEditingController();
  int _priceCents = 0;
  bool _loaded = false;
  List<PartnerMerchLine> _merch = const [];

  Future<void> _addMerch() async {
    final repository = ShopScope.of(context);
    final items = (await repository.watchMerchItems().first)
        .where((i) => i.stock > 0)
        .toList();
    if (!mounted) return;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No merchandise in stock.')),
      );
      return;
    }
    final picked = await showDialog<(InventoryMerchItem, int)>(
      context: context,
      builder: (_) => _PickMerchDialog(items: items),
    );
    if (picked == null) return;
    final (item, qty) = picked;
    await repository.updateMerchItem(
      itemId: item.id,
      name: item.name,
      description: item.description,
      sku: item.sku,
      category: item.category,
      location: item.location,
      stock: item.stock - qty,
      costCents: item.costCents,
      priceCents: item.priceCents,
    );
    final next = [
      ..._merch,
      PartnerMerchLine(
        itemId: item.id,
        name: item.name,
        quantity: qty,
        costCents: item.costCents,
      ),
    ];
    await savePartnerMerch(AppDatabase.instance, widget.ticketId, next);
    if (mounted) setState(() => _merch = next);
  }

  Future<void> _removeMerch(int index) async {
    final repository = ShopScope.of(context);
    final line = _merch[index];
    final items = await repository.watchMerchItems().first;
    final match = items.where((i) => i.id == line.itemId);
    if (match.isNotEmpty) {
      final item = match.first;
      await repository.updateMerchItem(
        itemId: item.id,
        name: item.name,
        description: item.description,
        sku: item.sku,
        category: item.category,
        location: item.location,
        stock: item.stock + line.quantity,
        costCents: item.costCents,
        priceCents: item.priceCents,
      );
    }
    final next = [..._merch]..removeAt(index);
    await savePartnerMerch(AppDatabase.instance, widget.ticketId, next);
    if (mounted) setState(() => _merch = next);
  }

  @override
  void initState() {
    super.initState();
    loadPartnerMerch(AppDatabase.instance, widget.ticketId).then((m) {
      if (mounted) setState(() => _merch = m);
    });
    loadPartnerResale(AppDatabase.instance, widget.ticketId).then((resale) {
      if (!mounted) return;
      setState(() {
        _priceCents = resale.priceCents;
        _price.text = resale.priceCents == 0 ? '' : _plain(resale.priceCents);
        _note.text = resale.note;
        _loaded = true;
      });
    });
  }

  @override
  void dispose() {
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  static String _plain(int cents) => (cents / 100).toStringAsFixed(2);
  static String _money(int cents) =>
      '${cents < 0 ? '-' : ''}\$${(cents.abs() / 100).toStringAsFixed(2)}';

  Future<void> _save() async {
    final amount = double.tryParse(
      _price.text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    setState(() => _priceCents = ((amount ?? 0) * 100).round());
    await savePartnerResale(
      AppDatabase.instance,
      widget.ticketId,
      PartnerResale(priceCents: _priceCents, note: _note.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final repository = ShopScope.of(context);
    return Card(
      key: const Key('partner-resale-panel'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: StreamBuilder<List<RequiredPart>>(
          stream: repository.watchRequiredParts(widget.ticketId),
          builder: (context, snapshot) {
            final parts = snapshot.data ?? const <RequiredPart>[];
            final merchCost = _merch.fold<int>(
              0,
              (sum, m) => sum + m.costCents * m.quantity,
            );
            final partsCost = parts.fold<int>(
                  0,
                  (sum, part) => sum + part.rawCostCents * part.quantity,
                ) +
                merchCost;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Parts & resale estimate',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('partner-add-parts'),
                      onPressed: () => showRequiredPartsDialog(
                        context,
                        repository: repository,
                        ticketId: widget.ticketId,
                      ),
                      icon: const Icon(Icons.add),
                      label: const Text('Parts'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const Key('partner-add-merch'),
                      onPressed: _addMerch,
                      icon: const Icon(Icons.add),
                      label: const Text('Merch'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < _merch.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                              '${_merch[i].quantity} × ${_merch[i].name} (merch, from stock, not charged)'),
                        ),
                        Text(_money(_merch[i].costCents * _merch[i].quantity)),
                        IconButton(
                          tooltip: 'Remove and return to stock',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => _removeMerch(i),
                        ),
                      ],
                    ),
                  ),
                if (parts.isEmpty && _merch.isEmpty)
                  Text(
                    'No parts yet.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final part in parts)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(
                              child: Text('${part.quantity} × ${part.name}')),
                          Text(_money(part.rawCostCents * part.quantity)),
                        ],
                      ),
                    ),
                const Divider(height: 24),
                Row(
                  children: [
                    const Expanded(child: Text('Parts cost')),
                    Text(
                      _money(partsCost),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_loaded) ...[
                  TextField(
                    key: const Key('partner-resale-price'),
                    controller: _price,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Estimated resale price',
                      prefixText: '\$ ',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => _save(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('partner-resale-note'),
                    controller: _note,
                    decoration: const InputDecoration(
                      labelText: 'Included with sale',
                      hintText: 'e.g. charger, case',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => _save(),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Expanded(child: Text('Estimated profit')),
                      Text(
                        _priceCents == 0
                            ? '—'
                            : _money(_priceCents - partsCost),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: _priceCents - partsCost >= 0
                              ? Colors.green.shade800
                              : theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PickMerchDialog extends StatefulWidget {
  const _PickMerchDialog({required this.items});

  final List<InventoryMerchItem> items;

  @override
  State<_PickMerchDialog> createState() => _PickMerchDialogState();
}

class _PickMerchDialogState extends State<_PickMerchDialog> {
  late InventoryMerchItem _item = widget.items.first;
  int _qty = 1;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add merchandise from stock'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<InventoryMerchItem>(
              value: _item,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Merchandise'),
              items: [
                for (final i in widget.items)
                  DropdownMenuItem(
                    value: i,
                    child: Text('${i.name} (${i.stock} in stock)'),
                  ),
              ],
              onChanged: (v) => setState(() {
                _item = v ?? _item;
                _qty = _qty.clamp(1, _item.stock);
              }),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Quantity'),
                IconButton(
                  icon: const Icon(Icons.remove),
                  onPressed: _qty > 1 ? () => setState(() => _qty--) : null,
                ),
                Text('$_qty'),
                IconButton(
                  icon: const Icon(Icons.add),
                  onPressed:
                      _qty < _item.stock ? () => setState(() => _qty++) : null,
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (_item, _qty)),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
