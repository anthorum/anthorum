import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/ai/server_reach.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a server on this device or network is not public', () {
    for (final host in [
      'localhost',
      'studio',
      'Studio-PC.local',
      'pc.lan',
      'pc.home.arpa',
      'pc.tail1234.ts.net',
      '127.0.0.1',
      '10.1.2.3',
      '172.16.0.1',
      '172.31.255.1',
      '192.168.1.42',
      '169.254.1.1',
      '100.64.0.1',
      '100.127.1.1',
      '[::1]',
      '[fd7a:115c:a1e0::1]',
      '[fe80::1]',
      '[::ffff:192.168.1.2]',
    ]) {
      expect(isPublicServer('http://$host:8888/v1'), isFalse, reason: host);
    }
    // The preset's placeholder, and nothing typed yet.
    expect(isPublicServer('http://<host>:8888/v1'), isFalse);
    expect(isPublicServer(''), isFalse);
  });

  test('every other server is public', () {
    for (final host in [
      'api.example.com',
      'API.EXAMPLE.COM.',
      'example.com',
      'local.example.com',
      '8.8.8.8',
      '172.32.0.1',
      '100.128.0.1',
      '192.169.1.1',
      '134744072',
      '0x08080808',
      '[2001:4860:4860::8888]',
      '[::ffff:8.8.8.8]',
    ]) {
      expect(isPublicServer('https://$host/v1'), isTrue, reason: host);
    }
  });

  test('a public server counts as cloud, whatever the file says', () {
    final settings = AiSettings.fromJson({
      'connections': [
        {'id': 'old', 'url': 'https://llm.example.com/v1'},
        {'id': 'pack', 'url': 'https://b.example.com/v1', 'cloud': false},
        {'id': 'proxy', 'url': 'http://proxy/v1', 'cloud': true},
        {'id': 'studio', 'url': 'http://studio/v1'},
      ],
    });
    expect(
      [for (final c in settings.connections) c.cloud],
      [true, true, true, false],
    );
    expect(settings.defaultConnection?.id, 'studio');
    expect(settings.connections.first.toJson()['cloud'], isTrue);
  });
}
