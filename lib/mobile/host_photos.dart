import 'dart:io';
import 'dart:typed_data';

import '../data/shop_network.dart';

/// Talks to the host's photo endpoints. A phone can't read the host's photo
/// folder, so pictures are uploaded and fetched over HTTP.
class HostPhotos {
  HostPhotos(this.settings);

  final NetworkSettings settings;

  Map<String, String> get headers => {'x-shop-token': settings.deviceToken};

  Uri _uri(String path, [Map<String, String>? query]) => Uri(
        scheme: 'http',
        host: settings.hostAddress,
        port: settings.port,
        path: path,
        queryParameters: query,
      );

  /// Where to fetch a stored photo from.
  String urlFor(String photoPath) =>
      _uri('/photo', {'path': photoPath}).toString();

  /// Uploads a picture. [target] is `slot` (checklist photo, [number] is the
  /// slot's order) or `technical` ([number] is an optional parent entry).
  Future<void> upload({
    required int ticketId,
    required String target,
    required Uint8List bytes,
    required String extension,
    int? number,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(
        _uri('/photo/$ticketId', {
          'target': target,
          'ext': extension,
          if (number != null) 'n': '$number',
        }),
      );
      headers.forEach(request.headers.set);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Upload failed (${response.statusCode}).');
      }
    } finally {
      client.close();
    }
  }
}
