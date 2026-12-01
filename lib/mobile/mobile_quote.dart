import 'package:flutter/material.dart';

import '../data/ticket_due.dart';
import '../data/tickets_repository.dart';
import 'mobile_new_ticket.dart';
import 'mobile_ticket_page.dart';

String _money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

/// Asks for an optional customer name and opens a quote; returns its ticket id.
Future<int?> startMobileQuote(
  BuildContext context,
  TicketsRepository repository,
) async {
  final controller = TextEditingController();
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('New quote'),
      content: TextField(
        key: const Key('mobile-quote-name'),
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          labelText: 'Customer name (optional)',
          helperText: 'Quotes are removed after $quoteLifetimeDays days '
              'if intake is not done.',
          helperMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('mobile-quote-create'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Open quote'),
        ),
      ],
    ),
  );
  final name = controller.text.trim();
  controller.dispose();
  if (go != true) return null;
  final created = await repository.createQuote(
    customerName: name.isEmpty ? null : name,
  );
  return created.id;
}

/// A quote on the phone: add parts and labour, see the total, start intake
/// (the lines move onto the new ticket) or delete it.
class MobileQuotePage extends StatelessWidget {
  const MobileQuotePage({
    super.key,
    required this.ticketId,
    required this.repository,
  });

  final int ticketId;
  final TicketsRepository repository;

  Future<void> _delete(BuildContext context, TicketBoardEntry quote) async {
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this quote?'),
        content: Text('${quote.number} and its lines will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            key: const Key('mobile-quote-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await repository.deleteTicket(ticketId);
    navigator.pop();
  }

  Future<void> _startIntake(
      BuildContext context, TicketBoardEntry quote) async {
    final navigator = Navigator.of(context);
    final id = await navigator.push<int>(
      MaterialPageRoute<int>(
        builder: (_) => MobileNewTicketPage(
          repository: repository,
          quoteTicketId: ticketId,
          customerName: quote.customerName == quoteCustomerName
              ? null
              : quote.customerName,
        ),
      ),
    );
    if (id != null && context.mounted) navigator.pop(id);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<TicketBoardEntry>>(
      stream: repository.watchBoard(),
      builder: (context, snapshot) {
        final quote = (snapshot.data ?? const <TicketBoardEntry>[])
            .where((t) => t.id == ticketId)
            .firstOrNull;
        return Scaffold(
          appBar: AppBar(title: Text(quote?.number ?? 'Quote')),
          body: quote == null
              ? Center(
                  child: snapshot.hasData
                      ? const Text('This quote no longer exists.')
                      : const CircularProgressIndicator(),
                )
              : _body(context, quote),
        );
      },
    );
  }

  Widget _body(BuildContext context, TicketBoardEntry quote) {
    final theme = Theme.of(context);
    final expires = quoteExpiryDate(quote.createdAt);
    final daysLeft = daysUntilDue(expires);
    final name =
        quote.customerName == quoteCustomerName ? 'Quote' : quote.customerName;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(name, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Removed ${daysLeft <= 0 ? 'today' : 'in $daysLeft days'} '
          'if intake is not done.',
          key: const Key('mobile-quote-expiry'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('mobile-quote-add-parts'),
              onPressed: () => showMobilePartPicker(
                context,
                repository: repository,
                ticketId: ticketId,
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add parts / labour'),
            ),
            FilledButton.tonalIcon(
              key: const Key('mobile-quote-start-intake'),
              onPressed: () => _startIntake(context, quote),
              icon: const Icon(Icons.assignment_add),
              label: const Text('Start intake'),
            ),
            TextButton.icon(
              key: const Key('mobile-quote-delete'),
              onPressed: () => _delete(context, quote),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        StreamBuilder<InvoiceDraft?>(
          stream: repository.watchInvoice(ticketId),
          builder: (context, snapshot) {
            final draft = snapshot.data;
            final lines = draft?.lines ?? const <InvoiceLine>[];
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Quote lines', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    if (lines.isEmpty) const Text('Nothing added yet.'),
                    for (final line in lines)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(line.description),
                        subtitle: Text(
                          '${line.quantity} × ${_money(line.unitPriceCents)}',
                        ),
                        trailing: Text(
                          line.isShopSupply
                              ? 'Included'
                              : _money(line.lineTotalCents),
                        ),
                      ),
                    if (draft != null && lines.isNotEmpty) ...[
                      const Divider(),
                      if (draft.discountCents > 0)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            'Full price ${_money(draft.subtotalCents)}\n'
                            'Discount -${_money(draft.discountCents)} → '
                            'Partner price ${_money(draft.taxableCents)}',
                            textAlign: TextAlign.right,
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          'Total with tax ${_money(draft.totalCents)}',
                          key: const Key('mobile-quote-total'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
