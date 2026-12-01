import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';

import '../data/database.dart';
import '../data/print_documents.dart';
import '../data/tickets_repository.dart';
import 'host_photos.dart';
import 'mobile_browse.dart';
import 'mobile_new_ticket.dart';
import 'mobile_quote.dart';
import 'mobile_report_tab.dart';
import 'mobile_update.dart';

String _money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

class MobileTicketList extends StatefulWidget {
  const MobileTicketList({
    super.key,
    required this.repository,
    required this.photos,
    required this.staffName,
    required this.onSignOut,
  });

  final TicketsRepository repository;
  final HostPhotos photos;
  final String staffName;
  final Future<void> Function() onSignOut;

  @override
  State<MobileTicketList> createState() => _MobileTicketListState();
}

class _MobileTicketListState extends State<MobileTicketList> {
  String _search = '';
  bool _showFinished = false;
  int _tab = 0;

  void _openTicket(BuildContext context, TicketBoardEntry t) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => t.status == TicketStatus.quote
            ? MobileQuotePage(ticketId: t.id, repository: widget.repository)
            : MobileTicketPage(
                ticket: t,
                repository: widget.repository,
                photos: widget.photos,
              ),
      ),
    );
  }

  Future<void> _newQuote(BuildContext context) async {
    final id = await startMobileQuote(context, widget.repository);
    if (id == null || !context.mounted) return;
    final board = await widget.repository.watchBoard().first;
    final created = board.where((t) => t.id == id).firstOrNull;
    if (created != null && context.mounted) _openTicket(context, created);
  }

  Future<void> _newTicket(BuildContext context) async {
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => MobileNewTicketPage(repository: widget.repository),
      ),
    );
    if (id == null || !context.mounted) return;
    final board = await widget.repository.watchBoard().first;
    final created = board.where((t) => t.id == id).firstOrNull;
    if (created != null && context.mounted) _openTicket(context, created);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: _tab == 0
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FloatingActionButton.extended(
                  key: const Key('mobile-new-quote'),
                  heroTag: 'mobile-new-quote',
                  onPressed: () => _newQuote(context),
                  icon: const Icon(Icons.request_quote_outlined),
                  label: const Text('Quote'),
                ),
                const SizedBox(height: 12),
                FloatingActionButton.extended(
                  key: const Key('mobile-new-ticket'),
                  heroTag: 'mobile-new-ticket',
                  onPressed: () => _newTicket(context),
                  icon: const Icon(Icons.add),
                  label: const Text('New ticket'),
                ),
              ],
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.build_outlined),
            label: 'Tickets',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            label: 'Inventory',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            label: 'Customers',
          ),
        ],
      ),
      appBar: AppBar(
        title: Text(['Tickets', 'Inventory', 'Customers'][_tab]),
        actions: [
          if (_tab == 0)
            IconButton(
              tooltip: _showFinished ? 'Hide finished' : 'Show finished',
              icon: Icon(
                _showFinished ? Icons.visibility : Icons.visibility_off,
              ),
              onPressed: () => setState(() => _showFinished = !_showFinished),
            ),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'update'
                ? checkForPhoneUpdate(context)
                : widget.onSignOut(),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'update',
                child: Text('Check for update'),
              ),
              PopupMenuItem(
                value: 'out',
                child: Text('Sign out ${widget.staffName}'),
              ),
            ],
          ),
        ],
      ),
      body: _tab == 1
          ? MobileInventoryPage(repository: widget.repository)
          : _tab == 2
              ? MobileCustomersPage(
                  repository: widget.repository,
                  openTicket: _openTicket,
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        key: const Key('mobile-ticket-search'),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search tickets',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (value) => setState(() => _search = value),
                      ),
                    ),
                    Expanded(
                      child: StreamBuilder<List<TicketBoardEntry>>(
                        stream: widget.repository.watchBoard(),
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                    "Couldn't load tickets: ${snapshot.error}"),
                              ),
                            );
                          }
                          if (!snapshot.hasData) {
                            return const Center(
                                child: CircularProgressIndicator());
                          }
                          final query = _search.trim().toLowerCase();
                          final tickets = [
                            for (final t in snapshot.data!)
                              if ((_showFinished ||
                                      t.status.isActive ||
                                      t.status == TicketStatus.quote) &&
                                  (query.isEmpty ||
                                      '${t.number} ${t.customerName} ${t.device}'
                                          .toLowerCase()
                                          .contains(query)))
                                t,
                          ];
                          if (tickets.isEmpty) {
                            return const Center(child: Text('No tickets'));
                          }
                          return ListView.separated(
                            itemCount: tickets.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final t = tickets[index];
                              return ListTile(
                                key: Key('mobile-ticket-${t.id}'),
                                title: Text('${t.number} · ${t.customerName}'),
                                subtitle: Text(
                                  '${t.device}\n${t.complaint}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                isThreeLine: true,
                                trailing: Text(t.status.label),
                                onTap: () => _openTicket(context, t),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
    );
  }
}

