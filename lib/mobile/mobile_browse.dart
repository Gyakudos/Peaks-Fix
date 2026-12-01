import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/database.dart';
import '../data/tickets_repository.dart';

String _money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

Future<void> launchContact(
    BuildContext context, String scheme, String to) async {
  final ok = await launchUrl(Uri(scheme: scheme, path: to));
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("Couldn't open $scheme for $to")),
    );
  }
}

/// Phone, text and email buttons for a contact.
class ContactButtons extends StatelessWidget {
  const ContactButtons({super.key, required this.phone, required this.email});

  final String phone;
  final String email;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (phone.isNotEmpty) ...[
          IconButton(
            tooltip: 'Call $phone',
            icon: const Icon(Icons.call),
            onPressed: () => launchContact(context, 'tel', phone),
          ),
          IconButton(
            tooltip: 'Text $phone',
            icon: const Icon(Icons.sms_outlined),
            onPressed: () => launchContact(context, 'sms', phone),
          ),
        ],
        if (email.isNotEmpty)
          IconButton(
            tooltip: 'Email $email',
            icon: const Icon(Icons.email_outlined),
            onPressed: () => launchContact(context, 'mailto', email),
          ),
      ],
    );
  }
}

/// Parts and merch from the host's inventory (read-only on the phone).
class MobileInventoryPage extends StatefulWidget {
  const MobileInventoryPage({super.key, required this.repository});

  final TicketsRepository repository;

  @override
  State<MobileInventoryPage> createState() => _MobileInventoryPageState();
}

class _MobileInventoryPageState extends State<MobileInventoryPage> {
  String _search = '';
  String _section = 'parts';

  bool _match(String query, List<String?> fields) =>
      query.isEmpty ||
      fields.any((f) => (f ?? '').toLowerCase().contains(query));

  @override
  Widget build(BuildContext context) {
    final query = _search.trim().toLowerCase();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'parts', label: Text('Parts')),
              ButtonSegment(value: 'labour', label: Text('Labour')),
              ButtonSegment(value: 'supplies', label: Text('Supplies')),
              ButtonSegment(value: 'merch', label: Text('Merch')),
            ],
            selected: {_section},
            onSelectionChanged: (v) => setState(() => _section = v.first),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            key: const Key('mobile-inventory-search'),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search name, SKU or location',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        Expanded(
          child: _section == 'merch'
              ? _merchList(query)
              : _partsList(query, _section),
        ),
      ],
    );
  }

  Widget _partsList(String query, String section) {
    return StreamBuilder<List<InventoryPart>>(
      stream: widget.repository.watchInventoryParts(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text("Couldn't load parts: ${snapshot.error}"));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final parts = [
          for (final p in snapshot.data!)
            if (switch (section) {
                  'labour' => isLabourCategory(p.category),
                  'supplies' => isShopSupplyCategory(p.category),
                  _ => !isLabourCategory(p.category) &&
                      !isShopSupplyCategory(p.category),
                } &&
                _match(query,
                    [p.name, p.sku, p.location, p.category, p.description]))
              p,
        ];
        if (parts.isEmpty) return const Center(child: Text('Nothing found'));
        final labour = section == 'labour';
        return ListView.separated(
          itemCount: parts.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final p = parts[i];
            final low = p.stock <= p.minimumStock;
            return ListTile(
              title: Text(p.name),
              subtitle: Text([
                if ((p.sku ?? '').isNotEmpty) 'SKU ${p.sku}',
                if (labour && p.jobLevel != null) jobLevelLabel(p.jobLevel!),
                if (!labour && (p.location ?? '').isNotEmpty)
                  'Location ${p.location}',
                if (section == 'supplies' && !p.chargeShopSupply)
                  'Not billed'
                else
                  'Retail ${_money(p.retailPriceCents)}',
              ].join(' · ')),
              trailing: labour
                  ? null
                  : Text(
                      '${p.stock}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: low ? Theme.of(context).colorScheme.error : null,
                      ),
                    ),
            );
          },
        );
      },
    );
  }

  Widget _merchList(String query) {
    return StreamBuilder<List<InventoryMerchItem>>(
      stream: widget.repository.watchMerchItems(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text("Couldn't load merch: ${snapshot.error}"));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = [
          for (final m in snapshot.data!)
            if (_match(query, [m.name, m.sku, m.location, m.category])) m,
        ];
        if (items.isEmpty) return const Center(child: Text('No merch'));
        return ListView.separated(
          itemCount: items.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final m = items[i];
            return ListTile(
              title: Text(m.name),
              subtitle: Text([
                if ((m.sku ?? '').isNotEmpty) 'SKU ${m.sku}',
                if ((m.location ?? '').isNotEmpty) 'Location ${m.location}',
                'Price ${_money(m.priceCents)}',
              ].join(' · ')),
              trailing: Text(
                '${m.stock}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            );
          },
        );
      },
    );
  }
}

