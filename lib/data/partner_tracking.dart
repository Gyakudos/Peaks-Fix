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
