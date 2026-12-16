import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/partner_tracking.dart';
import '../../data/shop_scope.dart';
import '../../data/tickets_repository.dart';
import '../payments/card_payment.dart';

String _money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

String _date(DateTime time) =>
    '${time.year}-${time.month.toString().padLeft(2, '0')}-'
    '${time.day.toString().padLeft(2, '0')}';

/// A unit is for sale when it is a closed partner ticket, or a GPRC unit whose
/// client report (Report 3) is done — those go to retail before checkout closes.
bool _readyForRetail(TicketBoardEntry ticket) {
  if (ticket.partnerName.isEmpty) return false;
  if (ticket.status == TicketStatus.closed) return true;
  return ticket.partnerName.trim().toUpperCase() == 'GPRC' &&
      ticket.report3CompletedAt != null;
}

/// Closed partner units that are ready to sell, and the units already sold.
///
/// A partner ticket carries its unit's resale price and what is included (see
/// the partner resale panel on the ticket). Closing that ticket puts the unit
/// here; selling it records a paid quick-sale ticket and keeps the unit in the
/// sold list.
class RetailTab extends StatefulWidget {
  const RetailTab({super.key});

  @override
  State<RetailTab> createState() => _RetailTabState();
}

class _RetailTabState extends State<RetailTab> {
  Map<int, PartnerResale> _resales = const {};
  Map<int, PartnerRetailSale> _sales = const {};
  Map<int, String> _tracking = const {};
  List<PartnerTag> _tags = const [];
  bool _showSold = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final database = AppDatabase.instance;
      final resales = await loadPartnerResales(database);
      final sales = await loadPartnerRetailSales(database);
      final tracking = await loadTrackingNumbers(database);
      final tags = await loadPartnerTags(database);
      if (!mounted) return;
      setState(() {
        _resales = resales;
        _sales = sales;
        _tracking = tracking;
        _tags = tags;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load retail units: $error';
      });
    }
  }

  Future<void> _sell(
    TicketsRepository repository,
    TicketBoardEntry unit,
  ) async {
    final tag = partnerTagForTracking(_tags, _tracking[unit.id]);
    final sold = await showDialog<bool>(
      context: context,
      builder: (_) => _SellUnitDialog(
        repository: repository,
        unit: unit,
        resale: _resales[unit.id] ?? const PartnerResale(),
        tag: tag,
        tracking: _tracking[unit.id],
      ),
    );
    if (sold != true || !mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Sold ${unit.deviceWithVariant}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repository = ShopScope.of(context);
    final theme = Theme.of(context);
    return StreamBuilder<List<TicketBoardEntry>>(
      stream: repository.watchBoard(),
      builder: (context, snapshot) {
        final all = snapshot.data ?? const <TicketBoardEntry>[];
        final partnerUnits = all.where(_readyForRetail).toList();
        final available = partnerUnits
            .where((ticket) => !_sales.containsKey(ticket.id))
            .toList()
          ..sort((a, b) => (a.pickedUpAt ?? a.createdAt)
              .compareTo(b.pickedUpAt ?? b.createdAt));
        final sold = all
            .where((ticket) =>
                ticket.partnerName.isNotEmpty && _sales.containsKey(ticket.id))
            .toList()
          ..sort(
              (a, b) => _sales[b.id]!.soldAt.compareTo(_sales[a.id]!.soldAt));
        final units = _showSold ? sold : available;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Retail',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            key: const Key('retail-refresh'),
                            tooltip: 'Refresh prices and sales',
                            onPressed: _loading ? null : _load,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'GPRC units appear when Report 3 is complete; other '
                        'partner units appear when the ticket is closed.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            key: const Key('retail-show-available'),
                            label: Text('For sale (${available.length})'),
                            selected: !_showSold,
                            onSelected: (_) =>
                                setState(() => _showSold = false),
                          ),
                          ChoiceChip(
                            key: const Key('retail-show-sold'),
                            label: Text('Sold (${sold.length})'),
                            selected: _showSold,
                            onSelected: (_) => setState(() => _showSold = true),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: switch (snapshot) {
                    AsyncSnapshot(hasError: true) => const _Message(
                        icon: Icons.storage_outlined,
                        title: 'Retail could not be loaded',
                        body: 'The local database is unavailable. Restart the '
                            'app; if it keeps happening, check the database '
                            'file.',
                      ),
                    _ when _loading || !snapshot.hasData => const Center(
                        child: CircularProgressIndicator(),
                      ),
                    _ when _error != null => _Message(
                        icon: Icons.error_outline,
                        title: 'Retail could not be loaded',
                        body: _error!,
                      ),
                    _ when units.isEmpty => _Message(
                        icon: _showSold
                            ? Icons.receipt_long_outlined
                            : Icons.storefront_outlined,
                        title: _showSold ? 'No sales yet' : 'Nothing for sale',
                        body: _showSold
                            ? 'Units sold from retail will be listed here.'
                            : 'Complete Report 3 on a GPRC unit, or close '
                                'another partner ticket, and it will appear '
                                'here with its resale price.',
                      ),
                    _ => ListView.separated(
                        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                        itemCount: units.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final unit = units[index];
                          return _showSold
                              ? _SoldUnit(unit: unit, sale: _sales[unit.id]!)
                              : _AvailableUnit(
                                  unit: unit,
                                  resale: _resales[unit.id] ??
                                      const PartnerResale(),
                                  tracking: _tracking[unit.id],
                                  tag: partnerTagForTracking(
                                    _tags,
                                    _tracking[unit.id],
                                  ),
                                  onSell: () => _sell(repository, unit),
                                );
                        },
                      ),
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AvailableUnit extends StatelessWidget {
  const _AvailableUnit({
    required this.unit,
    required this.resale,
    required this.tracking,
    required this.tag,
    required this.onSell,
  });

  final TicketBoardEntry unit;
  final PartnerResale resale;
  final String? tracking;
  final PartnerTag? tag;
  final VoidCallback onSell;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kit = resale.kitItemsFor(tag);
    final fullKit = isFullKit(tag, kit);
    final recommended = tag?.recommendedPriceCents ?? 0;
    final priceCents = resale.priceCents > 0 ? resale.priceCents : recommended;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.inventory_2_outlined),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    unit.deviceWithVariant,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${unit.partnerName} · ${unit.number}'
                    '${tracking == null ? '' : ' · $tracking'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (resale.note.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Includes: ${resale.note}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (tag != null && tag!.kitItems.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Full kit: ${tag!.kitItems.join(', ')}'
                      '${fullKit ? ' · complete' : ' · ${kit.length}/${tag!.kitItems.length} included'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fullKit
                            ? Colors.green.shade800
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    priceCents > 0
                        ? 'Resale ${_money(priceCents)}'
                            '${resale.priceCents == 0 ? ' (recommended)' : ''}'
                        : 'No resale price set',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: Key('retail-sell-${unit.id}'),
              onPressed: onSell,
              icon: const Icon(Icons.sell_outlined, size: 18),
              label: const Text('Sell'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SoldUnit extends StatelessWidget {
  const _SoldUnit({required this.unit, required this.sale});

  final TicketBoardEntry unit;
  final PartnerRetailSale sale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                Icons.check_circle_outline,
                color: Colors.green.shade700,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    unit.deviceWithVariant,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${unit.partnerName} · ${unit.number}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${sale.buyerName.isEmpty ? 'Retail sale' : sale.buyerName}'
                    ' · ${_date(sale.soldAt)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _money(sale.priceCents),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              body,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _SellUnitDialog extends StatefulWidget {
  const _SellUnitDialog({
    required this.repository,
    required this.unit,
    required this.resale,
    this.tag,
    this.tracking,
  });

  final TicketsRepository repository;
  final TicketBoardEntry unit;
  final PartnerResale resale;
  final PartnerTag? tag;
  final String? tracking;

  @override
  State<_SellUnitDialog> createState() => _SellUnitDialogState();
}

class _SellUnitDialogState extends State<_SellUnitDialog> {
  late final List<String> _kit = [...widget.resale.kitItemsFor(widget.tag)];
  late final TextEditingController _price = TextEditingController(
    text: widget.resale.priceCents > 0
        ? (widget.resale.priceCents / 100).toStringAsFixed(2)
        : (widget.tag?.recommendedPriceCents ?? 0) > 0 &&
                isFullKit(widget.tag, _kit)
            ? (widget.tag!.recommendedPriceCents / 100).toStringAsFixed(2)
            : '',
  );
  final _buyer = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  bool _saving = false;
  String? _error;

  static String _money(int cents) =>
      '${cents < 0 ? '-' : ''}\$${(cents.abs() / 100).toStringAsFixed(2)}';

  bool get _fullKit => isFullKit(widget.tag, _kit);

  int get _recommended => widget.tag?.recommendedPriceCents ?? 0;

  @override
  void dispose() {
    _price.dispose();
    _buyer.dispose();
    super.dispose();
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
      if (included &&
          _recommended > 0 &&
          _price.text.trim().isEmpty &&
          _fullKit) {
        _price.text = (_recommended / 100).toStringAsFixed(2);
      }
    });
  }

  Future<void> _complete() async {
    final amount = double.tryParse(
      _price.text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    if (amount == null || !amount.isFinite || amount < 0) {
      setState(() => _error = 'Enter a valid sale price.');
      return;
    }
    final priceCents = (amount * 100).round();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final processor = await widget.repository.paymentProcessor();
      if (!mounted) return;
      final saleTicketId = await widget.repository.createQuickSale(
        authorizePayment: (due) => authorizeCardPayment(
          context,
          processor: processor,
          method: _method,
          amountCents: due,
          reference: 'Retail ${widget.unit.number}',
        ),
        customerName: _buyer.text,
        parts: const [],
        customLines: [
          (
            description: '${widget.unit.deviceWithVariant} (retail unit)',
            quantity: 1,
            unitPriceCents: priceCents,
          ),
        ],
        method: _method,
      );
      final tracksKit = widget.tag?.kitItems.isNotEmpty ?? false;
      await savePartnerResale(
        AppDatabase.instance,
        widget.unit.id,
        PartnerResale(
          priceCents: priceCents,
          note: widget.resale.note,
          kitItems: tracksKit ? List.of(_kit) : widget.resale.kitItems,
        ),
      );
      await savePartnerRetailSale(
        AppDatabase.instance,
        widget.unit.id,
        PartnerRetailSale(
          priceCents: priceCents,
          soldAt: DateTime.now(),
          saleTicketId: saleTicketId,
          buyerName: _buyer.text.trim(),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on PaymentCancelledException {
      if (mounted) setState(() => _saving = false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not complete the sale: $error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Sell ${widget.unit.deviceWithVariant}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${widget.unit.partnerName} · ${widget.unit.number}'),
              if (widget.tracking != null) ...[
                const SizedBox(height: 2),
                Text(
                  widget.tracking!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (widget.resale.note.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Includes: ${widget.resale.note}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_recommended > 0) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Recommended ${_money(_recommended)}'
                        '${widget.tag == null ? '' : ' for a full ${widget.tag!.code} kit'}',
                        key: const Key('retail-recommended'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (_price.text.trim() !=
                        (_recommended / 100).toStringAsFixed(2))
                      TextButton(
                        key: const Key('retail-use-recommended'),
                        onPressed: () => setState(() {
                          _price.text = (_recommended / 100).toStringAsFixed(2);
                        }),
                        child: const Text('Use recommended'),
                      ),
                  ],
                ),
              ],
              if (widget.tag != null && widget.tag!.kitItems.isNotEmpty) ...[
                const SizedBox(height: 8),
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
                      key: const Key('retail-full-kit-status'),
                      label: Text(
                        _fullKit
                            ? 'Full kit'
                            : '${_kit.length}/${widget.tag!.kitItems.length}'
                                ' included',
                      ),
                      backgroundColor: _fullKit
                          ? Colors.green.withValues(alpha: 0.15)
                          : null,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                for (final item in widget.tag!.kitItems)
                  CheckboxListTile(
                    key: Key('retail-kit-$item'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(item),
                    value:
                        _kit.any((k) => k.toLowerCase() == item.toLowerCase()),
                    onChanged: _saving
                        ? null
                        : (value) => _toggleKit(item, value ?? false),
                  ),
              ],
              const SizedBox(height: 16),
              TextField(
                key: const Key('retail-sale-price'),
                controller: _price,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'What price?',
                  helperText: _recommended > 0
                      ? 'Recommended ${_money(_recommended)}'
                      : null,
                  prefixText: '\$ ',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('retail-sale-buyer'),
                controller: _buyer,
                decoration: const InputDecoration(
                  labelText: 'Buyer (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<PaymentMethod>(
                key: const Key('retail-sale-method'),
                initialValue: _method,
                decoration: const InputDecoration(
                  labelText: 'Payment method',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: PaymentMethod.cash,
                    child: Text('Cash'),
                  ),
                  DropdownMenuItem(
                    value: PaymentMethod.card,
                    child: Text('Card'),
                  ),
                  DropdownMenuItem(
                    value: PaymentMethod.other,
                    child: Text('Other'),
                  ),
                  DropdownMenuItem(
                    value: PaymentMethod.eTransfer,
                    child: Text('E-transfer'),
                  ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _method = value ?? _method),
              ),
              const SizedBox(height: 8),
              Text(
                'Tax is added at payment.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('retail-complete-sale'),
          onPressed: _saving ? null : _complete,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Complete sale'),
        ),
      ],
    );
  }
}
