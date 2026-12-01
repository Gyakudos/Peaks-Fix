import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/database.dart';
import '../../data/device_links.dart';
import '../../shell/app_access.dart';

/// Admin tool: make a permanent phone link for an employee, or revoke one.
Future<void> showDeviceLinksDialog(
  BuildContext context, {
  required List<String> addresses,
  required int port,
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _DeviceLinksDialog(addresses: addresses, port: port),
    );

class _DeviceLinksDialog extends StatefulWidget {
  const _DeviceLinksDialog({required this.addresses, required this.port});

  final List<String> addresses;
  final int port;

  @override
  State<_DeviceLinksDialog> createState() => _DeviceLinksDialogState();
}

class _DeviceLinksDialogState extends State<_DeviceLinksDialog> {
  List<StaffAccount> _staff = const [];
  List<DeviceLink> _links = const [];
  String? _staffId;
  late String _address;
  String? _newLink;

  @override
  void initState() {
    super.initState();
    // Prefer the Tailscale address (100.x) so the link works off the shop wifi.
    _address = widget.addresses.firstWhere(
      (a) => a.startsWith('100.'),
      orElse: () => widget.addresses.isEmpty ? '' : widget.addresses.first,
    );
    _load();
  }

  Future<void> _load() async {
    final staff = await loadStaffAccounts(AppDatabase.instance);
    final links = await AppDatabase.instance.loadDeviceLinks();
    if (!mounted) return;
    setState(() {
      _staff = staff;
      _links = links;
      _staffId ??= staff.isEmpty ? null : staff.first.id;
    });
  }

  Future<void> _create() async {
    final matches = _staff.where((s) => s.id == _staffId);
    if (matches.isEmpty || _address.isEmpty) return;
    final person = matches.first;
    final token = await AppDatabase.instance.createDeviceLink(
      staffId: person.id,
      staffName: person.name,
    );
    final link = buildDeviceLink(
      host: _address,
      port: widget.port,
      token: token,
      staffId: person.id,
      staffName: person.name,
    );
    await Clipboard.setData(ClipboardData(text: link));
    setState(() => _newLink = link);
    await _load();
  }

  Future<void> _revoke(DeviceLink link) async {
    await AppDatabase.instance.revokeDeviceLink(link.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Phone Device Links'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'A Device Link ties one phone to one employee. Send it to '
                'them once; they paste it in the Android app and sign in '
                'with their password.',
              ),
              const SizedBox(height: 12),
              DropdownButton<String>(
                key: const Key('device-link-staff'),
                value: _staffId,
                isExpanded: true,
                hint: const Text('Employee'),
                items: [
                  for (final s in _staff)
                    DropdownMenuItem(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() => _staffId = v),
              ),
              if (widget.addresses.length > 1)
                DropdownButton<String>(
                  key: const Key('device-link-address'),
                  value: _address,
                  isExpanded: true,
                  items: [
                    for (final a in widget.addresses)
                      DropdownMenuItem(value: a, child: Text(a)),
                  ],
                  onChanged: (v) => setState(() => _address = v ?? _address),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('device-link-create'),
                onPressed: _address.isEmpty ? null : _create,
                icon: const Icon(Icons.link),
                label: const Text('Create link'),
              ),
              if (_newLink != null) ...[
                const SizedBox(height: 12),
                const Text('Copied to the clipboard. It is only shown once:'),
                SelectableText(_newLink!, key: const Key('device-link-text')),
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(8),
                    child: QrImageView(
                      key: const Key('device-link-qr'),
                      data: _newLink!,
                      size: 300,
                      errorCorrectionLevel: QrErrorCorrectLevel.L,
                    ),
                  ),
                ),
                const Center(child: Text('Or scan this with the phone app.')),
              ],
              const Divider(height: 32),
              Text(
                'Linked phones',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (_links.isEmpty) const Text('None yet.'),
              for (final link in _links)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(link.staffName),
                  subtitle: Text(
                    'Created ${link.createdAt.toLocal().toString().substring(0, 10)}',
                  ),
                  trailing: TextButton(
                    key: Key('device-link-revoke-${link.id}'),
                    onPressed: () => _revoke(link),
                    child: const Text('Revoke'),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
