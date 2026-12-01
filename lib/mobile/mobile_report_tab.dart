import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/database.dart';
import '../data/tickets_repository.dart';
import 'host_photos.dart';

/// The bench log from the desktop Technical Report: notes and photos in the
/// order they were inspected, with photos attachable to a note.
class MobileReportTab extends StatefulWidget {
  const MobileReportTab({
    super.key,
    required this.ticketId,
    required this.repository,
    required this.photos,
  });

  final int ticketId;
  final TicketsRepository repository;
  final HostPhotos photos;

  @override
  State<MobileReportTab> createState() => _MobileReportTabState();
}

class _MobileReportTabState extends State<MobileReportTab> {
  final _picker = ImagePicker();
  bool _busy = false;
  bool _draft = false;

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _run(Future<void> Function() action, String failure) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _say('$failure: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPhoto({int? parentEntryId}) async {
    final shot = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 2200,
      imageQuality: 85,
    );
    if (shot == null) return;
    await _run(
      () async => widget.photos.upload(
        ticketId: widget.ticketId,
        target: 'technical',
        number: parentEntryId,
        bytes: await shot.readAsBytes(),
        extension: 'jpg',
      ),
      "Couldn't upload the photo",
    );
  }

  Future<String?> _askText({
    required String title,
    required String initial,
    int minLines = 1,
  }) async {
    final controller = TextEditingController(text: initial);
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('mobile-report-field'),
          controller: controller,
          autofocus: true,
          minLines: minLines,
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
    return saved;
  }

  Future<void> _editNote(TechnicalReportBlock block) async {
    final text = await _askText(
      title: 'Bench note',
      initial: block.text ?? '',
      minLines: 3,
    );
    if (text == null) return;
    await _run(
      () => widget.repository.updateTechnicalEntry(
        ticketId: widget.ticketId,
        entryId: block.id,
        kind: TechnicalEntryKind.note,
        text: text,
      ),
      "Couldn't save the note",
    );
  }

  Future<void> _editCaption(TechnicalReportBlock block) async {
    final caption = await _askText(
      title: 'Caption',
      initial: block.caption ?? '',
    );
    if (caption == null) return;
    await _run(
      () => widget.repository.updateTechnicalEntry(
        ticketId: widget.ticketId,
        entryId: block.id,
        kind: TechnicalEntryKind.photo,
        caption: caption,
      ),
      "Couldn't save the caption",
    );
  }

  Future<void> _delete(TechnicalReportBlock block, String what) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove this $what?'),
        content: const Text(
          'It will also be removed from the client draft unless that copy '
          'has already been edited.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(
      () => widget.repository.deleteTechnicalEntry(widget.ticketId, block.id),
      "Couldn't remove it",
    );
  }

  Widget _image(String? path, {double size = 96}) {
    if (path == null) {
      return SizedBox(
          width: size, height: size, child: const Icon(Icons.image));
    }
    return Image.network(
      widget.photos.urlFor(path),
      headers: widget.photos.headers,
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) =>
          SizedBox(width: size, height: size, child: const Icon(Icons.image)),
    );
  }

  Widget _photoTile(TechnicalReportBlock photo) {
    final caption = (photo.caption ?? '').trim();
    return SizedBox(
      width: 120,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              _image(photo.photoPath, size: 120),
              Positioned(
                top: 0,
                right: 0,
                child: IconButton.filledTonal(
                  tooltip: 'Remove photo',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _delete(photo, 'photo'),
                ),
              ),
            ],
          ),
          InkWell(
            onTap: () => _editCaption(photo),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                caption.isEmpty ? 'Add caption' : caption,
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: caption.isEmpty ? FontStyle.italic : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _noteCard(
    TechnicalReportBlock note,
    List<TechnicalReportBlock> photos,
  ) {
    final text = (note.text ?? '').trim();
    return Card(
      key: ValueKey('mobile-report-note-${note.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.notes, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('Bench note')),
                IconButton(
                  tooltip: 'Edit note',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _editNote(note),
                ),
                IconButton(
                  tooltip: 'Remove note',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(note, 'note'),
                ),
              ],
            ),
            InkWell(
              onTap: () => _editNote(note),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  text.isEmpty
                      ? 'Tap to write the observation or result'
                      : text,
                  style: text.isEmpty
                      ? const TextStyle(fontStyle: FontStyle.italic)
                      : null,
                ),
              ),
            ),
            if (photos.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final p in photos) _photoTile(p)],
              ),
            ],
            TextButton.icon(
              onPressed: _busy ? null : () => _addPhoto(parentEntryId: note.id),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Attach photo'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Bench log')),
              ButtonSegment(value: true, label: Text('Client draft')),
            ],
            selected: {_draft},
            onSelectionChanged: (v) => setState(() => _draft = v.first),
          ),
        ),
        Expanded(
          child: _draft
              ? _ClientDraft(
                  ticketId: widget.ticketId,
                  repository: widget.repository,
                  image: _image,
                )
              : _benchLog(context),
        ),
      ],
    );
  }

  Widget _benchLog(BuildContext context) {
    return StreamBuilder<List<TechnicalReportBlock>>(
      stream: widget.repository.watchTechnicalEntries(widget.ticketId),
      builder: (context, snapshot) {
        final entries = snapshot.data ?? const <TechnicalReportBlock>[];
        final byParent = <int, List<TechnicalReportBlock>>{};
        for (final e in entries) {
          final parent = e.parentEntryId;
          if (e.kind == TechnicalEntryKind.photo && parent != null) {
            byParent.putIfAbsent(parent, () => []).add(e);
          }
        }
        final topLevel = [
          for (final e in entries)
            if (e.kind == TechnicalEntryKind.note || e.parentEntryId == null) e,
        ];
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              'Bench log',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'Add notes and photos in the order you inspect the device. '
              'Everything starts in the client report draft for review.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_busy) const LinearProgressIndicator(),
            if (snapshot.hasError)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Could not load the technical report.'),
              )
            else if (entries.isEmpty &&
                snapshot.connectionState != ConnectionState.waiting)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No bench notes or photos yet.'),
              ),
            for (final e in topLevel)
              if (e.kind == TechnicalEntryKind.note)
                _noteCard(e, byParent[e.id] ?? const [])
              else
                Card(
                  key: ValueKey('mobile-report-photo-${e.id}'),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: _photoTile(e),
                  ),
                ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('mobile-add-note'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            () => widget.repository.addTechnicalNote(
                              widget.ticketId,
                            ),
                            "Couldn't add the note",
                          ),
                  icon: const Icon(Icons.note_add_outlined),
                  label: const Text('Add note'),
                ),
                OutlinedButton.icon(
                  key: const Key('mobile-add-photo'),
                  onPressed: _busy ? null : () => _addPhoto(),
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: const Text('Add photo'),
                ),
                OutlinedButton.icon(
                  key: const Key('mobile-parts-invoice'),
                  onPressed: () =>
                      DefaultTabController.maybeOf(context)?.animateTo(3),
                  icon: const Icon(Icons.memory_outlined),
                  label: const Text('Parts Invoice'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _ClientDraft extends StatelessWidget {
  const _ClientDraft({
    required this.ticketId,
    required this.repository,
    required this.image,
  });

  final int ticketId;
  final TicketsRepository repository;
  final Widget Function(String? path, {double size}) image;

  Future<void> _edit(BuildContext context, ClientReportBlock e) async {
    final isNote = e.kind == TechnicalEntryKind.note;
    final controller = TextEditingController(
      text: (isNote ? e.text : e.caption) ?? '',
    );
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isNote ? 'Client note' : 'Photo caption'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: isNote ? 3 : 1,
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
    await repository.updateClientReportEntry(
      entryId: e.id,
      kind: e.kind,
      text: isNote ? saved : null,
      caption: isNote ? null : saved,
    );
  }

  Widget _entry(BuildContext context, ClientReportBlock e) {
    final isNote = e.kind == TechnicalEntryKind.note;
    final text = ((isNote ? e.text : e.caption) ?? '').trim();
    return Card(
      key: ValueKey('mobile-client-entry-${e.id}'),
      margin: EdgeInsets.only(
        top: 8,
        left: !isNote && e.parentSourceEntryId != null ? 24 : 0,
      ),
      child: ListTile(
        leading:
            isNote ? const Icon(Icons.notes) : image(e.photoPath, size: 56),
        title: Text(
          text.isEmpty ? (isNote ? '(empty note)' : '(no caption)') : text,
          style: e.included
              ? null
              : const TextStyle(decoration: TextDecoration.lineThrough),
        ),
        subtitle: Text(e.included ? 'Shown to client' : 'Hidden from client'),
        trailing: Switch(
          value: e.included,
          onChanged: (v) => repository.updateClientReportEntry(
            entryId: e.id,
            kind: e.kind,
            included: v,
          ),
        ),
        onTap: () => _edit(context, e),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ClientReportBlock>>(
      stream: repository.watchClientReportEntries(ticketId),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Could not load the client draft.'));
        }
        final entries = snapshot.data ?? const <ClientReportBlock>[];
        final byParent = <int, List<ClientReportBlock>>{};
        for (final e in entries) {
          final parent = e.parentSourceEntryId;
          if (e.kind == TechnicalEntryKind.photo && parent != null) {
            byParent.putIfAbsent(parent, () => []).add(e);
          }
        }
        final topLevel = [
          for (final e in entries)
            if (e.kind == TechnicalEntryKind.note ||
                e.parentSourceEntryId == null)
              e,
        ];
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              'Editable client draft',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'Bench notes and photos sync here. Tap an entry to reword it; '
              'use the switch to hide it from the client.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (entries.isEmpty &&
                snapshot.connectionState != ConnectionState.waiting)
              const Padding(
                padding: EdgeInsets.all(16),
                child:
                    Text('The draft fills as you add bench notes and photos.'),
              ),
            for (final e in topLevel) ...[
              _entry(context, e),
              if (e.kind == TechnicalEntryKind.note && e.sourceEntryId != null)
                for (final p in byParent[e.sourceEntryId!] ?? const [])
                  _entry(context, p),
            ],
          ],
        );
      },
    );
  }
}
