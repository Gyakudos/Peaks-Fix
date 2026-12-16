import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../../data/database.dart';
import '../../data/print_documents.dart';
import '../../data/shop_scope.dart';
import '../../data/financials.dart';
import '../../data/partner_totals.dart';
import '../../data/partner_tracking.dart';
import '../../data/partners.dart';
import '../../shell/app_access.dart';
import '../tickets/ticket_detail_page.dart';
import '../tickets/ticket_widgets.dart';
import '../tickets/tickets_page.dart';
import 'partners_page.dart';

/// The Partners tab: what each partner's jobs cost at parts cost, the labour
/// and total billed, and the profit, by period. A signed-in partner sees only
/// their own jobs.
class PartnerTrackingPage extends StatefulWidget {
  const PartnerTrackingPage({super.key, this.database});

  final AppDatabase? database;

  @override
  State<PartnerTrackingPage> createState() => _PartnerTrackingPageState();
}

class _PartnerTrackingPageState extends State<PartnerTrackingPage> {
  late final AppDatabase _database = widget.database ?? AppDatabase.instance;
  late final Stream<List<FinancialTicket>> _jobs = _database.watchPartnerJobs();
  FinancialPeriod _period = FinancialPeriod.thisMonth;
  List<Partner> _partners = const [];
  List<PartnerTag> _tags = const [];
  Map<int, String> _numbers = const {};

  Future<void> _loadTracking() async {
    final tags = await loadPartnerTags(_database);
    final numbers = await loadTrackingNumbers(_database);
    if (mounted) {
      setState(() {
        _tags = tags;
        _numbers = numbers;
      });
    }
  }

