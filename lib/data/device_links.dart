import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'database.dart';

/// A permanent link that ties one phone to one employee.
class DeviceLink {
  const DeviceLink({
    required this.id,
    required this.staffId,
    required this.staffName,
    required this.tokenHash,
    required this.createdAt,
  });

  final String id;
  final String staffId;
  final String staffName;
  final String tokenHash;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
        'id': id,
        'staffId': staffId,
        'staffName': staffName,
        'tokenHash': tokenHash,
        'createdAt': createdAt.toIso8601String(),
      };

  static DeviceLink fromJson(Map<String, Object?> json) => DeviceLink(
        id: json['id'] as String,
        staffId: json['staffId'] as String,
        staffName: json['staffName'] as String? ?? '',
        tokenHash: json['tokenHash'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}

const _linksKey = 'device_links';
const _linkScheme = 'peaksfix';

String hashDeviceToken(String token) =>
    sha256.convert(utf8.encode(token)).toString();

String newDeviceToken() {
  final random = Random.secure();
  return List.generate(
    32,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// The text an employee pastes on their phone.
String buildDeviceLink({
  required String host,
  required int port,
  required String token,
  required String staffId,
  required String staffName,
}) =>
    Uri(
      scheme: _linkScheme,
      host: 'link',
      queryParameters: {
        'h': host,
        'p': '$port',
        't': token,
        's': staffId,
        'n': staffName,
      },
    ).toString();

class ParsedDeviceLink {
  const ParsedDeviceLink({
    required this.host,
    required this.port,
    required this.token,
    required this.staffId,
    required this.staffName,
  });

  final String host;
  final int port;
  final String token;
  final String staffId;
  final String staffName;
}

ParsedDeviceLink? parseDeviceLink(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || uri.scheme != _linkScheme) return null;
  final host = uri.queryParameters['h'] ?? '';
  final port = int.tryParse(uri.queryParameters['p'] ?? '');
  final token = uri.queryParameters['t'] ?? '';
  final staffId = uri.queryParameters['s'] ?? '';
  if (host.isEmpty || port == null || token.isEmpty || staffId.isEmpty) {
    return null;
  }
  return ParsedDeviceLink(
    host: host,
    port: port,
    token: token,
    staffId: staffId,
    staffName: uri.queryParameters['n'] ?? '',
  );
}

List<DeviceLink> decodeDeviceLinks(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    return [
      for (final item in jsonDecode(raw) as List<dynamic>)
        DeviceLink.fromJson((item as Map).cast<String, Object?>()),
    ];
  } catch (_) {
    return const [];
  }
}

extension DeviceLinks on AppDatabase {
  Future<List<DeviceLink>> loadDeviceLinks() async =>
      decodeDeviceLinks(await readSetting(_linksKey, '[]'));

  Future<void> _saveDeviceLinks(List<DeviceLink> links) => writeSetting(
        _linksKey,
        jsonEncode([for (final link in links) link.toJson()]),
      );

  /// Makes a new link for [staffId] and returns the raw token. Only its hash
  /// is kept, so the link must be copied now.
  Future<String> createDeviceLink({
    required String staffId,
    required String staffName,
  }) async {
    final token = newDeviceToken();
    final links = await loadDeviceLinks();
    await _saveDeviceLinks([
      ...links,
      DeviceLink(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        staffId: staffId,
        staffName: staffName,
        tokenHash: hashDeviceToken(token),
        createdAt: DateTime.now(),
      ),
    ]);
    return token;
  }

  Future<void> revokeDeviceLink(String id) async {
    final links = await loadDeviceLinks();
    await _saveDeviceLinks([
      for (final link in links)
        if (link.id != id) link,
    ]);
  }

  /// The link a presented token belongs to, or null when it is unknown or was
  /// revoked.
  Future<DeviceLink?> deviceLinkForToken(String token) async {
    if (token.isEmpty) return null;
    final hash = hashDeviceToken(token);
    for (final link in await loadDeviceLinks()) {
      if (link.tokenHash == hash) return link;
    }
    return null;
  }
}
