import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// ignore: experimental_member_use
import 'package:drift/remote.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'database.dart';

/// How this copy of the app gets its data.
enum NetworkMode {
  /// This PC keeps its own database.
  standalone,

  /// This PC keeps the database and shares it on the shop network.
  host,

  /// This PC uses the database of a host PC.
  client,
}

const int defaultHostPort = 8765;
const String _keyHeader = 'x-shop-key';
const String _schemaHeader = 'x-shop-schema';
const String _tokenHeader = 'x-shop-token';

/// Receives and serves ticket photos for phones, which have no access to the
/// host's photo folder.
class HostPhotoHandler {
  const HostPhotoHandler({required this.save, required this.resolve});

  /// Saves an uploaded photo. [target] is `slot` (checklist photo, [number] is
  /// its sort order) or `technical` ([number] is an optional parent entry).
  final Future<void> Function({
    required int ticketId,
    required String target,
    required int? number,
    required Uint8List bytes,
    required String extension,
  }) save;

  /// The file for a stored photo path, or null when it is not a ticket photo.
  final Future<File?> Function(String path) resolve;
}

/// Cloud settings, kept in a small file beside the app's data rather than in
/// the database, because a client PC has no local database to put them in.
class NetworkSettings {
  const NetworkSettings({
    this.mode = NetworkMode.standalone,
    this.port = defaultHostPort,
    this.key = '',
    this.hostAddress = '',
    this.deviceToken = '',
    this.staffId = '',
    this.staffName = '',
    this.signedIn = false,
  });

  final NetworkMode mode;

  /// Phone only: the permanent Device Link token for this employee.
  final String deviceToken;

  /// Phone only: the employee this phone is linked to.
  final String staffId;
  final String staffName;

  /// Phone only: the employee entered their password and stays signed in.
  final bool signedIn;

  /// Port the host listens on.
  final int port;

  /// Shared secret. Hosts accept only clients that present it.
  final String key;

  /// `address` or `address:port` of the host, used in client mode.
  final String hostAddress;

  NetworkSettings copyWith({
    NetworkMode? mode,
    int? port,
    String? key,
    String? hostAddress,
    String? deviceToken,
    String? staffId,
    String? staffName,
    bool? signedIn,
  }) =>
      NetworkSettings(
        mode: mode ?? this.mode,
        port: port ?? this.port,
        key: key ?? this.key,
        hostAddress: hostAddress ?? this.hostAddress,
        deviceToken: deviceToken ?? this.deviceToken,
        staffId: staffId ?? this.staffId,
        staffName: staffName ?? this.staffName,
        signedIn: signedIn ?? this.signedIn,
      );

  Map<String, Object?> toJson() => {
        'mode': mode.name,
        'port': port,
        'key': key,
        'hostAddress': hostAddress,
        'deviceToken': deviceToken,
        'staffId': staffId,
        'staffName': staffName,
        'signedIn': signedIn,
      };

  static NetworkSettings fromJson(Map<String, Object?> json) => NetworkSettings(
        mode: NetworkMode.values.firstWhere(
          (mode) => mode.name == json['mode'],
          orElse: () => NetworkMode.standalone,
        ),
        port: json['port'] is int ? json['port'] as int : defaultHostPort,
        key: json['key'] as String? ?? '',
        hostAddress: json['hostAddress'] as String? ?? '',
        deviceToken: json['deviceToken'] as String? ?? '',
        staffId: json['staffId'] as String? ?? '',
        staffName: json['staffName'] as String? ?? '',
        signedIn: json['signedIn'] == true,
      );

  /// A new random shop key.
  static String generateKey() {
    const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
    final random = Random.secure();
    return List.generate(
      16,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
  }

  static Future<File> _file() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, 'cloud_settings.json'));
  }

  static Future<NetworkSettings> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const NetworkSettings();
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, Object?>
          ? fromJson(decoded)
          : const NetworkSettings();
    } catch (_) {
      return const NetworkSettings();
    }
  }

  Future<void> save() async {
    final file = await _file();
    await file.writeAsString(jsonEncode(toJson()));
  }
}

