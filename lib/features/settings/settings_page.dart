import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/app_update.dart';
import '../../data/database.dart';
import '../../data/etransfer.dart';
import '../../data/payments/payment_processor.dart';
import '../../data/shop_network.dart';
import '../../main_startup.dart' show activeHost, hostStartError;
import '../../data/staff_credentials.dart';
import '../../data/taxes.dart';
import '../tickets/ticket_detail_page.dart';
import '../tickets/ticket_widgets.dart';
import '../../shell/app_access.dart';
import 'device_catalog_section.dart';
import 'inventory_file_section.dart';
import 'deposit_section.dart';
import 'device_links_dialog.dart';
import 'documents_folder_section.dart';
import 'printer_section.dart';
import 'shop_identity_section.dart';
import 'warranty_disclaimer_section.dart';
import 'my_account_page.dart';
import 'section_heading.dart';

const _staffJobs = [
  'Admin',
  'Front Desk',
  'Tech 3',
  'Tech 2',
  'Tech 1',
  'Partner',
];
const _invalidPayMessage =
    'Enter an hourly pay of \$0 or more, or leave it blank.';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.database});

  /// Supplied by tests; the app uses the shared database.
  final AppDatabase? database;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final AppDatabase _database = widget.database ?? AppDatabase.instance;
  late Future<List<_StaffMember>> _staffFuture = _readStaff(_database);

  Future<void> _refreshStaff() async {
    setState(() {
      _staffFuture = _readStaff(_database);
    });
  }

  Future<void> _addStaff() async {
    final roster = await _readStaff(_database);
    if (!mounted) return;
    final staff = await showDialog<_StaffMember>(
      context: context,
      builder: (context) => _AddStaffDialog(
        takenUsernames: {
          for (final member in roster)
            if (member.username.isNotEmpty) member.username.toLowerCase(),
        },
      ),
    );
    if (!mounted || staff == null) return;
    roster.add(staff);
    await _writeJsonSetting(
      _database,
      'staff_roster',
      roster.map((member) => member.toJson()).toList(),
    );
    await _refreshStaff();
  }

  Future<void> _setStaffActive(_StaffMember member, bool isActive) async {
    await _replaceStaff(member.copyWith(isActive: isActive));
  }

  Future<void> _editStaff(_StaffMember member) async {
    final roster = await _readStaff(_database);
    if (!mounted) return;
    final updated = await showDialog<_StaffMember>(
      context: context,
      builder: (context) => _EditStaffDialog(
        member: member,
        takenUsernames: {
          for (final other in roster)
            if (other.id != member.id && other.username.isNotEmpty)
              other.username.toLowerCase(),
        },
      ),
    );
    if (!mounted || updated == null) return;
    await _replaceStaff(updated);
  }

  Future<void> _replaceStaff(_StaffMember member) async {
    final roster = await _readStaff(_database);
    final index = roster.indexWhere((entry) => entry.id == member.id);
    if (index == -1) return;
    roster[index] = member;
    await _writeJsonSetting(
      _database,
      'staff_roster',
      roster.map((entry) => entry.toJson()).toList(),
    );
    await _refreshStaff();
  }

  void _openStaffHours(_StaffMember member) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => StaffHoursPage(
          staffId: member.id,
          staffName: member.name,
          database: _database,
        ),
      ),
    );
  }

  void _openStaffTickets(_StaffMember member) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => StaffTicketsPage(
          staffId: member.id,
          staffName: member.name,
          database: _database,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AppSessionScope.accessOf(context).isAdmin) {
      return MyAccountPage(database: widget.database);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
        children: [
          DeviceCatalogSection(database: _database),
          const Divider(height: 36),
          _TaxSettings(database: _database),
          const Divider(height: 36),
          _MarkupSettings(database: _database),
          const Divider(height: 36),
          _PaymentProcessorSettings(database: _database),
          const Divider(height: 36),
          const _CloudSettings(),
          const Divider(height: 36),
          const _UpdateSettings(),
          const Divider(height: 36),
          InventoryFileSettings(database: _database),
          const Divider(height: 36),
          ShopIdentitySettings(database: _database),
          const Divider(height: 36),
          DocumentsFolderSettings(database: _database),
          const Divider(height: 36),
          DepositSettings(database: _database),
          const Divider(height: 36),
          WarrantyDisclaimerSettings(database: _database),
          const Divider(height: 36),
          PrinterSettings(database: _database),
          const Divider(height: 36),
          SectionHeading(
            title: 'Staff',
            action: FilledButton.icon(
              onPressed: _addStaff,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Add staff'),
            ),
          ),
          FutureBuilder<List<_StaffMember>>(
            future: _staffFuture,
            builder: (context, snapshot) {
              final staff = snapshot.data ?? const <_StaffMember>[];
              if (staff.isEmpty) {
                return const ListTile(title: Text('No staff added yet.'));
              }
              return Column(
                children: staff
                    .map(
                      (member) => _StaffCard(
                        member: member,
                        onActiveChanged: (active) =>
                            _setStaffActive(member, active),
                        onEdit: () => _editStaff(member),
                        onHours: () => _openStaffHours(member),
                        onTickets: () => _openStaffTickets(member),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

class StaffClockPage extends StatefulWidget {
  const StaffClockPage({super.key});

  @override
  State<StaffClockPage> createState() => _StaffClockPageState();
}

class _StaffClockPageState extends State<StaffClockPage> {
  final AppDatabase _database = AppDatabase.instance;
  late Future<_ClockData> _dataFuture = _load();

  Future<_ClockData> _load() async {
    final staff = await _readStaff(_database);
    final sessions = await _readSessions(_database);
    final clockedInIds = sessions
        .where((session) => session.clockOutAt == null)
        .map((session) => session.staffId)
        .toSet();
    return _ClockData(
      staff: staff
          .where(
              (member) => member.isActive || clockedInIds.contains(member.id))
          .toList(),
      sessions: sessions,
    );
  }

  void _refresh() {
    setState(() => _dataFuture = _load());
  }

  Future<void> _clockIn(_StaffMember member) async {
    final sessions = await _readSessions(_database);
    if (sessions.any((session) =>
        session.staffId == member.id && session.clockOutAt == null)) {
      return;
    }
    sessions.insert(
      0,
      _ClockSession(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        staffId: member.id,
        name: member.name,
        job: member.job,
        clockInAt: DateTime.now(),
      ),
    );
    await _writeJsonSetting(
      _database,
      'staff_clock_sessions',
      sessions.map((session) => session.toJson()).toList(),
    );
    _refresh();
  }

  Future<void> _clockOut(_ClockSession session) async {
    final sessions = await _readSessions(_database);
    final index = sessions.indexWhere((entry) => entry.id == session.id);
    if (index == -1) return;
    sessions[index] = session.copyWith(clockOutAt: DateTime.now());
    await _writeJsonSetting(
      _database,
      'staff_clock_sessions',
      sessions.map((entry) => entry.toJson()).toList(),
    );
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Staff login / time clock')),
      body: FutureBuilder<_ClockData>(
        future: _dataFuture,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data!;
          final activeSessions = data.sessions
              .where((session) => session.clockOutAt == null)
              .toList();
          final recentSessions = data.sessions.take(8).toList();
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const SectionHeading(title: 'Sign in'),
              if (data.staff.isEmpty)
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('No active staff are available.'),
                )
              else
                ...data.staff.map((member) {
                  final matchingSessions = activeSessions
                      .where((entry) => entry.staffId == member.id);
                  final session =
                      matchingSessions.isEmpty ? null : matchingSessions.first;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      child: Icon(Icons.person_outline),
                    ),
                    title: Text(member.name),
                    subtitle: Text(session == null
                        ? member.job
                        : '${member.job} · Since ${_formatTime(session.clockInAt)}'),
                    trailing: session == null
                        ? FilledButton(
                            onPressed: () => _clockIn(member),
                            child: const Text('Sign in'),
                          )
                        : OutlinedButton.icon(
                            onPressed: () => _clockOut(session),
                            icon: const Icon(Icons.logout),
                            label: const Text('Clock out'),
                          ),
                  );
                }),
              const Divider(height: 36),
              const SectionHeading(title: 'Recent shifts'),
              if (recentSessions.isEmpty)
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('No shifts recorded yet.'),
                )
              else
                ...recentSessions.map(
                  (session) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${session.name} · ${session.job}'),
                    subtitle: Text(
                      '${_formatDateTime(session.clockInAt)} – '
                      '${session.clockOutAt == null ? 'In progress' : _formatDateTime(session.clockOutAt!)}',
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AddStaffDialog extends StatefulWidget {
  const _AddStaffDialog({this.takenUsernames = const {}});

  final Set<String> takenUsernames;

  @override
  State<_AddStaffDialog> createState() => _AddStaffDialogState();
}

class _AddStaffDialogState extends State<_AddStaffDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _rateController = TextEditingController();
  late final _StaffDetailsForm _details =
      _StaffDetailsForm(takenUsernames: widget.takenUsernames);
  String _job = _staffJobs.first;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _rateController.dispose();
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add staff'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('staff-name-field'),
              controller: _nameController,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _job,
              decoration: const InputDecoration(labelText: 'Staff job'),
              items: _staffJobs
                  .map((job) => DropdownMenuItem(value: job, child: Text(job)))
                  .toList(),
              onChanged: (job) {
                if (job != null) setState(() => _job = job);
              },
            ),
            if (_job == 'Partner')
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'A Partner sees only the Partners tab: their own jobs and '
                  "reports. Use the partner's exact name from Manage "
                  'partners so their jobs match.',
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('staff-rate-field'),
              controller: _rateController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Hourly pay',
                prefixText: '\$',
                suffixText: '/hr',
                helperText: 'Optional. Used to estimate tracked pay.',
              ),
            ),
            ..._details.fields(),
            if (_error != null) ...[
              const SizedBox(height: 12),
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
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('staff-add-save'),
          onPressed: () {
            final name = _nameController.text.trim();
            if (name.isEmpty) {
              setState(() => _error = 'Enter a name.');
              return;
            }
            final rate = _parseHourlyRateCents(_rateController.text);
            if (rate == null) {
              setState(() => _error = _invalidPayMessage);
              return;
            }
            final detailsError = _details.validate();
            if (detailsError != null) {
              setState(() => _error = detailsError);
              return;
            }
            Navigator.pop(
              context,
              _details.apply(
                _StaffMember(
                  id: DateTime.now().microsecondsSinceEpoch.toString(),
                  name: name,
                  job: _job,
                  hourlyRateCents: rate,
                ),
              ),
            );
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _StaffCard extends StatelessWidget {
  const _StaffCard({
    required this.member,
    required this.onActiveChanged,
    required this.onEdit,
    required this.onHours,
    required this.onTickets,
  });

  final _StaffMember member;
  final ValueChanged<bool> onActiveChanged;
  final VoidCallback onEdit;
  final VoidCallback onHours;
  final VoidCallback onTickets;

  @override
  Widget build(BuildContext context) {
    final subtitle = member.isActive
        ? '${member.job} · ${member.rateLabel}'
        : '${member.job} · ${member.rateLabel} · Inactive';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CircleAvatar(child: Icon(Icons.person_outline)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(subtitle),
                      if (member.phone.isNotEmpty || member.email.isNotEmpty)
                        Text(
                          [member.phone, member.email]
                              .where((value) => value.isNotEmpty)
                              .join(' · '),
                        ),
                      if (member.address.isNotEmpty) Text(member.address),
                      if (member.username.isNotEmpty)
                        Text(
                          member.hasLogin
                              ? 'Login: ${member.username}'
                              : 'Login: ${member.username} (no password)',
                        ),
                    ],
                  ),
                ),
                Switch(
                  value: member.isActive,
                  onChanged: onActiveChanged,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  key: Key('staff-edit-${member.id}'),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
                TextButton.icon(
                  key: Key('staff-hours-${member.id}'),
                  onPressed: onHours,
                  icon: const Icon(Icons.schedule_outlined),
                  label: const Text('Hours'),
                ),
                TextButton.icon(
                  key: Key('staff-tickets-${member.id}'),
                  onPressed: onTickets,
                  icon: const Icon(Icons.confirmation_number_outlined),
                  label: const Text('Tickets'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditStaffDialog extends StatefulWidget {
  const _EditStaffDialog({
    required this.member,
    this.takenUsernames = const {},
  });

  final _StaffMember member;
  final Set<String> takenUsernames;

  @override
  State<_EditStaffDialog> createState() => _EditStaffDialogState();
}

class _EditStaffDialogState extends State<_EditStaffDialog> {
  late final _StaffDetailsForm _details = _StaffDetailsForm(
    member: widget.member,
    takenUsernames: widget.takenUsernames,
  );
  late final TextEditingController _nameController =
      TextEditingController(text: widget.member.name);
  late final TextEditingController _rateController = TextEditingController(
    text: widget.member.hourlyRateCents <= 0
        ? ''
        : (widget.member.hourlyRateCents / 100).toStringAsFixed(2),
  );
  late String _job = widget.member.job;
  late bool _isActive = widget.member.isActive;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _rateController.dispose();
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final jobs = <String>[
      widget.member.job,
      ..._staffJobs.where((job) => job != widget.member.job),
    ];
    return AlertDialog(
      title: const Text('Edit staff'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('staff-name-field'),
              controller: _nameController,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _job,
              decoration: const InputDecoration(labelText: 'Staff job'),
              items: jobs
                  .map((job) => DropdownMenuItem(value: job, child: Text(job)))
                  .toList(),
              onChanged: (job) {
                if (job != null) setState(() => _job = job);
              },
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('staff-rate-field'),
              controller: _rateController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Hourly pay',
                prefixText: '\$',
                suffixText: '/hr',
                helperText: 'Optional. Used to estimate tracked pay.',
              ),
            ),
            ..._details.fields(),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Active'),
              subtitle: const Text(
                'Inactive staff stay in ticket history but are hidden from sign-in.',
              ),
              value: _isActive,
              onChanged: (active) => setState(() => _isActive = active),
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
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('staff-edit-save'),
          onPressed: () {
            final name = _nameController.text.trim();
            if (name.isEmpty) {
              setState(() => _error = 'Enter a name.');
              return;
            }
            final rate = _parseHourlyRateCents(_rateController.text);
            if (rate == null) {
              setState(() => _error = _invalidPayMessage);
              return;
            }
            final detailsError = _details.validate();
            if (detailsError != null) {
              setState(() => _error = detailsError);
              return;
            }
            Navigator.pop(
              context,
              _details.apply(
                widget.member.copyWith(
                  name: name,
                  job: _job,
                  isActive: _isActive,
                  hourlyRateCents: rate,
                ),
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class StaffHoursPage extends StatefulWidget {
  const StaffHoursPage({
    super.key,
    required this.staffId,
    required this.staffName,
    this.database,
  });

  final String staffId;
  final String staffName;

  /// Supplied by tests; the app uses the shared database.
  final AppDatabase? database;

  @override
  State<StaffHoursPage> createState() => _StaffHoursPageState();
}

class _StaffHoursPageState extends State<StaffHoursPage> {
  late final AppDatabase _database = widget.database ?? AppDatabase.instance;
  late final Future<_StaffHoursData> _future = _load();

  Future<_StaffHoursData> _load() async {
    final roster = await _readStaff(_database);
    final sessions = await _readSessions(_database);
    _StaffMember? member;
    for (final entry in roster) {
      if (entry.id == widget.staffId) member = entry;
    }
    final shifts = sessions
        .where((session) => session.staffId == widget.staffId)
        .toList()
      ..sort((a, b) => b.clockInAt.compareTo(a.clockInAt));
    return _StaffHoursData(member: member, shifts: shifts);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.staffName} · Hours')),
      body: FutureBuilder<_StaffHoursData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data;
          if (data == null || data.member == null) {
            return const Center(
              child: Text('This staff member no longer exists.'),
            );
          }
          final member = data.member!;
          final now = DateTime.now();
          final total = data.shifts.fold<Duration>(
            Duration.zero,
            (sum, shift) => sum + _shiftDuration(shift, now),
          );
          final weekStart = DateTime(now.year, now.month, now.day)
              .subtract(Duration(days: now.weekday - 1));
          final week = data.shifts
              .where((shift) => !shift.clockInAt.isBefore(weekStart))
              .fold<Duration>(
                Duration.zero,
                (sum, shift) => sum + _shiftDuration(shift, now),
              );
          final payCents = _estimatedPayCents(total, member.hourlyRateCents);
          final active =
              data.shifts.where((shift) => shift.clockOutAt == null).toList();
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _StaffStatCard(
                    icon: Icons.schedule_outlined,
                    label: 'Total tracked',
                    value: _formatDuration(total),
                    note: '${data.shifts.length} shift'
                        '${data.shifts.length == 1 ? '' : 's'}',
                  ),
                  _StaffStatCard(
                    icon: Icons.date_range_outlined,
                    label: 'This week',
                    value: _formatDuration(week),
                  ),
                  _StaffStatCard(
                    icon: Icons.payments_outlined,
                    label: 'Estimated pay',
                    value: payCents == null
                        ? 'Set a rate'
                        : _formatMoney(payCents),
                    note: payCents == null
                        ? 'Add hourly pay from Edit.'
                        : '${member.rateLabel} · tracked time',
                  ),
                ],
              ),
              if (active.isNotEmpty) ...[
                const SizedBox(height: 12),
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.punch_clock_outlined),
                    title: const Text('On the clock now'),
                    subtitle: Text(
                      'Since ${_formatDateTime(active.first.clockInAt)} · '
                      '${_formatDuration(_shiftDuration(active.first, now))}',
                    ),
                  ),
                ),
              ],
              const Divider(height: 36),
              const SectionHeading(title: 'Shift history'),
              if (data.shifts.isEmpty)
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('No shifts recorded yet.'),
                )
              else
                ...data.shifts.map((shift) {
                  final duration = _shiftDuration(shift, now);
                  final shiftPay =
                      _estimatedPayCents(duration, member.hourlyRateCents);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_formatDateTime(shift.clockInAt)),
                    subtitle: Text(
                      shift.clockOutAt == null
                          ? 'In progress · ${_formatDuration(duration)}'
                          : '${_formatTime(shift.clockOutAt!)} · '
                              '${_formatDuration(duration)}',
                    ),
                    trailing:
                        shiftPay == null ? null : Text(_formatMoney(shiftPay)),
                  );
                }),
            ],
          );
        },
      ),
    );
  }
}