class MobileTicketPage extends StatefulWidget {
  const MobileTicketPage({
    super.key,
    required this.ticket,
    required this.repository,
    required this.photos,
  });

  final TicketBoardEntry ticket;
  final TicketsRepository repository;
  final HostPhotos photos;

  @override
  State<MobileTicketPage> createState() => _MobileTicketPageState();
}

class _MobileTicketPageState extends State<MobileTicketPage> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.repository.ensureTechnicalReports(widget.ticket.id));
  }

  Future<void> _setStatus(TicketBoardEntry t, TicketStatus status) async {
    try {
      await widget.repository.updateStatus(t.id, status);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Couldn't change the status: $error")),
      );
    }
  }

  Future<void> _shareInvoice(TicketBoardEntry t) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final data = await loadTicketPrintData(
        widget.repository,
        AppDatabase.instance,
        t.id,
      );
      if (data == null) return;
      final bytes = await buildTicketPdf(data, PrintKind.invoice);
      await Printing.sharePdf(
          bytes: bytes, filename: 'Invoice_${t.number}.pdf');
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text("Couldn't prepare the invoice: $error")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<TicketBoardEntry>>(
      stream: widget.repository.watchBoard(),
      builder: (context, snapshot) {
        final t = (snapshot.data ?? const <TicketBoardEntry>[])
                .where((e) => e.id == widget.ticket.id)
                .firstOrNull ??
            widget.ticket;
        return _page(t);
      },
    );
  }

  Widget _page(TicketBoardEntry t) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${t.number} · ${t.customerName}'),
          actions: [
            IconButton(
              key: const Key('mobile-share-invoice'),
              tooltip: 'Share invoice PDF',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: () => _shareInvoice(t),
            ),
            PopupMenuButton<TicketStatus>(
              key: const Key('mobile-status-menu'),
              tooltip: 'Change status',
              icon: const Icon(Icons.flag_outlined),
              onSelected: (status) => _setStatus(t, status),
              itemBuilder: (_) => [
                for (final status in TicketStatus.values)
                  if (status != TicketStatus.quote)
                    CheckedPopupMenuItem(
                      value: status,
                      checked: status == t.status,
                      child: Text(status.label),
                    ),
              ],
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Notes'),
              Tab(text: 'Report'),
              Tab(text: 'Payments'),
              Tab(text: 'Parts'),
              Tab(text: 'Photos'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _NotesTab(ticket: t, repository: widget.repository),
            MobileReportTab(
              ticketId: t.id,
              repository: widget.repository,
              photos: widget.photos,
            ),
            _PaymentsTab(ticketId: t.id, repository: widget.repository),
            _PartsTab(ticketId: t.id, repository: widget.repository),
            _PhotosTab(
              ticketId: t.id,
              repository: widget.repository,
              photos: widget.photos,
            ),
          ],
        ),
      ),
    );
  }
}

class _NotesTab extends StatefulWidget {
  const _NotesTab({required this.ticket, required this.repository});

  final TicketBoardEntry ticket;
  final TicketsRepository repository;

  @override
  State<_NotesTab> createState() => _NotesTabState();
}