/// Drift moves only primitives, lists and byte arrays; WebSocket text frames
/// carry JSON, so bytes are tagged and restored on the way through.
Object? _encode(Object? value) {
  if (value is Uint8List) return {'\$b': base64Encode(value)};
  if (value is List) return [for (final item in value) _encode(item)];
  return value;
}

Object? _decode(Object? value) {
  if (value is Map && value.containsKey('\$b')) {
    return base64Decode(value['\$b'] as String);
  }
  if (value is List) return [for (final item in value) _decode(item)];
  return value;
}

StreamChannel<Object?> _driftChannel(StreamChannel<dynamic> socket) {
  final controller = StreamChannelController<Object?>(sync: true);
  socket.stream.listen(
    (message) =>
        controller.local.sink.add(_decode(jsonDecode(message as String))),
    onError: controller.local.sink.addError,
    onDone: controller.local.sink.close,
  );
  controller.local.stream.listen(
    (message) => socket.sink.add(jsonEncode(_encode(message))),
    onDone: socket.sink.close,
  );
  return controller.foreign;
}

bool _sameSecret(String a, String b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return difference == 0;
}

/// Shares a database with other PCs on the network.
class ShopHost {
  ShopHost._(this._http);

  final HttpServer _http;
  int _clients = 0;

  int get port => _http.port;

  /// How many other PCs are connected right now.
  int get clientCount => _clients;

  /// Serves [server] on [port]. Clients must send [key] and the same schema
  /// version as this build.
  static Future<ShopHost> start({
    required DriftServer server,
    required int port,
    required String key,
    required int schemaVersion,
    Future<bool> Function(String token)? authorizeToken,
    HostPhotoHandler? photos,
  }) async {
    final http = await HttpServer.bind(InternetAddress.anyIPv4, port);
    final host = ShopHost._(http);

    Future<bool> authorized(HttpRequest request) async {
      final presented = request.headers.value(_keyHeader) ?? '';
      if (key.isNotEmpty && _sameSecret(presented, key)) return true;
      final token = request.headers.value(_tokenHeader) ?? '';
      return token.isNotEmpty &&
          authorizeToken != null &&
          await authorizeToken(token);
    }

    Future<void> reply(HttpRequest request, int status) async {
      request.response.statusCode = status;
      await request.response.close();
    }

    Future<void> handlePhoto(HttpRequest request) async {
      final handler = photos;
      if (handler == null) return reply(request, HttpStatus.notFound);
      if (request.method == 'GET') {
        final path = request.uri.queryParameters['path'] ?? '';
        final file = await handler.resolve(path);
        if (file == null || !await file.exists()) {
          return reply(request, HttpStatus.notFound);
        }
        final lower = path.toLowerCase();
        request.response.headers.contentType = lower.endsWith('.png')
            ? ContentType('image', 'png')
            : lower.endsWith('.webp')
                ? ContentType('image', 'webp')
                : ContentType('image', 'jpeg');
        await request.response.addStream(file.openRead());
        await request.response.close();
        return;
      }
      if (request.method == 'POST') {
        final ticketId = int.tryParse(request.uri.pathSegments.last);
        final target = request.uri.queryParameters['target'] ?? '';
        final extension =
            (request.uri.queryParameters['ext'] ?? 'jpg').toLowerCase();
        if (ticketId == null ||
            !const {'slot', 'technical'}.contains(target) ||
            !const {'jpg', 'jpeg', 'png', 'webp'}.contains(extension)) {
          return reply(request, HttpStatus.badRequest);
        }
        if (request.contentLength > 25 * 1024 * 1024) {
          return reply(request, HttpStatus.requestEntityTooLarge);
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in request) {
          builder.add(chunk);
          if (builder.length > 25 * 1024 * 1024) {
            return reply(request, HttpStatus.requestEntityTooLarge);
          }
        }
        try {
          await handler.save(
            ticketId: ticketId,
            target: target,
            number: int.tryParse(request.uri.queryParameters['n'] ?? ''),
            bytes: builder.takeBytes(),
            extension: extension,
          );
        } catch (_) {
          return reply(request, HttpStatus.internalServerError);
        }
        return reply(request, HttpStatus.ok);
      }
      return reply(request, HttpStatus.methodNotAllowed);
    }

    http.listen((request) async {
      try {
        if (!await authorized(request)) {
          return await reply(request, HttpStatus.unauthorized);
        }
        if (request.uri.pathSegments.firstOrNull == 'photo') {
          return await handlePhoto(request);
        }
        if (!WebSocketTransformer.isUpgradeRequest(request)) {
          return await reply(request, HttpStatus.unauthorized);
        }
        final schema = request.headers.value(_schemaHeader) ?? '';
        if (schema != '$schemaVersion') {
          return await reply(request, HttpStatus.conflict);
        }
        final socket = await WebSocketTransformer.upgrade(request);
        socket.pingInterval = const Duration(seconds: 20);
        host._clients++;
        final channel = _driftChannel(IOWebSocketChannel(socket));
        unawaited(server.serve(channel).whenComplete(() => host._clients--));
      } catch (_) {
        // A dropped request must not take the host down.
      }
    });
    return host;
  }

