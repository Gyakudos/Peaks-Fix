import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/database.dart';
import '../data/tickets_repository.dart';
import 'host_photos.dart';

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tickets'),
        actions: [
          IconButton(
            tooltip: _showFinished ? 'Hide finished' : 'Show finished',
            icon: Icon(
              _showFinished ? Icons.visibility : Icons.visibility_off,
            ),
            onPressed: () => setState(() => _showFinished = !_showFinished),
          ),
          PopupMenuButton<String>(
            onSelected: (_) => widget.onSignOut(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'out',
                child: Text('Sign out ${widget.staffName}'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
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
                      child: Text("Couldn't load tickets: ${snapshot.error}"),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final query = _search.trim().toLowerCase();
                final tickets = [
                  for (final t in snapshot.data!)
                    if ((_showFinished || t.status.isActive) &&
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
                  separatorBuilder: (_, __) => const Divider(height: 1),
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
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => MobileTicketPage(
                            ticket: t,
                            repository: widget.repository,
                            photos: widget.photos,
                          ),
                        ),
                      ),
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

  @override
  Widget build(BuildContext context) {
    final t = widget.ticket;
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${t.number} · ${t.customerName}'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Notes'),
              Tab(text: 'Payments'),
              Tab(text: 'Parts'),
              Tab(text: 'Photos'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _NotesTab(ticket: t, repository: widget.repository),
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

  Future<void> _editNote(TechnicalReportBlock block) async {
    final controller = TextEditingController(text: block.text ?? '');
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Note'),
        content: TextField(
          key: const Key('mobile-note-field'),
          controller: controller,
          autofocus: true,
          minLines: 3,
          maxLines: 8,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved == null) return;
    await widget.repository.updateTechnicalEntry(
      ticketId: widget.ticket.id,
      entryId: block.id,
      kind: TechnicalEntryKind.note,
      text: saved,
    );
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
        Row(
          children: [
            Text(
              'Technical notes',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            FilledButton.icon(
              key: const Key('mobile-add-note'),
              onPressed: () => widget.repository.addTechnicalNote(id),
              icon: const Icon(Icons.add),
              label: const Text('Add note'),
            ),
          ],
        ),
        StreamBuilder<List<TechnicalReportBlock>>(
          stream: widget.repository.watchTechnicalEntries(id),
          builder: (context, snapshot) {
            final notes = [
              for (final b in snapshot.data ?? const <TechnicalReportBlock>[])
                if (b.kind == TechnicalEntryKind.note) b,
            ];
            if (notes.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No technical notes yet.'),
              );
            }
            return Column(
              children: [
                for (final note in notes)
                  Card(
                    child: ListTile(
                      title: Text(
                        (note.text ?? '').isEmpty ? '(empty)' : note.text!,
                      ),
                      trailing: IconButton(
                        tooltip: 'Delete note',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () =>
                            widget.repository.deleteTechnicalEntry(id, note.id),
                      ),
                      onTap: () => _editNote(note),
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

class _PartsTab extends StatelessWidget {
  const _PartsTab({required this.ticketId, required this.repository});

  final int ticketId;
  final TicketsRepository repository;

  Future<void> _add(BuildContext context) async {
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
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              'Technical photos',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            FilledButton.icon(
              key: const Key('mobile-add-photo'),
              onPressed:
                  _uploading ? null : () => _capture(target: 'technical'),
              icon: const Icon(Icons.add_a_photo),
              label: const Text('Add photo'),
            ),
          ],
        ),
        StreamBuilder<List<TechnicalReportBlock>>(
          stream: widget.repository.watchTechnicalEntries(widget.ticketId),
          builder: (context, snapshot) {
            final photos = [
              for (final b in snapshot.data ?? const <TechnicalReportBlock>[])
                if (b.kind == TechnicalEntryKind.photo && b.photoPath != null)
                  b,
            ];
            if (photos.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(12),
                child: Text('No technical photos yet.'),
              );
            }
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final b in photos) _image(b.photoPath!)],
            );
          },
        ),
      ],
    );
  }
}