class StaffTicketsPage extends StatefulWidget {
  const StaffTicketsPage({
    super.key,
    required this.staffId,
    required this.staffName,
    this.database,
  });

  final String staffId;
  final String staffName;

  /// Supplied by tests; the app uses the shared database.
  final AppDatabase? database;

  @override
  State<StaffTicketsPage> createState() => _StaffTicketsPageState();
}

class _StaffTicketsPageState extends State<StaffTicketsPage> {
  late final AppDatabase _database = widget.database ?? AppDatabase.instance;
  late final Future<List<_StaffTicket>> _future =
      _readStaffTickets(_database, widget.staffId);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.staffName} · Tickets')),
      body: FutureBuilder<List<_StaffTicket>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final tickets = snapshot.data ?? const <_StaffTicket>[];
          if (tickets.isEmpty) {
            return const Center(
              child: Text('No tickets are assigned to this staff member yet.'),
            );
          }
          final open = tickets.where((ticket) => ticket.status.isActive).length;
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(label: Text('$open open')),
                  Chip(label: Text('${tickets.length} total')),
                ],
              ),
              const SizedBox(height: 16),
              ...tickets.map(
                (ticket) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    key: Key('staff-ticket-${ticket.id}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (context) =>
                            TicketDetailPage(ticketId: ticket.id),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${ticket.number} · ${ticket.deviceName}',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                              const SizedBox(width: 8),
                              TicketStatusChip(status: ticket.status),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(ticket.customerName),
                          const SizedBox(height: 2),
                          Text(
                            'Assigned: ${_reportKindsLabel(ticket.reports)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StaffStatCard extends StatelessWidget {
  const _StaffStatCard({
    required this.icon,
    required this.label,
    required this.value,
    this.note,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 210,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(height: 8),
              Text(label, style: theme.textTheme.bodySmall),
              const SizedBox(height: 2),
              Text(value, style: theme.textTheme.titleLarge),
              if (note != null) ...[
                const SizedBox(height: 4),
                Text(note!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TaxSettings extends StatefulWidget {
  const _TaxSettings({required this.database});

  final AppDatabase database;

  @override
  State<_TaxSettings> createState() => _TaxSettingsState();
}

class _TaxSettingsState extends State<_TaxSettings> {
  final _gstRateController = TextEditingController();
  final _pstRateController = TextEditingController();
  bool _gstEnabled = false;
  bool _pstEnabled = false;
  bool _loaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _gstRateController.dispose();
    _pstRateController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await widget.database.taxConfig();
    if (!mounted) return;
    setState(() {
      _gstEnabled = config.gstEnabled;
      _pstEnabled = config.pstEnabled;
      _gstRateController.text = _rateText(config.gstRateBp);
      _pstRateController.text = _rateText(config.pstRateBp);
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final gst = _parseRate(_gstRateController.text);
    final pst = _parseRate(_pstRateController.text);
    if (gst == null || pst == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter tax rates from 0% to 50%.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.database.setTaxConfig(
        TaxConfig(
          gstEnabled: _gstEnabled,
          gstRateBp: gst,
          pstEnabled: _pstEnabled,
          pstRateBp: pst,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sales tax saved.')),
      );
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save sales tax: $error')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static String _rateText(int rateBp) {
    final whole = rateBp ~/ 100;
    final fraction = rateBp % 100;
    if (fraction == 0) return '$whole';
    if (fraction % 10 == 0) return '$whole.${fraction ~/ 10}';
    return '$whole.${fraction.toString().padLeft(2, '0')}';
  }

  static int? _parseRate(String input) {
    final value = double.tryParse(input.trim());
    if (value == null || !value.isFinite || value < 0 || value > 50) {
      return null;
    }
    return (value * 100).round();
  }

  Widget _taxCard({
    required String label,
    required String description,
    required Key switchKey,
    required Key rateKey,
    required bool enabled,
    required ValueChanged<bool> onChanged,
    required TextEditingController rateController,
  }) {
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: switchKey,
            value: enabled,
            onChanged: _saving ? null : onChanged,
            title: Text(label),
            subtitle: Text(description),
            secondary: const Icon(Icons.percent),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: TextField(
              key: rateKey,
              controller: rateController,
              enabled: !_saving,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              decoration: InputDecoration(
                labelText: '$label rate',
                suffixText: '%',
                isDense: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading(title: 'Sales tax'),
        if (!_loaded)
          const LinearProgressIndicator()
        else ...[
          Text(
            'Invoices add the enabled taxes after discounts. GST defaults to '
            '5%; PST starts off at 7%.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          _taxCard(
            label: 'GST',
            description: 'Goods and services tax',
            switchKey: const Key('tax-gst-enabled'),
            rateKey: const Key('tax-gst-rate'),
            enabled: _gstEnabled,
            onChanged: (value) => setState(() => _gstEnabled = value),
            rateController: _gstRateController,
          ),
          const SizedBox(height: 8),
          _taxCard(
            label: 'PST',
            description: 'Provincial sales tax',
            switchKey: const Key('tax-pst-enabled'),
            rateKey: const Key('tax-pst-rate'),
            enabled: _pstEnabled,
            onChanged: (value) => setState(() => _pstEnabled = value),
            rateController: _pstRateController,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('tax-save'),
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save taxes'),
            ),
          ),
        ],
      ],
    );
  }
}

class _PaymentProcessorSettings extends StatefulWidget {
  const _PaymentProcessorSettings({required this.database});

  final AppDatabase database;

  @override
  State<_PaymentProcessorSettings> createState() =>
      _PaymentProcessorSettingsState();
}

class _PaymentProcessorSettingsState extends State<_PaymentProcessorSettings> {
  late final ProcessorConfigStore _store = ProcessorConfigStore(
    widget.database,
  );
  final Map<String, TextEditingController> _controllers = {};
  ProcessorKind _kind = ProcessorKind.manual;
  bool _hidden = true;

  @override
  void initState() {
    super.initState();
    _store.load().then((config) {
      if (!mounted) return;
      setState(() {
        _kind = config.kind;
        _fill(config.values);
      });
    });
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _controller(String key) =>
      _controllers.putIfAbsent(key, TextEditingController.new);

  void _fill(Map<String, String> values) {
    for (final field in _kind.fields) {
      _controller(field.key).text = values[field.key] ?? '';
    }
  }

  Future<void> _changeKind(ProcessorKind kind) async {
    final saved = await _store.load();
    if (!mounted) return;
    setState(() {
      _kind = kind;
      _fill(saved.kind == kind ? saved.values : const {});
    });
  }

  Future<void> _save() async {
    await _store.save(
      ProcessorConfig(
        kind: _kind,
        values: {
          for (final field in _kind.fields)
            field.key: _controller(field.key).text,
        },
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Payment processor saved.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading(title: 'Payment'),
        DropdownMenu<ProcessorKind>(
          key: const Key('payment-processor-kind'),
          label: const Text('Processor'),
          initialSelection: _kind,
          width: 320,
          dropdownMenuEntries: [
            for (final kind in ProcessorKind.values)
              DropdownMenuEntry(value: kind, label: kind.label),
          ],
          onSelected: (kind) {
            if (kind != null) _changeKind(kind);
          },
        ),
        if (_kind == ProcessorKind.manual)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Payments are taken outside the app and recorded at checkout.',
            ),
          )
        else ...[
          for (final field in _kind.fields)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TextField(
                key: Key('payment-processor-${field.key}'),
                controller: _controller(field.key),
                obscureText: field.secret && _hidden,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: field.label,
                  helperText: field.secret
                      ? 'Stored encrypted on this computer.'
                      : null,
                  suffixIcon: field.secret
                      ? IconButton(
                          tooltip: _hidden ? 'Show' : 'Hide',
                          onPressed: () => setState(() => _hidden = !_hidden),
                          icon: Icon(
                            _hidden ? Icons.visibility : Icons.visibility_off,
                          ),
                        )
                      : null,
                ),
              ),
            ),
          const SizedBox(height: 8),
          const Text(
            'Card payments through this processor are not available in this '
            'version yet.',
          ),
        ],
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const Key('save-payment-processor'),
            onPressed: _save,
            child: const Text('Save'),
          ),
        ),
        const SizedBox(height: 24),
        _ETransferSettings(database: widget.database),
      ],
    );
  }
}

class _UpdateSettings extends StatefulWidget {
  const _UpdateSettings();

  @override
  State<_UpdateSettings> createState() => _UpdateSettingsState();
}

class _UpdateSettingsState extends State<_UpdateSettings> {
  bool _checking = false;
  AppRelease? _release;
  String? _error;

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _error = null;
      _release = null;
    });
    try {
      final release = await fetchLatestRelease();
      if (mounted) setState(() => _release = release);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not check for updates: $error');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    final newer =
        release != null && isNewerVersion(appBuildVersion, release.version);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading(title: 'Updates'),
        const Text('Installed version $appBuildVersion'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('check-for-updates'),
              onPressed: _checking ? null : _check,
              icon: _checking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.system_update_alt),
              label: Text(_checking ? 'Checking…' : 'Check for updates'),
            ),
            if (newer)
              OutlinedButton.icon(
                key: const Key('download-update'),
                onPressed: () => openInBrowser(release.url),
                icon: const Icon(Icons.download),
                label: const Text('Open download page'),
              ),
          ],
        ),
        if (release != null) ...[
          const SizedBox(height: 8),
          Text(
            newer
                ? 'Update available: ${release.version}. Close the app, '
                    'download the zip and copy it over the install folder.'
                : 'You are up to date.',
            key: const Key('update-result'),
            style: TextStyle(
              color: newer ? theme.colorScheme.primary : Colors.green.shade700,
            ),
          ),
          if (newer && release.notes.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(release.notes.trim()),
            ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}

class _CloudSettings extends StatefulWidget {
  const _CloudSettings();

  @override
  State<_CloudSettings> createState() => _CloudSettingsState();
}

class _CloudSettingsState extends State<_CloudSettings> {
  NetworkSettings _settings = const NetworkSettings();
  final _address = TextEditingController();
  final _key = TextEditingController();
  final _port = TextEditingController();
  List<String> _addresses = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _address.dispose();
    _key.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = await NetworkSettings.load();
    final addresses = await localAddresses();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _address.text = settings.hostAddress;
      _key.text = settings.key;
      _port.text = '${settings.port}';
      _addresses = addresses;
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final port = int.tryParse(_port.text.trim());
    var key = _key.text.trim();
    if (port == null || port < 1024 || port > 65535) {
      _say('Enter a port from 1024 to 65535.');
      return;
    }
    if (_settings.mode == NetworkMode.host && key.isEmpty) {
      key = NetworkSettings.generateKey();
    }
    if (_settings.mode == NetworkMode.client &&
        (_address.text.trim().isEmpty || key.isEmpty)) {
      _say('Enter the host address and the shop key.');
      return;
    }
    final next = _settings.copyWith(
      port: port,
      key: key,
      hostAddress: _address.text.trim(),
    );
    await next.save();
    if (!mounted) return;
    setState(() {
      _settings = next;
      _key.text = key;
    });
    _say('Saved. Restart the app to apply.');
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text)),
      );

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final mode = _settings.mode;
    final port = int.tryParse(_port.text.trim()) ?? _settings.port;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading(title: 'Cloud Settings'),
        DropdownMenu<NetworkMode>(
          key: const Key('cloud-mode'),
          label: const Text('This PC'),
          initialSelection: mode,
          width: 320,
          dropdownMenuEntries: const [
            DropdownMenuEntry(
              value: NetworkMode.standalone,
              label: 'Standalone (own data)',
            ),
            DropdownMenuEntry(
              value: NetworkMode.host,
              label: 'Host (share data with the shop)',
            ),
            DropdownMenuEntry(
              value: NetworkMode.client,
              label: 'Connect to a host',
            ),
          ],
          onSelected: (value) {
            if (value == null) return;
            setState(() {
              _settings = _settings.copyWith(mode: value);
              if (value == NetworkMode.host && _key.text.trim().isEmpty) {
                _key.text = NetworkSettings.generateKey();
              }
            });
          },
        ),
        const SizedBox(height: 12),
        if (mode == NetworkMode.standalone)
          const Text('Work orders and everything else stay on this PC.')
        else if (mode == NetworkMode.host) ...[
          Text(
            activeHost != null
                ? 'Sharing now on port ${activeHost!.port} · '
                    '${activeHost!.clientCount} PC(s) connected.'
                : 'Not sharing yet. Save, then restart the app.',
            key: const Key('cloud-host-status'),
          ),
          if (hostStartError != null)
            Text(
              hostStartError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          const SizedBox(height: 8),
          Text(
            _addresses.isEmpty
                ? 'No network address found. Connect this PC to the shop '
                    'network.'
                : 'Other PCs connect to: '
                    '${_addresses.map((a) => '$a:$port').join('  or  ')}',
            key: const Key('cloud-host-addresses'),
          ),
          const SizedBox(height: 4),
          const Text(
            'This PC must stay on and running the app. Allow the app through '
            'the firewall on private networks when Windows asks.',
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('cloud-device-links'),
            onPressed: () => showDeviceLinksDialog(
              context,
              addresses: _addresses,
              port: _settings.port,
            ),
            icon: const Icon(Icons.phone_android),
            label: const Text('Phone Device Links'),
          ),
        ] else
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: TextField(
              key: const Key('cloud-host-address'),
              controller: _address,
              decoration: const InputDecoration(
                labelText: 'Host address (for example 192.168.1.20)',
                border: OutlineInputBorder(),
              ),
            ),
          ),
        if (mode != NetworkMode.standalone) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  key: const Key('cloud-key'),
                  controller: _key,
                  decoration: InputDecoration(
                    labelText: 'Shop key',
                    helperText: mode == NetworkMode.host
                        ? 'Type this on every PC that connects.'
                        : 'Copy it from the host PC.',
                    border: const OutlineInputBorder(),
                    suffixIcon: mode == NetworkMode.host
                        ? IconButton(
                            tooltip: 'New key',
                            onPressed: () => setState(
                              () => _key.text = NetworkSettings.generateKey(),
                            ),
                            icon: const Icon(Icons.refresh),
                          )
                        : null,
                  ),
                ),
              ),
              SizedBox(
                width: 120,
                child: TextField(
                  key: const Key('cloud-port'),
                  controller: _port,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Port',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        if (mode != NetworkMode.standalone)
          ExpansionTile(
            key: const Key('cloud-remote-help'),
            tilePadding: EdgeInsets.zero,
            title: const Text('Connect from outside the shop (Tailscale)'),
            childrenPadding: const EdgeInsets.only(bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                '1. Make a free account at tailscale.com and install Tailscale '
                'on the host PC and on each remote PC. Sign in to the same '
                'account on all of them.\n'
                '2. On the host PC, open Tailscale and copy its address (it '
                'starts with 100.). It is also listed above if found.\n'
                '3. On each remote PC, set this app to Client mode, enter '
                'that 100. address as the host address, and type the shop '
                'key.\n'
                '4. Keep the host PC on and running the app. Allow the app '
                'through the Windows firewall when asked.\n\n'
                'Tailscale encrypts the connection and nothing is opened to '
                'the public internet, so do not forward the port on your '
                'router.',
              ),
            ],
          ),
        const SizedBox(height: 4),
        FilledButton(
          key: const Key('cloud-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Changes apply the next time the app starts. Photos taken on a '
          'connected PC stay on that PC for now.',
        ),
      ],
    );
  }
}

