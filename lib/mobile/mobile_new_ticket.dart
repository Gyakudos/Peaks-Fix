import 'package:flutter/material.dart';

import '../data/photo_templates.dart';
import '../data/tickets_repository.dart';

/// Phone intake: books a new ticket on the host. The deposit is taken from
/// the ticket's Payments tab afterwards.
class MobileNewTicketPage extends StatefulWidget {
  const MobileNewTicketPage({
    super.key,
    required this.repository,
    this.quoteTicketId,
    this.customerName,
  });

  final TicketsRepository repository;

  /// A quote being converted; its invoice lines move onto the new ticket.
  final int? quoteTicketId;
  final String? customerName;

  @override
  State<MobileNewTicketPage> createState() => _MobileNewTicketPageState();
}

class _MobileNewTicketPageState extends State<MobileNewTicketPage> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _variant = TextEditingController();
  final _serial = TextEditingController();
  final _other = TextEditingController();
  final _complaint = TextEditingController();
  List<DeviceOption> _devices = const [];
  List<CustomerRecord> _matches = const [];
  DeviceOption? _device;
  bool _otherDevice = false;
  bool _noSerial = false;
  String? _side;
  int? _customerId;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.text = widget.customerName ?? '';
    widget.repository.deviceCatalog().then((d) {
      if (mounted) setState(() => _devices = d);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _phone,
      _email,
      _variant,
      _serial,
      _other,
      _complaint
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _lookup(String text) async {
    _customerId = null;
    if (text.trim().length < 2) {
      setState(() => _matches = const []);
      return;
    }
    try {
      final found = await widget.repository.searchCustomersByName(text.trim());
      if (mounted) setState(() => _matches = found.take(4).toList());
    } catch (_) {}
  }

  void _pick(CustomerRecord c) {
    setState(() {
      _customerId = c.id;
      _name.text = c.name;
      _phone.text = c.phone ?? '';
      _email.text = c.email ?? '';
      _matches = const [];
    });
  }

  bool get _needsSide =>
      !_otherDevice && deviceSideRequired(_device?.modelName);

  String? _validate() {
    if (_name.text.trim().isEmpty) return 'Enter the customer name.';
    if (_phone.text.trim().isEmpty) return 'Enter the customer phone number.';
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      return 'Enter a valid customer email address.';
    }
    if (_device == null && !_otherDevice) return 'Choose the device.';
    if (_otherDevice && _other.text.trim().isEmpty) {
      return 'Describe the device (brand and model).';
    }
    if (_needsSide && _side == null) return 'Choose left or right.';
    if (!_noSerial && _serial.text.trim().isEmpty) {
      return 'Enter the serial, or tick "No serial number sticker".';
    }
    if (_complaint.text.trim().isEmpty) return 'Describe the reported fault.';
    return null;
  }

  Future<void> _save() async {
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = widget.repository;
      final serial = _noSerial ? await repo.nextShopSerial() : _serial.text;
      final device = _device;
      final created = await repo.createTicket(
        customerId: _customerId,
        customerName: _name.text,
        customerPhone: _phone.text,
        customerEmail: _email.text,
        deviceModelId: _otherDevice ? null : device?.modelId,
        deviceName: _otherDevice ? _other.text : null,
        deviceVariant: _variant.text,
        deviceSide: _needsSide ? _side : null,
        photoTemplateKey: _otherDevice || device == null
            ? null
            : photoTemplateKeyFor(device.category, device.modelName),
        serial: serial,
        serialMissing: _noSerial,
        complaint: _complaint.text,
      );
      if (widget.quoteTicketId case final quoteId?) {
        await repo.adoptQuote(quoteId: quoteId, ticketId: created.id);
      }
      if (!mounted) return;
      Navigator.of(context).pop(created.id);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't create the ticket: $error";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(title: const Text('New ticket')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const Key('mobile-new-name'),
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Customer name',
              border: OutlineInputBorder(),
            ),
            onChanged: _lookup,
          ),
          for (final c in _matches)
            ListTile(
              dense: true,
              leading: const Icon(Icons.person_search),
              title: Text(c.name),
              subtitle: Text(c.phone ?? c.email ?? ''),
              onTap: () => _pick(c),
            ),
          gap,
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Phone',
              border: OutlineInputBorder(),
            ),
          ),
          gap,
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email',
              border: OutlineInputBorder(),
            ),
          ),
          gap,
          DropdownMenu<int>(
            width: double.infinity,
            label: const Text('Device'),
            enableFilter: true,
            requestFocusOnTap: true,
            dropdownMenuEntries: [
              for (final d in _devices)
                DropdownMenuEntry(value: d.modelId, label: d.label),
              const DropdownMenuEntry(value: -1, label: 'Other / not listed'),
            ],
            onSelected: (id) => setState(() {
              _otherDevice = id == -1;
              _device = _devices.where((d) => d.modelId == id).firstOrNull;
              _side = null;
            }),
          ),
          if (_otherDevice) ...[
            gap,
            TextField(
              controller: _other,
              decoration: const InputDecoration(
                labelText: 'Brand and model',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          if (_needsSide) ...[
            gap,
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'left', label: Text('Left')),
                ButtonSegment(value: 'right', label: Text('Right')),
              ],
              emptySelectionAllowed: true,
              selected: {if (_side != null) _side!},
              onSelectionChanged: (v) =>
                  setState(() => _side = v.isEmpty ? null : v.first),
            ),
          ],
          gap,
          TextField(
            controller: _variant,
            decoration: const InputDecoration(
              labelText: 'Model number / revision (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          gap,
          TextField(
            controller: _serial,
            enabled: !_noSerial,
            decoration: const InputDecoration(
              labelText: 'Serial number',
              border: OutlineInputBorder(),
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _noSerial,
            onChanged: (v) => setState(() => _noSerial = v ?? false),
            title: const Text('No serial number sticker'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          TextField(
            key: const Key('mobile-new-complaint'),
            controller: _complaint,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Reported fault',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            gap,
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          gap,
          FilledButton(
            key: const Key('mobile-new-save'),
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Create ticket'),
          ),
        ],
      ),
    );
  }
}