class _NotesTabState extends State<_NotesTab> {
  final _intake = TextEditingController();
  bool _intakeLoaded = false;

  @override
  void dispose() {
    _intake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.ticket.id;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(
          widget.ticket.complaint,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(widget.ticket.customerName),
            subtitle: Text(
              [widget.ticket.customerPhone, widget.ticket.customerEmail]
                  .where((s) => s.isNotEmpty)
                  .join('\n'),
            ),
            trailing: ContactButtons(
              phone: widget.ticket.customerPhone,
              email: widget.ticket.customerEmail,
            ),
          ),
        ),
        const SizedBox(height: 12),
        StreamBuilder<TicketDetailEntry?>(
          stream: widget.repository.watchTicket(id),
          builder: (context, snapshot) {
            if (!_intakeLoaded && snapshot.hasData) {
              _intake.text = snapshot.data?.intakeNotes ?? '';
              _intakeLoaded = true;
            }
            return TextField(
              key: const Key('mobile-intake-notes'),
              controller: _intake,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: 'Intake notes',
                suffixIcon: IconButton(
                  tooltip: 'Save intake notes',
                  icon: const Icon(Icons.save),
                  onPressed: () async {
                    await widget.repository.saveIntakeNotes(id, _intake.text);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Intake notes saved')),
                    );
                  },
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 16),
        const Text('Bench notes and photos are in the Report tab.'),
      ],
    );
  }
}

class _PaymentsTab extends StatelessWidget {
  const _PaymentsTab({required this.ticketId, required this.repository});

  final int ticketId;
  final TicketsRepository repository;