  Future<void> stop() => _http.close(force: true);
}

class HostConnectionException implements Exception {
  const HostConnectionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Runs the local database through an in-process drift server, so this PC and
/// the clients it serves share one transaction queue and update stream.
Future<({AppDatabase database, DriftServer server})> openHostDatabase() async {
  final server = DriftServer(AppDatabase.openLocalExecutor());
  final controller = StreamChannelController<Object?>(sync: true);
  unawaited(server.serve(controller.local, serialize: false));
  final connection = await connectToRemoteAndInitialize(
    controller.foreign,
    serialize: false,
  );
  return (database: AppDatabase.withExecutor(connection), server: server);
}

/// Connects to a host PC. Throws [HostConnectionException] with a message the
/// shop can act on.
Future<AppDatabase> connectToHost(NetworkSettings settings) async {
  final address = settings.hostAddress.trim();
  if (address.isEmpty) {
    throw const HostConnectionException('Enter the host address first.');
  }
  final withPort =
      address.contains(':') ? address : '$address:${settings.port}';
  final socket = IOWebSocketChannel.connect(
    Uri.parse('ws://$withPort/vola'),
    headers: {
      if (settings.deviceToken.isNotEmpty)
        _tokenHeader: settings.deviceToken
      else
        _keyHeader: settings.key,
      _schemaHeader: '${AppDatabase.currentSchemaVersion}',
    },
    pingInterval: const Duration(seconds: 20),
    connectTimeout: const Duration(seconds: 8),
  );
  try {
    await socket.ready;
  } on WebSocketChannelException catch (error) {
    final text = '${error.inner ?? error.message}';
    if (text.contains('401')) {
      throw const HostConnectionException(
        'The shop key or device link was not accepted. If this is a phone, '
        'ask your admin for a new Device Link.',
      );
    }
    if (text.contains('409')) {
      throw const HostConnectionException(
        'The host runs a different version of the app. Update both PCs to '
        'the same version.',
      );
    }
    throw HostConnectionException(
      'Could not reach $withPort. Check the address, that the host app is '
      'running, and that its firewall allows the app.',
    );
  } on HostConnectionException {
    rethrow;
  } catch (error) {
    throw HostConnectionException(
      'Could not reach $withPort. Check the address, that Tailscale is on, '
      'that the host app is running, and that its firewall allows the app.',
    );
  }
  final AppDatabase database;
  try {
    final connection = await connectToRemoteAndInitialize(
      _driftChannel(socket),
    ).timeout(const Duration(seconds: 15));
    database = AppDatabase.withExecutor(connection);
  } catch (error) {
    await socket.sink.close();
    throw HostConnectionException(
      'Reached $withPort but the shop did not answer. Make sure the host '
      'app is updated to the same version and restarted.',
    );
  }
  return database;
}

/// IPv4 addresses of this PC, shown so the address can be typed elsewhere.
Future<List<String>> localAddresses() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return [
    for (final interface in interfaces)
      for (final address in interface.addresses)
        if (!address.isLoopback) address.address,
  ];
}
