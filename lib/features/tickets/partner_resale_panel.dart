import 'dart:async';

import 'package:flutter/foundation.dart';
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
  StreamSubscription<PartnerResale>? _resaleSubscription;
  PartnerResale _resale = const PartnerResale();
  PartnerTag? _tag;
  bool _resaleLoaded = false;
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
    _loadTag();
    _resaleSubscription =
        watchPartnerResale(AppDatabase.instance, widget.ticketId).listen(
      (resale) {
        if (!mounted) return;
        setState(() {
          _resale = resale;
          _resaleLoaded = true;
        });
      },
    );
  }

  Future<void> _loadTag() async {
    try {
      final tags = await loadPartnerTags(AppDatabase.instance);
      final numbers = await loadTrackingNumbers(AppDatabase.instance);
      final tag = partnerTagForTracking(tags, numbers[widget.ticketId]);
      if (mounted) setState(() => _tag = tag);
    } catch (_) {
      // No tag information is fine; the panel still shows the saved price.
    }
  }

  @override
  void dispose() {
    _resaleSubscription?.cancel();
    super.dispose();
  }

  static String _money(int cents) =>
      '${cents < 0 ? '-' : ''}\$${(cents.abs() / 100).toStringAsFixed(2)}';

  int get _priceCents => _resale.priceCents > 0
      ? _resale.priceCents
      : _tag?.recommendedPriceCents ?? 0;

  bool get _showsRecommended =>
      _resale.priceCents == 0 && (_tag?.recommendedPriceCents ?? 0) > 0;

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
                if (_resaleLoaded) ...[
                  Row(
                    children: [
                      const Expanded(child: Text('Resale price')),
                      Text(
                        _showsRecommended
                            ? '${_money(_priceCents)} (recommended)'
                            : _priceCents == 0
                                ? 'Not set'
                                : _money(_priceCents),
                        key: const Key('partner-resale-summary'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  if (_resale.note.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('Includes: ${_resale.note}'),
                  ],
                  if (_tag != null && _tag!.kitItems.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Full kit: ${_tag!.kitItems.join(', ')} · '
                      '${isFullKit(_tag, _resale.kitItemsFor(_tag)) ? 'complete' : '${_resale.kitItemsFor(_tag).length}/${_tag!.kitItems.length} included'}',
                      key: const Key('partner-resale-kit'),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    'Set the resale price and kit in Report 3.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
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

/// Where the price of a partner unit is set: in Report 3, just before the
/// client report is completed. The partner panel above shows the result.
class PartnerResalePricePanel extends StatefulWidget {
  const PartnerResalePricePanel({super.key, required this.ticketId});

  final int ticketId;

  @override
  State<PartnerResalePricePanel> createState() =>
      _PartnerResalePricePanelState();
}

class _PartnerResalePricePanelState extends State<PartnerResalePricePanel> {
  final _price = TextEditingController();
  final _note = TextEditingController();
  Timer? _debounce;
  bool _loaded = false;
  int _savedPrice = 0;
  String _savedNote = '';
  List<String>? _savedKit;
  PartnerTag? _tag;
  List<String> _kit = [];
  String? _error;

  static String _plain(int cents) => (cents / 100).toStringAsFixed(2);
  static String _money(int cents) =>
      '${cents < 0 ? '-' : ''}\$${(cents.abs() / 100).toStringAsFixed(2)}';

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    PartnerTag? tag;
    var resale = const PartnerResale();
    try {
      final database = AppDatabase.instance;
      final tags = await loadPartnerTags(database);
      final numbers = await loadTrackingNumbers(database);
      tag = partnerTagForTracking(tags, numbers[widget.ticketId]);
      resale = await loadPartnerResale(database, widget.ticketId);
    } catch (_) {
      // The panel still works for a manual price without tag metadata.
    }
    if (!mounted) return;
    final kit = resale.kitItemsFor(tag);
    final recommended = tag?.recommendedPriceCents ?? 0;
    setState(() {
      _tag = tag;
      _kit = [...kit];
      _savedPrice = resale.priceCents;
      _savedNote = resale.note;
      _savedKit = resale.kitItems == null ? null : [...resale.kitItems!];
      _price.text = resale.priceCents > 0
          ? _plain(resale.priceCents)
          : recommended > 0 && isFullKit(tag, kit)
              ? _plain(recommended)
              : '';
      _note.text = resale.note;
      _loaded = true;
    });
  }

  bool get _tracksKit {
    final tag = _tag;
    return tag != null && tag.kitItems.isNotEmpty;
  }

  List<String> get _effectiveSavedKit =>
      _savedKit ?? (_tracksKit ? _tag!.kitItems : const <String>[]);

  @override
  void dispose() {
    _debounce?.cancel();
    _savePending();
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Persists a typed-but-not-yet-debounced change when the report closes.
  void _savePending() {
    if (!_loaded) return;
    final amount = double.tryParse(
      _price.text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    final priceCents = ((amount ?? 0) * 100).round();
    final note = _note.text.trim();
    final kitChanged = _tracksKit && !listEquals(_kit, _effectiveSavedKit);
    if (priceCents == _savedPrice && note == _savedNote && !kitChanged) return;
    unawaited(
      savePartnerResale(
        AppDatabase.instance,
        widget.ticketId,
        PartnerResale(
          priceCents: priceCents,
          note: note,
          kitItems: _tracksKit ? List.of(_kit) : null,
        ),
      ),
    );
  }

  void _queueSave() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _save);
  }

  Future<void> _save() async {
    _debounce?.cancel();
    if (!_loaded) return;
    final amount = double.tryParse(
      _price.text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    final priceCents = ((amount ?? 0) * 100).round();
    final note = _note.text.trim();
    final kitChanged = _tracksKit && !listEquals(_kit, _effectiveSavedKit);
    if (priceCents == _savedPrice && note == _savedNote && !kitChanged) return;
    setState(() => _error = null);
    try {
      await savePartnerResale(
        AppDatabase.instance,
        widget.ticketId,
        PartnerResale(
          priceCents: priceCents,
          note: note,
          kitItems: _tracksKit ? List.of(_kit) : null,
        ),
      );
      if (!mounted) return;
      setState(() {
        _savedPrice = priceCents;
        _savedNote = note;
        _savedKit = _tracksKit ? List.of(_kit) : null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = 'Not saved: $error');
    }
  }

  void _toggleKit(String item, bool included) {
    setState(() {
      if (included) {
        if (!_kit.any((k) => k.toLowerCase() == item.toLowerCase())) {
          _kit.add(item);
        }
      } else {
        _kit.removeWhere((k) => k.toLowerCase() == item.toLowerCase());
      }
    });
    final recommended = _tag?.recommendedPriceCents ?? 0;
    if (included &&
        recommended > 0 &&
        _price.text.trim().isEmpty &&
        isFullKit(_tag, _kit)) {
      _price.text = _plain(recommended);
    }
    _queueSave();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tag = _tag;
    final recommended = tag?.recommendedPriceCents ?? 0;
    final fullKit = isFullKit(tag, _kit);
    return Card(
      key: const Key('partner-resale-price-panel'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.sell_outlined),
                const SizedBox(width: 8),
                Text(
                  'Partner resale price',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (tag != null) ...[
                  const SizedBox(width: 8),
                  Chip(
                    key: const Key('partner-resale-tag'),
                    label: Text(tag.code),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Set the price this unit will sell for. It appears in '
              'Invoicing → Retail once the ticket is closed.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (_loaded) ...[
              if (tag != null && recommended > 0) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Recommended ${_money(recommended)}'
                        '${fullKit ? ' for a full ${tag.code} kit' : ''}',
                        key: const Key('partner-resale-recommended'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (_price.text.trim() != _plain(recommended))
                      TextButton(
                        key: const Key('partner-use-recommended'),
                        onPressed: () {
                          _price.text = _plain(recommended);
                          _queueSave();
                        },
                        child: const Text('Use recommended'),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const Key('partner-resale-price'),
                controller: _price,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'What price?',
                  prefixText: '\$ ',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => _queueSave(),
                onSubmitted: (_) => _save(),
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
                onChanged: (_) => _queueSave(),
                onSubmitted: (_) => _save(),
              ),
              if (tag != null && tag.kitItems.isNotEmpty) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Full kit',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Chip(
                      key: const Key('partner-full-kit-status'),
                      label: Text(
                        fullKit
                            ? 'Full kit'
                            : '${_kit.length}/${tag.kitItems.length} included',
                      ),
                      backgroundColor:
                          fullKit ? Colors.green.withValues(alpha: 0.15) : null,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                Text(
                  'A full ${tag.code} kit is ${tag.label} with '
                  '${tag.kitItems.join(', ')}.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                for (final item in tag.kitItems)
                  CheckboxListTile(
                    key: Key('partner-kit-$item'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(item),
                    value:
                        _kit.any((k) => k.toLowerCase() == item.toLowerCase()),
                    onChanged: (value) => _toggleKit(item, value ?? false),
                  ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ],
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