  Future<void> _add(BuildContext context) async {
    final amount = TextEditingController();
    var method = PaymentMethod.cash;
    final result = await showDialog<(int, PaymentMethod)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Take payment'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('mobile-payment-amount'),
                controller: amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Amount'),
              ),
              const SizedBox(height: 12),
              DropdownButton<PaymentMethod>(
                value: method,
                isExpanded: true,
                items: [
                  for (final m in PaymentMethod.values)
                    DropdownMenuItem(value: m, child: Text(m.label)),
                ],
                onChanged: (m) => setState(() => method = m ?? method),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('mobile-payment-save'),
              onPressed: () {
                final value = double.tryParse(amount.text.trim());
                if (value == null || value <= 0) return;
                Navigator.pop(context, ((value * 100).round(), method));
              },
              child: const Text('Record'),
            ),
          ],
        ),
      ),
    );
    amount.dispose();
    if (result == null) return;
    await repository.recordTicketPayment(
      ticketId: ticketId,
      amountCents: result.$1,
      method: result.$2,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('mobile-add-payment'),
              onPressed: () => _add(context),
              icon: const Icon(Icons.payments),
              label: const Text('Take payment'),
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<PaymentEntry>>(
            stream: repository.watchTicketPayments(ticketId),
            builder: (context, snapshot) {
              final payments = snapshot.data ?? const <PaymentEntry>[];
              if (payments.isEmpty) {
                return const Center(child: Text('No payments yet.'));
              }
              return ListView(
                children: [
                  for (final p in payments)
                    ListTile(
                      title: Text(_money(p.amountCents)),
                      subtitle: Text(
                        '${p.method.label} · ${p.kind.name} · '
                        '${p.at.toLocal().toString().substring(0, 16)}',
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Picks a part or labour item and adds it to [ticketId]'s invoice.
Future<void> showMobilePartPicker(
  BuildContext context, {
  required TicketsRepository repository,
  required int ticketId,
}) async {
  final part = await showModalBottomSheet<InventoryPart>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _PartPicker(repository: repository),
  );
  if (part == null) return;
  await repository.addRequiredPart(
    ticketId: ticketId,
    partId: part.id,
    quantity: 1,
  );
}

class _PartsTab extends StatelessWidget {
  const _PartsTab({required this.ticketId, required this.repository});

  final int ticketId;
  final TicketsRepository repository;

  Future<void> _add(BuildContext context) => showMobilePartPicker(
        context,
        repository: repository,
        ticketId: ticketId,
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('mobile-add-part'),
              onPressed: () => _add(context),
              icon: const Icon(Icons.add),
              label: const Text('Add part'),
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<RequiredPart>>(
            stream: repository.watchRequiredParts(ticketId),
            builder: (context, snapshot) {
              final parts = snapshot.data ?? const <RequiredPart>[];
              if (parts.isEmpty) {
                return const Center(child: Text('No parts on this ticket.'));
              }
              return ListView(
                children: [
                  for (final part in parts)
                    ListTile(
                      title: Text('${part.quantity} × ${part.name}'),
                      subtitle: Text(
                        '${_money(part.retailPriceCents)} each · '
                        '${part.stock} in stock',
                      ),
                      trailing: IconButton(
                        tooltip: 'Remove part',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => repository.removeRequiredPart(
                          ticketId: ticketId,
                          ticketItemId: part.ticketItemId,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PartPicker extends StatefulWidget {
  const _PartPicker({required this.repository});

  final TicketsRepository repository;

  @override
  State<_PartPicker> createState() => _PartPickerState();
}

class _PartPickerState extends State<_PartPicker> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search parts',
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _search = v.toLowerCase()),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<InventoryPart>>(
              stream: widget.repository.watchInventoryParts(),
              builder: (context, snapshot) {
                final parts = [
                  for (final p in snapshot.data ?? const <InventoryPart>[])
                    if (_search.isEmpty ||
                        p.name.toLowerCase().contains(_search))
                      p,
                ];
                return ListView(
                  children: [
                    for (final p in parts)
                      ListTile(
                        key: Key('mobile-part-${p.id}'),
                        title: Text(p.name),
                        subtitle: Text(
                          '${_money(p.retailPriceCents)} · ${p.stock} in stock',
                        ),
                        onTap: () => Navigator.pop(context, p),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotosTab extends StatefulWidget {
  const _PhotosTab({
    required this.ticketId,
    required this.repository,
    required this.photos,
  });

  final int ticketId;
  final TicketsRepository repository;
  final HostPhotos photos;

  @override
  State<_PhotosTab> createState() => _PhotosTabState();
}

class _PhotosTabState extends State<_PhotosTab> {
  final _picker = ImagePicker();
  bool _uploading = false;

  Future<void> _capture({required String target, int? number}) async {
    final shot = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 2200,
      imageQuality: 85,
    );
    if (shot == null) return;
    setState(() => _uploading = true);
    try {
      await widget.photos.upload(
        ticketId: widget.ticketId,
        target: target,
        number: number,
        bytes: await shot.readAsBytes(),
        extension: 'jpg',
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Couldn't upload the photo: $error")),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Widget _image(String path) => Image.network(
        widget.photos.urlFor(path),
        headers: widget.photos.headers,
        width: 72,
        height: 72,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            const SizedBox(width: 72, height: 72, child: Icon(Icons.image)),
      );

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (_uploading) const LinearProgressIndicator(),
        Text('Checklist', style: Theme.of(context).textTheme.titleMedium),
        StreamBuilder<PhotoChecklist>(
          stream: widget.repository.watchPhotoChecklist(widget.ticketId),
          builder: (context, snapshot) {
            final slots =
                snapshot.data?.slots ?? const <TicketPhotoSlotEntry>[];
            if (slots.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(12),
                child: Text('No checklist photos for this ticket.'),
              );
            }
            return Column(
              children: [
                for (final slot in slots)
                  ListTile(
                    leading: slot.photoPath == null
                        ? const SizedBox(
                            width: 72,
                            height: 72,
                            child: Icon(Icons.photo_camera_outlined),
                          )
                        : _image(slot.photoPath!),
                    title: Text(slot.label),
                    subtitle: Text(slot.captured ? 'Taken' : 'Needed'),
                    trailing: IconButton(
                      tooltip: 'Take photo',
                      icon: const Icon(Icons.photo_camera),
                      onPressed: _uploading
                          ? null
                          : () => _capture(
                                target: 'slot',
                                number: slot.sortOrder,
                              ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