class _ETransferSettings extends StatefulWidget {
  const _ETransferSettings({required this.database});

  final AppDatabase database;

  @override
  State<_ETransferSettings> createState() => _ETransferSettingsState();
}

class _ETransferSettingsState extends State<_ETransferSettings> {
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    loadETransferConfig(widget.database).then((config) {
      if (!mounted) return;
      _email.text = config.email;
      _password.text = config.password;
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await saveETransferConfig(
      widget.database,
      ETransferConfig(email: _email.text, password: _password.text),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('E-transfer details saved.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('E-transfer', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'Shown as a QR code when a customer pays by e-transfer. Leave the '
          'password empty if the account uses auto-deposit.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: 300,
              child: TextField(
                key: const Key('etransfer-email'),
                controller: _email,
                decoration: const InputDecoration(
                  labelText: 'Deposit email',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            SizedBox(
              width: 220,
              child: TextField(
                key: const Key('etransfer-password'),
                controller: _password,
                decoration: const InputDecoration(
                  labelText: 'Password (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            FilledButton(
              key: const Key('etransfer-save'),
              onPressed: _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ],
    );
  }
}

class _MarkupSettings extends StatefulWidget {
  const _MarkupSettings({required this.database});

  final AppDatabase database;

  @override
  State<_MarkupSettings> createState() => _MarkupSettingsState();
}

class _MarkupSettingsState extends State<_MarkupSettings> {
  final _partsMarkupController = TextEditingController();
  final _partsCostController = TextEditingController(text: '100.00');
  final _merchMarkupController = TextEditingController();
  final _merchCostController = TextEditingController(text: '100.00');
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _partsMarkupController.dispose();
    _partsCostController.dispose();
    _merchMarkupController.dispose();
    _merchCostController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final parts =
        await widget.database.markupPercent('parts_markup_percent', 35);
    final merch =
        await widget.database.markupPercent('merch_markup_percent', 45);
    if (!mounted) return;
    setState(() {
      _partsMarkupController.text = '$parts';
      _merchMarkupController.text = '$merch';
      _loaded = true;
    });
  }

  int? _priceCents(TextEditingController costController,
      TextEditingController markupController) {
    final cost = double.tryParse(costController.text.trim());
    final markup = int.tryParse(markupController.text.trim());
    if (cost == null ||
        !cost.isFinite ||
        cost < 0 ||
        markup == null ||
        markup < 0 ||
        markup > 500) {
      return null;
    }
    final costCents = (cost * 100).round();
    return (costCents * (100 + markup) + 50) ~/ 100;
  }

  Future<void> _save(String key, TextEditingController controller) async {
    final markup = int.tryParse(controller.text.trim());
    if (markup == null || markup < 0 || markup > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a markup from 0% to 500%.')),
      );
      return;
    }
    try {
      await widget.database.setMarkupPercent(key, markup);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Markup saved.')),
      );
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save markup: $error')),
      );
    }
  }

  Widget _calculator({
    required String title,
    required String keyPrefix,
    required String settingKey,
    required TextEditingController markupController,
    required TextEditingController costController,
  }) {
    final price = _priceCents(costController, markupController);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 150,
                  child: TextField(
                    key: Key('$keyPrefix-markup'),
                    controller: markupController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Markup',
                      suffixText: '%',
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                SizedBox(
                  width: 170,
                  child: TextField(
                    key: Key('$keyPrefix-cost'),
                    controller: costController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Example cost',
                      prefixText: '\$',
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                FilledButton.icon(
                  key: Key('$keyPrefix-save'),
                  onPressed: () => _save(settingKey, markupController),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              price == null
                  ? 'Enter a valid cost and markup.'
                  : 'Suggested retail: \$${(price / 100).toStringAsFixed(2)}',
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading(title: 'Pricing markups'),
        if (!_loaded)
          const LinearProgressIndicator()
        else ...[
          _calculator(
            title: 'Parts',
            keyPrefix: 'parts',
            settingKey: 'parts_markup_percent',
            markupController: _partsMarkupController,
            costController: _partsCostController,
          ),
          const SizedBox(height: 8),
          _calculator(
            title: 'Merch',
            keyPrefix: 'merch',
            settingKey: 'merch_markup_percent',
            markupController: _merchMarkupController,
            costController: _merchCostController,
          ),
        ],
      ],
    );
  }
}

class _StaffMember {
  const _StaffMember({
    required this.id,
    required this.name,
    required this.job,
    this.isActive = true,
    this.hourlyRateCents = 0,
    this.phone = '',
    this.email = '',
    this.address = '',
    this.username = '',
    this.passwordSalt = '',
    this.passwordHash = '',
  });

  final String id;
  final String name;
  final String job;
  final bool isActive;
  final int hourlyRateCents;
  final String phone;
  final String email;
  final String address;
  final String username;
  final String passwordSalt;
  final String passwordHash;

  bool get hasLogin => username.isNotEmpty && passwordHash.isNotEmpty;

  String get rateLabel => hourlyRateCents <= 0
      ? 'Pay not set'
      : '${_formatMoney(hourlyRateCents)}/hr';

  _StaffMember copyWith({
    String? name,
    String? job,
    bool? isActive,
    int? hourlyRateCents,
    String? phone,
    String? email,
    String? address,
    String? username,
    String? passwordSalt,
    String? passwordHash,
  }) =>
      _StaffMember(
        id: id,
        name: name ?? this.name,
        job: job ?? this.job,
        isActive: isActive ?? this.isActive,
        hourlyRateCents: hourlyRateCents ?? this.hourlyRateCents,
        phone: phone ?? this.phone,
        email: email ?? this.email,
        address: address ?? this.address,
        username: username ?? this.username,
        passwordSalt: passwordSalt ?? this.passwordSalt,
        passwordHash: passwordHash ?? this.passwordHash,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'job': job,
        'isActive': isActive,
        'hourlyRateCents': hourlyRateCents,
        'phone': phone,
        'email': email,
        'address': address,
        'username': username,
        'passwordSalt': passwordSalt,
        'passwordHash': passwordHash,
      };

  factory _StaffMember.fromJson(Map<String, dynamic> json) => _StaffMember(
        id: json['id'] as String,
        name: json['name'] as String,
        job: json['job'] as String,
        isActive: json['isActive'] as bool? ?? true,
        hourlyRateCents: (json['hourlyRateCents'] as num?)?.toInt() ?? 0,
        phone: json['phone'] as String? ?? '',
        email: json['email'] as String? ?? '',
        address: json['address'] as String? ?? '',
        username: json['username'] as String? ?? '',
        passwordSalt: json['passwordSalt'] as String? ?? '',
        passwordHash: json['passwordHash'] as String? ?? '',
      );
}

/// Shared contact and login inputs for the add and edit staff dialogs.
class _StaffDetailsForm {
  _StaffDetailsForm({_StaffMember? member, required this.takenUsernames})
      : phone = TextEditingController(text: member?.phone ?? ''),
        email = TextEditingController(text: member?.email ?? ''),
        address = TextEditingController(text: member?.address ?? ''),
        username = TextEditingController(text: member?.username ?? ''),
        hasPassword = member?.passwordHash.isNotEmpty ?? false;

  final TextEditingController phone;
  final TextEditingController email;
  final TextEditingController address;
  final TextEditingController username;
  final TextEditingController password = TextEditingController();
  final bool hasPassword;
  final Set<String> takenUsernames;

  void dispose() {
    phone.dispose();
    email.dispose();
    address.dispose();
    username.dispose();
    password.dispose();
  }

  /// An error message, or null when the details are acceptable.
  String? validate() {
    final user = username.text.trim();
    final pass = password.text;
    if (user.isNotEmpty && takenUsernames.contains(user.toLowerCase())) {
      return 'That username is already used by another staff member.';
    }
    if (user.contains(RegExp(r'\s'))) {
      return 'A username cannot contain spaces.';
    }
    if (user.isEmpty && (pass.isNotEmpty || hasPassword)) {
      return 'Enter a username for the login.';
    }
    if (user.isNotEmpty && pass.isEmpty && !hasPassword) {
      return 'Set a password for the login.';
    }
    if (pass.isNotEmpty && pass.length < StaffCredentials.minPasswordLength) {
      return 'Use a password of at least '
          '${StaffCredentials.minPasswordLength} characters.';
    }
    return null;
  }

  _StaffMember apply(_StaffMember base) {
    var salt = base.passwordSalt;
    var hash = base.passwordHash;
    final user = username.text.trim();
    if (user.isEmpty) {
      salt = '';
      hash = '';
    } else if (password.text.isNotEmpty) {
      salt = StaffCredentials.newSalt();
      hash = StaffCredentials.hash(password.text, salt);
    }
    return base.copyWith(
      phone: phone.text.trim(),
      email: email.text.trim(),
      address: address.text.trim(),
      username: user,
      passwordSalt: salt,
      passwordHash: hash,
    );
  }

  List<Widget> fields() => [
        const SizedBox(height: 16),
        TextField(
          key: const Key('staff-phone-field'),
          controller: phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Phone number'),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('staff-email-field'),
          controller: email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email'),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('staff-address-field'),
          controller: address,
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Address'),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('staff-username-field'),
          controller: username,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Username',
            helperText: 'Optional. Needed for this person to log in.',
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('staff-password-field'),
          controller: password,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: hasPassword ? 'New password' : 'Password',
            helperText: hasPassword
                ? 'Leave blank to keep the current password.'
                : null,
          ),
        ),
      ];
}

class _ClockSession {
  const _ClockSession({
    required this.id,
    required this.staffId,
    required this.name,
    required this.job,
    required this.clockInAt,
    this.clockOutAt,
  });

  final String id;
  final String staffId;
  final String name;
  final String job;
  final DateTime clockInAt;
  final DateTime? clockOutAt;

  _ClockSession copyWith({DateTime? clockOutAt}) => _ClockSession(
        id: id,
        staffId: staffId,
        name: name,
        job: job,
        clockInAt: clockInAt,
        clockOutAt: clockOutAt ?? this.clockOutAt,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'staffId': staffId,
        'name': name,
        'job': job,
        'clockInAt': clockInAt.toIso8601String(),
        'clockOutAt': clockOutAt?.toIso8601String(),
      };

  factory _ClockSession.fromJson(Map<String, dynamic> json) => _ClockSession(
        id: json['id'] as String,
        staffId: json['staffId'] as String,
        name: json['name'] as String,
        job: json['job'] as String,
        clockInAt: DateTime.parse(json['clockInAt'] as String),
        clockOutAt: json['clockOutAt'] == null
            ? null
            : DateTime.parse(json['clockOutAt'] as String),
      );
}

class _StaffHoursData {
  const _StaffHoursData({required this.member, required this.shifts});

  final _StaffMember? member;
  final List<_ClockSession> shifts;
}

class _StaffTicket {
  const _StaffTicket({
    required this.id,
    required this.number,
    required this.status,
    required this.customerName,
    required this.deviceName,
    required this.createdAt,
    required this.reports,
  });

  final int id;
  final String number;
  final TicketStatus status;
  final String customerName;
  final String deviceName;
  final DateTime createdAt;
  final Set<ReportKind> reports;
}

class _ClockData {
  const _ClockData({required this.staff, required this.sessions});

  final List<_StaffMember> staff;
  final List<_ClockSession> sessions;
}

Future<List<_StaffMember>> _readStaff(AppDatabase database) async {
  final row = await (database.select(database.settings)
        ..where((setting) => setting.key.equals('staff_roster')))
      .getSingleOrNull();
  if (row == null) return [];
  final items = jsonDecode(row.value) as List<dynamic>;
  return items
      .map((item) => _StaffMember.fromJson(item as Map<String, dynamic>))
      .toList();
}

Future<List<_ClockSession>> _readSessions(AppDatabase database) async {
  final row = await (database.select(database.settings)
        ..where((setting) => setting.key.equals('staff_clock_sessions')))
      .getSingleOrNull();
  if (row == null) return [];
  final items = jsonDecode(row.value) as List<dynamic>;
  return items
      .map((item) => _ClockSession.fromJson(item as Map<String, dynamic>))
      .toList();
}

Future<List<_StaffTicket>> _readStaffTickets(
  AppDatabase database,
  String staffId,
) async {
  final assignments = <int, Set<ReportKind>>{};
  final pattern = RegExp(r'^ticket_staff_(\d+)_(intake|technical|client)$');
  final rows = await (database.select(database.settings)
        ..where((setting) => setting.key.like('ticket_staff_%')))
      .get();
  for (final row in rows) {
    if (row.value != staffId) continue;
    final match = pattern.firstMatch(row.key);
    if (match == null) continue;
    final ticketId = int.tryParse(match.group(1)!);
    if (ticketId == null) continue;
    ReportKind? reportKind;
    for (final kind in ReportKind.values) {
      if (kind.name == match.group(2)) reportKind = kind;
    }
    if (reportKind == null) continue;
    assignments.putIfAbsent(ticketId, () => <ReportKind>{}).add(reportKind);
  }
  if (assignments.isEmpty) return const [];

  final query = database.select(database.tickets).join([
    drift.innerJoin(
      database.customers,
      database.customers.id.equalsExp(database.tickets.customerId),
    ),
    drift.leftOuterJoin(
      database.deviceModels,
      database.deviceModels.id.equalsExp(database.tickets.deviceModelId),
    ),
  ])
    ..where(database.tickets.id.isIn(assignments.keys));
  final ticketRows = await query.get();

  final tickets = [
    for (final row in ticketRows)
      _StaffTicket(
        id: row.readTable(database.tickets).id,
        number: row.readTable(database.tickets).number,
        status: row.readTable(database.tickets).status,
        customerName: row.readTable(database.customers).name,
        deviceName: row.readTableOrNull(database.deviceModels)?.name ??
            row.readTable(database.tickets).deviceName ??
            'Unlisted device',
        createdAt: row.readTable(database.tickets).createdAt,
        reports: assignments[row.readTable(database.tickets).id] ??
            const <ReportKind>{},
      ),
  ];
  tickets.sort((a, b) {
    if (a.status.isActive != b.status.isActive) {
      return a.status.isActive ? -1 : 1;
    }
    return b.createdAt.compareTo(a.createdAt);
  });
  return tickets;
}

Future<void> _writeJsonSetting(
  AppDatabase database,
  String key,
  Object value,
) async {
  await database.into(database.settings).insertOnConflictUpdate(
        SettingsCompanion.insert(key: key, value: jsonEncode(value)),
      );
}

int? _parseHourlyRateCents(String text) {
  final cleaned = text.trim().replaceAll('\$', '').replaceAll(',', '');
  if (cleaned.isEmpty) return 0;
  final value = double.tryParse(cleaned);
  if (value == null || !value.isFinite || value < 0 || value > 100000) {
    return null;
  }
  return (value * 100).round();
}

String _formatMoney(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

String _formatDuration(Duration duration) {
  if (duration.inSeconds < 60) return '${duration.inSeconds}s';
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  if (hours == 0) return '${minutes}m';
  return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
}

Duration _shiftDuration(_ClockSession session, DateTime now) {
  final duration = (session.clockOutAt ?? now).difference(session.clockInAt);
  return duration.isNegative ? Duration.zero : duration;
}

int? _estimatedPayCents(Duration duration, int hourlyRateCents) {
  if (hourlyRateCents <= 0) return null;
  return (duration.inSeconds * hourlyRateCents / 3600).round();
}

String _reportKindLabel(ReportKind kind) => switch (kind) {
      ReportKind.intake => 'Intake',
      ReportKind.technical => 'Technical',
      ReportKind.client => 'Client',
    };

String _reportKindsLabel(Set<ReportKind> kinds) =>
    ReportKind.values.where(kinds.contains).map(_reportKindLabel).join(', ');

String _formatTime(DateTime dateTime) {
  final hour = dateTime.hour % 12 == 0 ? 12 : dateTime.hour % 12;
  final minute = dateTime.minute.toString().padLeft(2, '0');
  final period = dateTime.hour < 12 ? 'AM' : 'PM';
  return '$hour:$minute $period';
}

String _formatDateTime(DateTime dateTime) {
  final local = dateTime.toLocal();
  final date = '${local.month}/${local.day}/${local.year}';
  return '$date ${_formatTime(local)}';
}