/// Customers from the host, with their devices and tickets.
class MobileCustomersPage extends StatefulWidget {
  const MobileCustomersPage({
    super.key,
    required this.repository,
    required this.openTicket,
  });

  final TicketsRepository repository;
  final void Function(BuildContext context, TicketBoardEntry ticket) openTicket;

  @override
  State<MobileCustomersPage> createState() => _MobileCustomersPageState();
}

class _MobileCustomersPageState extends State<MobileCustomersPage> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final query = _search.trim().toLowerCase();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            key: const Key('mobile-customer-search'),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search name, phone or email',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<CustomerRecord>>(
            stream: widget.repository.watchCustomers(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Text("Couldn't load customers: ${snapshot.error}"),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final customers = [
                for (final c in snapshot.data!)
                  if (query.isEmpty ||
                      '${c.name} ${c.phone ?? ''} ${c.email ?? ''}'
                          .toLowerCase()
                          .contains(query))
                    c,
              ];
              if (customers.isEmpty) {
                return const Center(child: Text('No customers'));
              }
              return ListView.separated(
                itemCount: customers.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final c = customers[i];
                  return ListTile(
                    title: Text(c.name),
                    subtitle: Text(
                      [c.phone ?? '', c.email ?? '']
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                    ),
                    trailing: ContactButtons(
                      phone: c.phone ?? '',
                      email: c.email ?? '',
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _CustomerDetail(
                          customer: c,
                          repository: widget.repository,
                          openTicket: widget.openTicket,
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
    );
  }
}

class _CustomerDetail extends StatelessWidget {
  const _CustomerDetail({
    required this.customer,
    required this.repository,
    required this.openTicket,
  });

  final CustomerRecord customer;
  final TicketsRepository repository;
  final void Function(BuildContext context, TicketBoardEntry ticket) openTicket;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(customer.name)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(customer.phone ?? 'No phone'),
            subtitle: Text(customer.email ?? 'No email'),
            trailing: ContactButtons(
              phone: customer.phone ?? '',
              email: customer.email ?? '',
            ),
          ),
          if ((customer.notes ?? '').isNotEmpty) Text(customer.notes!),
          const SizedBox(height: 12),
          Text('Devices', style: Theme.of(context).textTheme.titleMedium),
          StreamBuilder<List<CustomerDeviceEntry>>(
            stream: repository.watchCustomerDevices(customer.id),
            builder: (context, snapshot) {
              final devices = snapshot.data ?? const <CustomerDeviceEntry>[];
              if (devices.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('No devices on file.'),
                );
              }
              return Column(
                children: [
                  for (final d in devices)
                    ListTile(
                      dense: true,
                      title: Text(d.label),
                      subtitle: Text(d.serial ?? 'No serial'),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Text('Tickets', style: Theme.of(context).textTheme.titleMedium),
          StreamBuilder<List<TicketBoardEntry>>(
            stream: repository.watchCustomerTickets(customer.id),
            builder: (context, snapshot) {
              final tickets = snapshot.data ?? const <TicketBoardEntry>[];
              if (tickets.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('No tickets yet.'),
                );
              }
              return Column(
                children: [
                  for (final t in tickets)
                    ListTile(
                      title: Text('${t.number} · ${t.device}'),
                      subtitle: Text(t.complaint, maxLines: 1),
                      trailing: Text(t.status.label),
                      onTap: () => openTicket(context, t),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
