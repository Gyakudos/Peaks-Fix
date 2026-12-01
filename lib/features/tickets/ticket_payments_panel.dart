import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/database.dart';
import '../../data/tickets_repository.dart';
import '../payments/card_payment.dart';

/// Money received on a ticket so far, with a way to add to it as the customer
/// pays more. Shown in every report so the invoice reflects what is paid.
class TicketPaymentsPanel extends StatelessWidget {
  const TicketPaymentsPanel({
    super.key,
    required this.ticketId,
    required this.ticketNumber,
    required this.repository,
    required this.keyPrefix,
  });

  final int ticketId;
  final String ticketNumber;
  final TicketsRepository repository;

  /// Keeps keys unique when the panel appears in more than one report.
  final String keyPrefix;

  static String _money(int cents) =>
      '${cents < 0 ? '-' : ''}\$${(cents.abs() / 100).toStringAsFixed(2)}';

  static String _kindLabel(PaymentKind kind) => switch (kind) {
        PaymentKind.deposit => 'Payment',
        PaymentKind.balance => 'Checkout payment',
        PaymentKind.refund => 'Refund',
      };

  Future<void> _add(BuildContext context, int? balanceCents) async {
    final messenger = ScaffoldMessenger.of(context);
    final entry = await showDialog<({int amountCents, PaymentMethod method})>(
      context: context,
      builder: (_) => _AddPaymentDialog(suggestedCents: balanceCents),
    );
    if (entry == null || !context.mounted) return;
    try {
      final processor = await repository.paymentProcessor();
      if (!context.mounted) return;
      final approved = await authorizeCardPayment(
        context,
        processor: processor,
        method: entry.method,
        amountCents: entry.amountCents,
        reference: ticketNumber,
      );
      if (!approved) return;
      await repository.recordTicketDeposit(
        ticketId: ticketId,
        amountCents: entry.amountCents,
        method: entry.method,
      );
      messenger.showSnackBar(
        SnackBar(
            content: Text('Payment of ${_money(entry.amountCents)} added.')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not add the payment: $error')),
      );
    }
  }

  Future<void> _edit(BuildContext context, PaymentEntry payment) async {
    final messenger = ScaffoldMessenger.of(context);
    final cents = await showDialog<int>(
      context: context,
      builder: (_) => _EditPaymentDialog(initialCents: payment.amountCents),
    );
    if (cents == null || cents == payment.amountCents) return;
    try {
      await repository.updateTicketDeposit(payment.id, cents);
      messenger.showSnackBar(
        SnackBar(content: Text('Payment changed to ${_money(cents)}.')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not change the payment: $error')),
      );
    }
  }

  Future<void> _remove(BuildContext context, PaymentEntry payment) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove payment?'),
        content: Text(
          'Remove the ${_money(payment.amountCents)} '
          '${payment.method.label} payment from this ticket? '
          'This does not refund the customer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('payment-delete-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await repository.deleteTicketDeposit(payment.id);
      messenger.showSnackBar(const SnackBar(content: Text('Payment removed.')));
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not remove the payment: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<List<PaymentEntry>>(
      stream: repository.watchTicketPayments(ticketId),
      builder: (context, paymentSnapshot) => StreamBuilder<InvoiceDraft?>(
        stream: repository.watchInvoice(ticketId),
        builder: (context, invoiceSnapshot) {
          final payments = paymentSnapshot.data ?? const <PaymentEntry>[];
          final invoice = invoiceSnapshot.data;
          final paid = payments.fold<int>(
            0,
            (sum, payment) => payment.kind == PaymentKind.refund
                ? sum - payment.amountCents
                : sum + payment.amountCents,
          );
          final balance = invoice == null ? null : invoice.totalCents - paid;
          return Padding(
            padding: const EdgeInsets.fromLTRB(40, 8, 8, 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('Payments', style: theme.textTheme.titleSmall),
                      const Spacer(),
                      FilledButton.tonalIcon(
                        key: Key('$keyPrefix-payment-add'),
                        onPressed: () => _add(
                          context,
                          balance != null && balance > 0 ? balance : null,
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add payment'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (payments.isEmpty)
                    const Text('No payments received yet.')
                  else
                    for (final payment in payments)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${_kindLabel(payment.kind)} · '
                                '${payment.method.label} · '
                                '${payment.at.year}-'
                                '${payment.at.month.toString().padLeft(2, '0')}-'
                                '${payment.at.day.toString().padLeft(2, '0')}',
                              ),
                            ),
                            Text(
                              _money(
                                payment.kind == PaymentKind.refund
                                    ? -payment.amountCents
                                    : payment.amountCents,
                              ),
                            ),
                            if (payment.kind == PaymentKind.deposit) ...[
                              IconButton(
                                key: Key('payment-edit-${payment.id}'),
                                tooltip: 'Adjust amount',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.edit, size: 18),
                                onPressed: () => _edit(context, payment),
                              ),
                              IconButton(
                                key: Key('payment-delete-${payment.id}'),
                                tooltip: 'Remove payment',
                                visualDensity: VisualDensity.compact,
                                icon:
                                    const Icon(Icons.delete_outline, size: 18),
                                onPressed: () => _remove(context, payment),
                              ),
                            ],
                          ],
                        ),
                      ),
                  const Divider(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Text('Paid so far')),
                      Text(
                        _money(paid),
                        key: Key('$keyPrefix-payment-paid'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  if (balance != null)
                    Row(
                      children: [
                        const Expanded(child: Text('Balance due')),
                        Text(
                          _money(balance),
                          key: Key('$keyPrefix-payment-balance'),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EditPaymentDialog extends StatefulWidget {
  const _EditPaymentDialog({required this.initialCents});

  final int initialCents;

  @override
  State<_EditPaymentDialog> createState() => _EditPaymentDialogState();
}

class _EditPaymentDialogState extends State<_EditPaymentDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: (widget.initialCents / 100).toStringAsFixed(2),
  );
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final value = double.tryParse(
      _amount.text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    final cents = value == null ? 0 : (value * 100).round();
    if (cents < 1) {
      setState(() => _error = 'Enter an amount greater than zero.');
      return;
    }
    Navigator.of(context).pop(cents);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Adjust payment'),
      content: SizedBox(
        width: 300,
        child: TextField(
          key: const Key('payment-edit-amount'),
          controller: _amount,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\$]')),
          ],
          decoration: InputDecoration(
            labelText: 'Amount',
            prefixText: '\$',
            errorText: _error,
          ),
          onSubmitted: (_) => _save(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('payment-edit-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _AddPaymentDialog extends StatefulWidget {
  const _AddPaymentDialog({this.suggestedCents});

  final int? suggestedCents;

  @override
  State<_AddPaymentDialog> createState() => _AddPaymentDialogState();
}

class _AddPaymentDialogState extends State<_AddPaymentDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: widget.suggestedCents == null
        ? ''
        : (widget.suggestedCents! / 100).toStringAsFixed(2),
  );
  PaymentMethod _method = PaymentMethod.card;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final value = double.tryParse(
      _amount.text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    final cents = value == null ? 0 : (value * 100).round();
    if (cents < 1) {
      setState(() => _error = 'Enter an amount greater than zero.');
      return;
    }
    Navigator.of(context).pop((amountCents: cents, method: _method));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add payment'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('payment-add-amount'),
              controller: _amount,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\$]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixText: '\$',
              ),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<PaymentMethod>(
              key: const Key('payment-add-method'),
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Payment method'),
              items: [
                for (final method in PaymentMethod.values)
                  DropdownMenuItem(value: method, child: Text(method.label)),
              ],
              onChanged: (method) =>
                  setState(() => _method = method ?? _method),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('payment-add-save'),
          onPressed: _save,
          child: const Text('Add payment'),
        ),
      ],
    );
  }
}
