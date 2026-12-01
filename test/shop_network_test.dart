import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vola_fix/data/database.dart';
import 'package:vola_fix/data/shop_network.dart';

void main() {
  test('generated keys are random and long enough', () {
    final a = NetworkSettings.generateKey();
    expect(a.length, 16);
    expect(a, isNot(NetworkSettings.generateKey()));
  });

  test('settings round-trip through json', () {
    const s = NetworkSettings(
      mode: NetworkMode.client,
      port: 9000,
      key: 'k',
      hostAddress: '10.0.0.2',
    );
    final back = NetworkSettings.fromJson(s.toJson());
    expect(back.mode, NetworkMode.client);
    expect(back.port, 9000);
    expect(back.hostAddress, '10.0.0.2');
  });

  test('client shares data with host over a websocket', () async {
    final server = DriftServer(NativeDatabase.memory());
    final host = await ShopHost.start(
      server: server,
      port: 0,
      key: 'secret',
      schemaVersion: AppDatabase.currentSchemaVersion,
    );
    addTearDown(host.stop);
    final settings = NetworkSettings(
      mode: NetworkMode.client,
      port: host.port,
      key: 'secret',
      hostAddress: '127.0.0.1',
    );
    final client = await connectToHost(settings);
    addTearDown(client.close);
    expect(await client.select(client.tickets).get(), isEmpty);
    expect(host.clientCount, 1);

    expect(
      connectToHost(settings.copyWith(key: 'wrong')),
      throwsA(isA<HostConnectionException>()),
    );
    expect(
        await HttpClient()
            .getUrl(Uri.parse('http://127.0.0.1:${host.port}'))
            .then((r) => r.close())
            .then((r) => r.statusCode),
        401);
  });

  test('a device token connects; photos upload and download over http',
      () async {
    final server = DriftServer(NativeDatabase.memory());
    final saved = <String>[];
    final tmp = await Directory.systemTemp.createTemp('photos');
    addTearDown(() => tmp.delete(recursive: true));
    final file = File('${tmp.path}\\a.jpg')..writeAsBytesSync([1, 2, 3]);
    final host = await ShopHost.start(
      server: server,
      port: 0,
      key: 'secret',
      schemaVersion: AppDatabase.currentSchemaVersion,
      authorizeToken: (token) async => token == 'good',
      photos: HostPhotoHandler(
        resolve: (path) async => path == 'a.jpg' ? file : null,
        save: ({
          required ticketId,
          required target,
          required number,
          required bytes,
          required extension,
        }) async =>
            saved.add('$ticketId/$target/$number/${bytes.length}/$extension'),
      ),
    );
    addTearDown(host.stop);
    final settings = NetworkSettings(
      mode: NetworkMode.client,
      port: host.port,
      hostAddress: '127.0.0.1',
      deviceToken: 'good',
    );
    final client = await connectToHost(settings);
    addTearDown(client.close);
    expect(await client.select(client.tickets).get(), isEmpty);
    expect(
      connectToHost(settings.copyWith(deviceToken: 'revoked')),
      throwsA(isA<HostConnectionException>()),
    );

    Future<HttpClientResponse> send(String method, String path, String token,
        [List<int> body = const []]) async {
      final http = HttpClient();
      final req = await http.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${host.port}$path'),
      );
      req.headers.set('x-shop-token', token);
      req.add(body);
      return req.close();
    }

    final up = await send(
        'POST', '/photo/5?target=slot&n=2&ext=png', 'good', [9, 9, 9, 9]);
    expect(up.statusCode, 200);
    expect(saved, ['5/slot/2/4/png']);
    expect(
      (await send('POST', '/photo/5?target=slot', 'bad', [1])).statusCode,
      401,
    );
    expect(
      (await send('POST', '/photo/5?target=evil', 'good', [1])).statusCode,
      400,
    );
    final down = await send('GET', '/photo?path=a.jpg', 'good');
    expect(down.statusCode, 200);
    expect(await down.fold<int>(0, (n, c) => n + c.length), 3);
    expect(
      (await send('GET', '/photo?path=..%2Fsecret', 'good')).statusCode,
      404,
    );
  });
}
