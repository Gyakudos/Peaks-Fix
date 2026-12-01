import 'financials.dart';

/// What one partner's jobs cost and bill in a period.
class PartnerTotals {
  const PartnerTotals({
    required this.partner,
    required this.jobs,
    required this.costCents,
    required this.labourCents,
    required this.billedCents,
  });

  final String partner;
  final int jobs;

  /// Parts (and supplies) at cost.
  final int costCents;

  /// Services and labour billed.
  final int labourCents;

  /// Total billed after discount, before tax.
  final int billedCents;

  int get profitCents => billedCents - costCents;
}

/// Groups partner [jobs] opened inside [period], one entry per partner.
/// [partners] are listed even when they have no jobs.
List<PartnerTotals> partnerTotals(
  List<FinancialTicket> jobs,
  FinancialPeriod period,
  DateTime now, {
  Iterable<String> partners = const [],
}) {
  final byName = <String, List<FinancialTicket>>{
    for (final name in partners) name: [],
  };
  for (final job in jobs) {
    if (job.partnerName.isEmpty) continue;
    if (!period.contains(job.openedAt ?? job.closedAt, now)) continue;
    byName.putIfAbsent(job.partnerName, () => []).add(job);
  }
  return [
    for (final entry in byName.entries)
      PartnerTotals(
        partner: entry.key,
        jobs: entry.value.length,
        costCents: entry.value.fold(0, (sum, job) => sum + job.costCents),
        labourCents:
            entry.value.fold(0, (sum, job) => sum + job.servicesRevenueCents),
        billedCents: entry.value.fold(0, (sum, job) => sum + job.revenueCents),
      ),
  ]..sort((a, b) => a.partner.toLowerCase().compareTo(b.partner.toLowerCase()));
}
