import 'package:flutter_test/flutter_test.dart';
import 'package:vola_fix/data/device_links.dart';

void main() {
  test('a built link parses back to the same details', () {
    final link = buildDeviceLink(
      host: '100.64.0.5',
      port: 8765,
      token: 'abc123',
      staffId: '7',
      staffName: 'Sam O\'Neil',
    );
    final parsed = parseDeviceLink('  $link  ');
    expect(parsed, isNotNull);
    expect(parsed!.host, '100.64.0.5');
    expect(parsed.port, 8765);
    expect(parsed.token, 'abc123');
    expect(parsed.staffId, '7');
    expect(parsed.staffName, "Sam O'Neil");
  });

  test('junk and incomplete links are rejected', () {
    expect(parseDeviceLink('hello'), isNull);
    expect(parseDeviceLink('https://example.com'), isNull);
    expect(parseDeviceLink('peaksfix://link?h=1.2.3.4&p=8765'), isNull);
  });

  test('tokens are random and only their hash matches', () {
    final a = newDeviceToken();
    expect(a.length, 64);
    expect(a, isNot(newDeviceToken()));
    expect(hashDeviceToken(a), hashDeviceToken(a));
    expect(hashDeviceToken(a), isNot(a));
  });
}