  Future<void> _manageTags() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _TagsDialog(database: _database),
    );
    await _loadTracking();
  }

  Future<void> _assign(int ticketId) async {
    if (_tags.isEmpty) {
      await _manageTags();
      if (_tags.isEmpty) return;
    }
    if (!mounted) return;
    final tag = await showDialog<PartnerTag>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Tracking tag'),
        children: [
          for (final tag in _tags)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, tag),
              child: Text('${tag.code} · ${tag.label}'),
            ),
        ],
      ),
    );
    if (tag == null) return;
    await assignTrackingNumber(_database, ticketId: ticketId, code: tag.code);
    await _loadTracking();
  }

  @override
  void initState() {
    super.initState();
    _loadTracking();
    loadPartners(_database).then((partners) {
      if (mounted) setState(() => _partners = partners);
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = AppSessionScope.maybeOf(context)?.user;
    final ownName = user?.job == AppAccess.partnerJob ? user!.name : null;
    final appBar = AppBar(
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.business_center),
          const SizedBox(width: 8),
          Text(ownName ?? 'Partners'),
        ],
      ),
      actions: [
        if (ownName == null)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: OutlinedButton.icon(
              key: const Key('partners-tags'),
              onPressed: _manageTags,
              icon: const Icon(Icons.sell_outlined),
              label: const Text('Tracking tags'),
            ),
          ),
        if (ownName == null)
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: OutlinedButton.icon(
              key: const Key('partners-manage'),
              onPressed: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const PartnersPage()),
                );
                final partners = await loadPartners(_database);
                if (mounted) setState(() => _partners = partners);
              },
              icon: const Icon(Icons.manage_accounts_outlined),
              label: const Text('Manage partners'),
            ),
          ),
      ],
    );
    final tracking = StreamBuilder<List<FinancialTicket>>(
      stream: _jobs,
      builder: (context, snapshot) {
        final all = snapshot.data ?? const <FinancialTicket>[];
        final now = DateTime.now();
        final jobs = [
          for (final job in all)
            if ((ownName == null || job.partnerName == ownName) &&
                _period.contains(job.openedAt ?? job.closedAt, now))
              job,
        ];
        final totals = partnerTotals(
          all,
          _period,
          now,
          partners: ownName != null
              ? [ownName]
              : [for (final partner in _partners) partner.name],
        ).where((t) => ownName == null || t.partner == ownName).toList();
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final option in FinancialPeriod.values)
                      ChoiceChip(
                        key: Key('partner-period-${option.name}'),
                        label: Text(option.label),
                        selected: option == _period,
                        onSelected: (_) => setState(() => _period = option),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (totals.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No partners yet.'),
                  ),
                for (final total in totals) _TotalsCard(totals: total),
                const SizedBox(height: 12),
                Text('Jobs', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (jobs.isEmpty) const Text('No partner jobs in this period.'),
                for (final job in jobs)
                  Card(
                    child: ListTile(
                      key: Key('partner-job-${job.ticketId}'),
                      onTap: ownName != null
                          ? () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => PartnerReportsPage(
                                    ticketId: job.ticketId,
                                    title: _numbers[job.ticketId] ?? job.number,
                                  ),
                                ),
                              )
                          : () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => TicketDetailPage(
                                    ticketId: job.ticketId,
                                  ),
                                ),
                              ),
                      title: Text(
                        '${_numbers[job.ticketId] ?? job.number} · '
                        '${job.partnerName} · ${job.device}',
                      ),
                      subtitle: Text(
                        '${job.status.label} · '
                        '${shortDate(job.openedAt ?? job.closedAt)} · '
                        'parts at cost ${_money(job.costCents)} · '
                        'labour ${_money(job.servicesRevenueCents)}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ownName == null &&
                              !_numbers.containsKey(job.ticketId))
                            IconButton(
                              key: Key('partner-assign-${job.ticketId}'),
                              tooltip: 'Assign tracking number',
                              icon: const Icon(Icons.sell_outlined),
                              onPressed: () => _assign(job.ticketId),
                            ),
                          Text(
                            'Billed ${_money(job.revenueCents)}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (ownName != null) return Scaffold(appBar: appBar, body: tracking);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: appBar.title,
          actions: appBar.actions,
          bottom: const TabBar(
            tabs: [
              Tab(key: Key('partner-tab-tickets'), text: 'Partner Tickets'),
              Tab(key: Key('partner-tab-tracking'), text: 'Tracking'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            const TicketsPage(partnerOnly: true),
            tracking,
          ],
        ),
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.totals});

  final PartnerTotals totals;

  @override
  Widget build(BuildContext context) {
    Widget cell(String label, String value) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.labelMedium),
              Text(value, style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
        );
    return Card(
      key: Key('partner-totals-${totals.partner}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              totals.partner,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                cell('Jobs', '${totals.jobs}'),
                cell('Parts at cost', _money(totals.costCents)),
                cell('Labour', _money(totals.labourCents)),
                cell('Billed', _money(totals.billedCents)),
                cell('Profit', _money(totals.profitCents)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _money(int cents) {
  final sign = cents < 0 ? '-' : '';
  return '$sign\$${(cents.abs() / 100).toStringAsFixed(2)}';
}

/// Read-only view of a job's reports, for a signed-in partner.
class PartnerReportsPage extends StatefulWidget {
  const PartnerReportsPage({
    super.key,
    required this.ticketId,
    required this.title,
  });

  final int ticketId;
  final String title;

  @override
  State<PartnerReportsPage> createState() => _PartnerReportsPageState();
}

class _PartnerReportsPageState extends State<PartnerReportsPage> {
  static const _kinds = [
    PrintKind.report1,
    PrintKind.report2,
    PrintKind.report3,
  ];
  PrintKind _kind = PrintKind.report3;

  Future<Uint8List> _build() async {
    final data = await loadTicketPrintData(
      ShopScope.of(context),
      AppDatabase.instance,
      widget.ticketId,
    );
    if (data == null) throw StateError('This job no longer exists.');
    return buildTicketPdf(data, _kind);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<PrintKind>(
              segments: [
                for (final kind in _kinds)
                  ButtonSegment(value: kind, label: Text(kind.label)),
              ],
              selected: {_kind},
              onSelectionChanged: (v) => setState(() => _kind = v.first),
            ),
          ),
          Expanded(
            child: PdfPreview(
              key: ValueKey(_kind),
              build: (_) => _build(),
              canChangePageFormat: false,
              canChangeOrientation: false,
              canDebug: false,
              pdfFileName: '${widget.title}-${_kind.name}.pdf',
            ),
          ),
        ],
      ),
    );
  }
}

class _TagsDialog extends StatefulWidget {
  const _TagsDialog({required this.database});

  final AppDatabase database;

  @override
  State<_TagsDialog> createState() => _TagsDialogState();
}

class _TagsDialogState extends State<_TagsDialog> {
  List<PartnerTag> _tags = const [];
  bool _loading = true;

  static String _money(int cents) =>
      '${cents < 0 ? '-' : ''}\$${(cents.abs() / 100).toStringAsFixed(2)}';

  @override
  void initState() {
    super.initState();
    loadPartnerTags(widget.database).then((tags) {
      if (mounted) {
        setState(() {
          _tags = tags;
          _loading = false;
        });
      }
    });
  }

  Future<void> _edit([PartnerTag? existing]) async {
    final tag = await showDialog<PartnerTag>(
      context: context,
      builder: (_) => _TagEditorDialog(existing: existing),
    );
    if (tag == null) return;
    final next = [
      for (final t in _tags)
        if (t.code != tag.code) t,
      tag,
    ]..sort((a, b) => a.code.compareTo(b.code));
    await savePartnerTags(widget.database, next);
    if (mounted) setState(() => _tags = next);
  }

