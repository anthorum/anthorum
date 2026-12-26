import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// Made by rage (pyrage) for this test, with a grease stanza: proves files
// from the official tools open here.
const _rageIdentity =
    'AGE-SECRET-KEY-1ST6GUZG2E2EHYN30AAQ25GFJYGCESGFRRZ8ZX2WHJR89RDJJSRESAUM9VP';
const _rageFile =
    'YWdlLWVuY3J5cHRpb24ub3JnL3YxCi0+IFgyNTUxOSBNS1BMbXFDaTlBZnV2QWhUeitXUEJnaUJYRFY2ZUk4SmF1UTVueXpRNkZZClFFd3Z2bVBkRXczS3QyM2RVZ3Q4Q05TNmx0QlJqaG1BeWtSRjVkbDdsSzQKLT4gWG1LQUNHPXstZ3JlYXNlIEhFdSAmJSpKMyp9QCAyQiB5dUIKNndrCi0tLSBPdElTcHhzQVI4VkN0QWtnTTJZc0NBbERod3ZlQXJHTXh2amluRVBRMDlZCuH50Mf9wyUIEjsn+1otQe0XprCod6kbfOH0lgrISPMyetFHBxspvMLYQsc=';

void main() {
  test('opens a file made by rage', () async {
    final id = await AgeIdentity.parse(_rageIdentity);
    final plain = await ageDecrypt(base64.decode(_rageFile), identities: [id]);
    expect(utf8.decode(plain), 'hello share');
    expect(id.encoded, _rageIdentity);
  });

  test('identity and recipient encode as age does', () async {
    final id = await AgeIdentity.generate(random: Random(7));
    expect(id.recipient, startsWith('age1'));
    expect(isAgeRecipient(id.recipient), isTrue);
    expect(isAgeRecipient('age1notakey'), isFalse);
    expect((await AgeIdentity.parse(id.encoded)).recipient, id.recipient);
  });

  for (final size in [0, 11, 65536, 65537, 200000]) {
    test('X25519 round trip, $size bytes', () async {
      final a = await AgeIdentity.generate(random: Random(1));
      final b = await AgeIdentity.generate(random: Random(2));
      final plain = Uint8List.fromList([
        for (var i = 0; i < size; i++) i % 251,
      ]);
      final file = await ageEncrypt(
        plain,
        recipients: [a.recipient, b.recipient],
      );
      expect(isAgeFile(file), isTrue);
      expect(ageNeedsPassphrase(file), isFalse);
      expect(await ageDecrypt(file, identities: [b]), plain);
      final other = await AgeIdentity.generate(random: Random(3));
      expect(
        () => ageDecrypt(file, identities: [other]),
        throwsA(isA<AgeNoMatch>()),
      );
    });
  }

  test('passphrase round trip and wrong passphrase', () async {
    final plain = utf8.encode('class materials');
    final file = await ageEncrypt(plain, passphrase: 'pass', scryptLogN: 10);
    expect(ageNeedsPassphrase(file), isTrue);
    expect(await ageDecrypt(file, passphrase: 'pass'), plain);
    expect(
      () => ageDecrypt(file, passphrase: 'wrong'),
      throwsA(isA<AgeNoMatch>().having((e) => e.needsPassphrase, 'pass', true)),
    );
    expect(
      () => ageEncrypt(plain, passphrase: 'p', recipients: ['x']),
      throwsArgumentError,
    );
  });

  test('a changed header or payload is refused', () async {
    final id = await AgeIdentity.generate(random: Random(4));
    final file = await ageEncrypt(
      utf8.encode('tree'),
      recipients: [id.recipient],
    );
    final payload = Uint8List.fromList(file)..[file.length - 1] ^= 1;
    expect(() => ageDecrypt(payload, identities: [id]), throwsFormatException);
    final cut = file.sublist(0, file.length - 3);
    expect(() => ageDecrypt(cut, identities: [id]), throwsFormatException);
    final text = latin1.decode(file);
    final mac = text.indexOf('--- ') + 4;
    final header = Uint8List.fromList(file)..[mac] = file[mac] == 65 ? 66 : 65;
    expect(() => ageDecrypt(header, identities: [id]), throwsFormatException);
  });
}
