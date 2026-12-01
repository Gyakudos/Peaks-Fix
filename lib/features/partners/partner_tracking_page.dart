import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/financials.dart';
import '../../data/partner_totals.dart';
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

  @override
  void initState() {
    super.initState();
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
                          ? null
                          : () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => TicketDetailPage(
                                    ticketId: job.ticketId,
                                  ),
                                ),
                              ),
                      title: Text(
                        '${job.number} · ${job.partnerName} · '
                        '${job.device}',
                      ),
                      subtitle: Text(
                        '${job.status.label} · '
                        '${shortDate(job.openedAt ?? job.closedAt)} · '
                        'parts at cost ${_money(job.costCents)} · '
                        'labour ${_money(job.servicesRevenueCents)}',
                      ),
                      trailing: Text(
                        'Billed ${_money(job.revenueCents)}',
                        style: Theme.of(context).textTheme.titleSmall,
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