  Future<void> _remove(PartnerTag tag) async {
    final next = [
      for (final t in _tags)
        if (t.code != tag.code) t,
    ];
    await savePartnerTags(widget.database, next);
    if (mounted) setState(() => _tags = next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Tracking tags'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'A tag names a console line. Tag OGX (Original Xbox) numbers '
              'jobs PFOGX-000001, PFOGX-000002 and so on. Add a recommended '
              'price and what a full kit includes for resale.',
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final tag in _tags)
                      ListTile(
                        key: Key('tag-row-${tag.code}'),
                        dense: true,
                        onTap: () => _edit(tag),
                        title: Text('PF${tag.code}-000000'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tag.label),
                            if (tag.recommendedPriceCents > 0 ||
                                tag.kitItems.isNotEmpty)
                              Text(
                                [
                                  if (tag.recommendedPriceCents > 0)
                                    'Recommended '
                                        '${_money(tag.recommendedPriceCents)}',
                                  if (tag.kitItems.isNotEmpty)
                                    'Full kit: ${tag.kitItems.join(', ')}',
                                ].join(' · '),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Edit tag',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _edit(tag),
                            ),
                            IconButton(
                              tooltip: 'Remove tag',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _remove(tag),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const Key('tag-add'),
              onPressed: () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add tag'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// Creates or edits one tracking tag, including its resale defaults.
class _TagEditorDialog extends StatefulWidget {
  const _TagEditorDialog({this.existing});

  final PartnerTag? existing;

  @override
  State<_TagEditorDialog> createState() => _TagEditorDialogState();
}

class _TagEditorDialogState extends State<_TagEditorDialog> {
  late final _code = TextEditingController(text: widget.existing?.code ?? '');
  late final _label = TextEditingController(text: widget.existing?.label ?? '');
  late final _price = TextEditingController(
    text: (widget.existing?.recommendedPriceCents ?? 0) == 0
        ? ''
        : ((widget.existing!.recommendedPriceCents) / 100).toStringAsFixed(2),
  );
  final _kit = TextEditingController();
  late final List<String> _kitItems = [...?widget.existing?.kitItems];
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _label.dispose();
    _price.dispose();
    _kit.dispose();
    super.dispose();
  }

  void _addKitItem() {
    final parts = _kit.text
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    if (parts.isEmpty) return;
    setState(() {
      for (final item in parts) {
        if (_kitItems.any((k) => k.toLowerCase() == item.toLowerCase())) {
          continue;
        }
        _kitItems.add(item);
      }
      _kit.clear();
    });
  }

  void _save() {
    final code = cleanTagCode(_code.text);
    final label = _label.text.trim();
    if (code.isEmpty || label.isEmpty) {
      setState(() => _error = 'Enter a tag code and a console name.');
      return;
    }
    final amount = double.tryParse(
      _price.text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    Navigator.pop(
      context,
      PartnerTag(
        code: code,
        label: label,
        recommendedPriceCents: ((amount ?? 0) * 100).round(),
        kitItems: List.unmodifiable(_kitItems),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        widget.existing == null ? 'New tracking tag' : 'Edit tracking tag',
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: TextField(
                      key: const Key('tag-code'),
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(labelText: 'Tag'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('tag-label'),
                      controller: _label,
                      decoration: const InputDecoration(
                        labelText: 'Console (e.g. Nintendo DS Lite)',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('tag-price'),
                controller: _price,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Recommended price',
                  prefixText: '\$ ',
                  helperText: 'Used to fill the sale price for a full kit.',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Full kit',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'List everything a complete unit must include. A unit only '
                'qualifies as a full kit when all of these are present. Add '
                'one at a time, or separate several with commas.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              if (_kitItems.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < _kitItems.length; i++)
                      InputChip(
                        key: Key('tag-kit-item-$i'),
                        label: Text(_kitItems[i]),
                        onDeleted: () => setState(() => _kitItems.removeAt(i)),
                      ),
                  ],
                ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('tag-kit'),
                      controller: _kit,
                      decoration: const InputDecoration(
                        labelText: 'Kit item (e.g. Charger)',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _addKitItem(),
                    ),
                  ),
                  IconButton(
                    key: const Key('tag-kit-add'),
                    tooltip: 'Add kit item',
                    icon: const Icon(Icons.add),
                    onPressed: _addKitItem,
                  ),
                ],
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
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tag-save'),
          onPressed: _save,
          child: const Text('Save tag'),
        ),
      ],
    );
  }
}
