import 'package:flutter_test/flutter_test.dart';
import 'package:vola_fix/data/database.dart';
import 'package:vola_fix/data/financials.dart';
import 'package:vola_fix/data/partner_totals.dart';
import 'package:vola_fix/shell/app_access.dart';

FinancialTicket _job(String partner, int revenue, int cost, DateTime at) =>
    FinancialTicket(
      ticketId: at.millisecondsSinceEpoch,
      number: 'T',
      customerName: 'c',
      device: 'd',
      closedAt: at,
      openedAt: at,
      revenueCents: revenue,
      costCents: cost,
      partsRevenueCents: 3000,
      partnerName: partner,
      status: TicketStatus.inRepair,
    );

void main() {
  test('totals group by partner and period', () {
    final now = DateTime(2026, 5, 15);
    final totals = partnerTotals(
      [
        _job('A', 10000, 4000, DateTime(2026, 5, 2)),
        _job('A', 5000, 1000, DateTime(2026, 5, 3)),
        _job('B', 8000, 2000, DateTime(2026, 1, 3)),
      ],
      FinancialPeriod.thisMonth,
      now,
      partners: const ['A', 'B'],
    );
    expect(totals.length, 2);
    expect(totals[0].jobs, 2);
    expect(totals[0].costCents, 5000);
    expect(totals[0].billedCents, 15000);
    expect(totals[0].profitCents, 10000);
    expect(totals[0].labourCents, 15000 - 6000);
    expect(totals[1].jobs, 0);
  });

  test('partner logins only open the Partners tab', () {
    const partner = AppAccess(AppAccess.partnerJob);
    expect(partner.canOpen('Partners'), isTrue);
    expect(partner.canOpen('Tickets'), isFalse);
    expect(const AppAccess('Tech 1').canOpen('Partners'), isFalse);
    expect(const AppAccess.admin().canOpen('Partners'), isTrue);
  });
}
