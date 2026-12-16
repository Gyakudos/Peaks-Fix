import 'dart:convert';

import 'database.dart';

/// A short code for a console or device line, used in partner tracking
/// numbers: tag `OGX` gives `PFOGX-000001`.
///
/// A tag can also carry the unit's [recommendedPriceCents] and the parts that
/// make up a [kitItems] full kit, e.g. an `NTR1` at $100 with a charger and
/// the console itself.
class PartnerTag {
  const PartnerTag({
    required this.code,
    required this.label,
    this.recommendedPriceCents = 0,
    this.kitItems = const [],
  });

  final String code;
  final String label;
  final int recommendedPriceCents;
  final List<String> kitItems;

  Map<String, Object?> toJson() => {
        'code': code,
        'label': label,
        'recommendedPriceCents': recommendedPriceCents,
        'kitItems': kitItems,
      };

  static PartnerTag fromJson(Map<String, Object?> json) => PartnerTag(
        code: json['code'] as String? ?? '',
        label: json['label'] as String? ?? '',
        recommendedPriceCents:
            (json['recommendedPriceCents'] as num?)?.toInt() ?? 0,
        kitItems: [
          for (final item in (json['kitItems'] as List?) ?? const [])
            if ('$item'.trim().isNotEmpty) '$item'.trim(),
        ],
      );
}

/// The tag whose tracking number is [trackingNumber], e.g. `PFNTR1-000001`
/// belongs to the `NTR1` tag.
PartnerTag? partnerTagForTracking(
  List<PartnerTag> tags,
  String? trackingNumber,
) {
  if (trackingNumber == null) return null;
  for (final tag in tags) {
    if (trackingNumber.startsWith('PF${tag.code}-')) return tag;
  }
  return null;
}

/// True when [included] covers every item the tag says a full kit needs.
bool isFullKit(PartnerTag? tag, Iterable<String> included) {
  if (tag == null || tag.kitItems.isEmpty) return false;
  final present = {for (final item in included) item.toLowerCase()};
  return tag.kitItems.every((item) => present.contains(item.toLowerCase()));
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
  const PartnerResale({
    this.priceCents = 0,
    this.note = '',
    this.kitItems,
  });

  final int priceCents;
  final String note;

  /// Kit parts recorded for this unit. Null means the kit was never tracked,
  /// so the tag's full kit is assumed; an empty list means none were included.
  final List<String>? kitItems;

  List<String> kitItemsFor(PartnerTag? tag) =>
      kitItems ?? tag?.kitItems ?? const [];
}

const _resaleKey = 'partner_resale';

PartnerResale _resaleFromJson(Map item) {
  final rawKit = item['kitItems'];
  return PartnerResale(
    priceCents: (item['priceCents'] as num?)?.toInt() ?? 0,
    note: item['note'] as String? ?? '',
    kitItems: rawKit is List
        ? [
            for (final value in rawKit)
              if ('$value'.trim().isNotEmpty) '$value'.trim(),
          ]
        : null,
  );
}

Future<PartnerResale> loadPartnerResale(
  AppDatabase database,
  int ticketId,
) async {
  try {
    final decoded = jsonDecode(await database.readSetting(_resaleKey, '{}'));
    final item = (decoded as Map)['$ticketId'] as Map?;
    if (item == null) return const PartnerResale();
    return _resaleFromJson(item);
  } catch (_) {
    return const PartnerResale();
  }
}

/// Live resale settings for [ticketId], so the partner panel updates as soon
/// as Report 3 saves a new price.
Stream<PartnerResale> watchPartnerResale(
  AppDatabase database,
  int ticketId,
) {
  return database.select(database.settings).watch().map((rows) {
    for (final row in rows) {
      if (row.key != _resaleKey) continue;
      try {
        final item = (jsonDecode(row.value) as Map)['$ticketId'] as Map?;
        if (item == null) return const PartnerResale();
        return _resaleFromJson(item);
      } catch (_) {
        return const PartnerResale();
      }
    }
    return const PartnerResale();
  });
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
  all['$ticketId'] = {
    'priceCents': resale.priceCents,
    'note': resale.note,
    if (resale.kitItems != null) 'kitItems': resale.kitItems,
  };
  await database.writeSetting(_resaleKey, jsonEncode(all));
}

/// Every partner unit's planned resale, by ticket id, in one read for the
/// Retail list.
Future<Map<int, PartnerResale>> loadPartnerResales(
  AppDatabase database,
) async {
  try {
    final decoded = jsonDecode(await database.readSetting(_resaleKey, '{}'));
    final result = <int, PartnerResale>{};
    for (final entry in (decoded as Map).entries) {
      final id = int.tryParse('${entry.key}');
      final item = entry.value;
      if (id == null || item is! Map) continue;
      result[id] = _resaleFromJson(item);
    }
    return result;
  } catch (_) {
    return {};
  }
}

/// A partner unit that has been sold from the Retail tab.
class PartnerRetailSale {
  const PartnerRetailSale({
    required this.priceCents,
    required this.soldAt,
    this.saleTicketId,
    this.buyerName = '',
  });

  final int priceCents;
  final DateTime soldAt;

  /// The paid quick-sale ticket that recorded the money.
  final int? saleTicketId;
  final String buyerName;

  Map<String, Object?> toJson() => {
        'priceCents': priceCents,
        'soldAt': soldAt.toIso8601String(),
        if (saleTicketId != null) 'saleTicketId': saleTicketId,
        'buyerName': buyerName,
      };

  static PartnerRetailSale? fromJson(Map<String, Object?> json) {
    final soldAt = DateTime.tryParse('${json['soldAt'] ?? ''}');
    if (soldAt == null) return null;
    return PartnerRetailSale(
      priceCents: (json['priceCents'] as num?)?.toInt() ?? 0,
      soldAt: soldAt,
      saleTicketId: (json['saleTicketId'] as num?)?.toInt(),
      buyerName: '${json['buyerName'] ?? ''}',
    );
  }
}

const _retailSalesKey = 'partner_retail_sales';

/// Sold partner units, by ticket id.
Future<Map<int, PartnerRetailSale>> loadPartnerRetailSales(
  AppDatabase database,
) async {
  try {
    final decoded =
        jsonDecode(await database.readSetting(_retailSalesKey, '{}'));
    final result = <int, PartnerRetailSale>{};
    for (final entry in (decoded as Map).entries) {
      final id = int.tryParse('${entry.key}');
      final item = entry.value;
      if (id == null || item is! Map) continue;
      final sale = PartnerRetailSale.fromJson(item.cast<String, Object?>());
      if (sale != null) result[id] = sale;
    }
    return result;
  } catch (_) {
    return {};
  }
}

/// Marks a partner unit sold, keeping the price the buyer paid and the
/// quick-sale ticket that recorded it.
Future<void> savePartnerRetailSale(
  AppDatabase database,
  int ticketId,
  PartnerRetailSale sale,
) async {
  final all = await loadPartnerRetailSales(database);
  all[ticketId] = sale;
  await database.writeSetting(
    _retailSalesKey,
    jsonEncode({
      for (final entry in all.entries) '${entry.key}': entry.value.toJson(),
    }),
  );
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
