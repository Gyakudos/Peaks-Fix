import 'dart:convert';

import 'database.dart';

/// A short code for a console or device line, used in partner tracking
/// numbers: tag `OGX` gives `PFOGX-000001`.
class PartnerTag {
  const PartnerTag({required this.code, required this.label});

  final String code;
  final String label;

  Map<String, Object?> toJson() => {'code': code, 'label': label};

  static PartnerTag fromJson(Map<String, Object?> json) => PartnerTag(
        code: json['code'] as String? ?? '',
        label: json['label'] as String? ?? '',
      );
}

const _tagsKey = 'partner_tags';
const _numbersKey = 'partner_tracking';
const _seqKey = 'partner_tracking_seq';

/// Upper-cases and strips anything but letters and digits; at most 5 long.
String cleanTagCode(String raw) {
  final cleaned = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  return cleaned.length > 5 ? cleaned.substring(0, 5) : cleaned;
}

String trackingNumberFor(String code, int sequence) =>
    'PF$code-${sequence.toString().padLeft(6, '0')}';

Future<List<PartnerTag>> loadPartnerTags(AppDatabase database) async {
  try {
    final decoded = jsonDecode(await database.readSetting(_tagsKey, '[]'));
    return [
      for (final item in decoded as List<dynamic>)
        PartnerTag.fromJson((item as Map).cast<String, Object?>()),
    ]..sort((a, b) => a.code.compareTo(b.code));
  } catch (_) {
    return const [];
  }
}

Future<void> savePartnerTags(AppDatabase database, List<PartnerTag> tags) =>
    database.writeSetting(
      _tagsKey,
      jsonEncode([for (final tag in tags) tag.toJson()]),
    );

/// Planned resale of a partner unit: expected price and what's included.
class PartnerResale {
  const PartnerResale({this.priceCents = 0, this.note = ''});

  final int priceCents;
  final String note;
}

const _resaleKey = 'partner_resale';

Future<PartnerResale> loadPartnerResale(
  AppDatabase database,
  int ticketId,
) async {
  try {
    final decoded = jsonDecode(await database.readSetting(_resaleKey, '{}'));
    final item = (decoded as Map)['$ticketId'] as Map?;
    if (item == null) return const PartnerResale();
    return PartnerResale(
      priceCents: (item['priceCents'] as num?)?.toInt() ?? 0,
      note: item['note'] as String? ?? '',
    );
  } catch (_) {
    return const PartnerResale();
  }
}

Future<void> savePartnerResale(
  AppDatabase database,
  int ticketId,
  PartnerResale resale,
) async {
  Map<String, Object?> all;
  try {
    all = (jsonDecode(await database.readSetting(_resaleKey, '{}')) as Map)
        .cast<String, Object?>();
  } catch (_) {
    all = {};
  }
  all['$ticketId'] = {'priceCents': resale.priceCents, 'note': resale.note};
  await database.writeSetting(_resaleKey, jsonEncode(all));
}

/// Merch taken straight out of stock for a partner unit; never billed.
class PartnerMerchLine {
  const PartnerMerchLine({
    required this.itemId,
    required this.name,
    required this.quantity,
    this.costCents = 0,
  });

  final int itemId;
  final String name;
  final int quantity;
  final int costCents;

  Map<String, Object?> toJson() => {
        'itemId': itemId,
        'name': name,
        'quantity': quantity,
        'costCents': costCents,
      };
}

const _merchKey = 'partner_merch';

Future<Map<String, Object?>> _readMerchAll(AppDatabase database) async {
  try {
    return (jsonDecode(await database.readSetting(_merchKey, '{}')) as Map)
        .cast<String, Object?>();
  } catch (_) {
    return {};
  }
}

Future<List<PartnerMerchLine>> loadPartnerMerch(
  AppDatabase database,
  int ticketId,
) async {
  final all = await _readMerchAll(database);
  final list = all['$ticketId'];
  if (list is! List) return const [];
  return [
    for (final raw in list.whereType<Map>())
      PartnerMerchLine(
        itemId: (raw['itemId'] as num?)?.toInt() ?? 0,
        name: '${raw['name'] ?? ''}',
        quantity: (raw['quantity'] as num?)?.toInt() ?? 1,
        costCents: (raw['costCents'] as num?)?.toInt() ?? 0,
      ),
  ];
}

Future<void> savePartnerMerch(
  AppDatabase database,
  int ticketId,
  List<PartnerMerchLine> lines,
) async {
  final all = await _readMerchAll(database);
  all['$ticketId'] = [for (final l in lines) l.toJson()];
  await database.writeSetting(_merchKey, jsonEncode(all));
}

/// Tracking numbers by ticket id.
Future<Map<int, String>> loadTrackingNumbers(AppDatabase database) async {
  try {
    final decoded = jsonDecode(await database.readSetting(_numbersKey, '{}'));
    return {
      for (final entry in (decoded as Map).entries)
        int.parse(entry.key as String): entry.value as String,
    };
  } catch (_) {
    return {};
  }
}

/// Gives [ticketId] the next number for [code] (per-tag counter, never
/// reused). A ticket that already has a number keeps it.
Future<String> assignTrackingNumber(
  AppDatabase database, {
  required int ticketId,
  required String code,
}) async {
  final numbers = Map<int, String>.of(await loadTrackingNumbers(database));
  final existing = numbers[ticketId];
  if (existing != null) return existing;
  final seqs = <String, int>{};
  try {
    final decoded = jsonDecode(await database.readSetting(_seqKey, '{}'));
    for (final entry in (decoded as Map).entries) {
      seqs[entry.key as String] = (entry.value as num).toInt();
    }
  } catch (_) {}
  final next = (seqs[code] ?? 0) + 1;
  seqs[code] = next;
  final number = trackingNumberFor(code, next);
  numbers[ticketId] = number;
  await database.writeSetting(_seqKey, jsonEncode(seqs));
  await database.writeSetting(
    _numbersKey,
    jsonEncode({for (final e in numbers.entries) '${e.key}': e.value}),
  );
  return number;
}
