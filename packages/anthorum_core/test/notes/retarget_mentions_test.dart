import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  const notePath = 'daily/a.typ';
  final mentionsPath = enrichMentionsPath(notePath);
  // A retargeted record moves into its folder bundle.
  final bundlePath = enrichBundlePath(notePath);
  const original =
      '{"schema":1,"note":"daily/a.typ","content_sha":"old",'
      '"prompt":8,"mentions":[{"surface":"Ana","type":"person",'
      '"line":2,"hints":[]}],"keywords":["k"]}';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('retarget-mentions-');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() async => dir.delete(recursive: true));

  test(
    'updates content hash and preserves remaining data and key order',
    () async {
      await storage.writeText(mentionsPath, original);
      const newSource = 'Edited note text\n';

      expect(await retargetMentions(storage, notePath, newSource), isTrue);

      expect(await storage.exists(mentionsPath), isFalse);
      final text = await storage.readText(bundlePath);
      final decoded =
          (jsonDecode(text) as Map<String, Object?>)['a.typ']
              as Map<String, Object?>;
      final before = jsonDecode(original) as Map<String, Object?>;
      expect(decoded['content_sha'], enrichContentSha(newSource));
      for (final key in ['mentions', 'keywords', 'prompt', 'schema', 'note']) {
        expect(decoded[key], before[key], reason: 'key $key is preserved');
      }
      expect(decoded.keys.toList(), before.keys.toList());
      expect(text.endsWith('\n'), isTrue);
      expect(text.endsWith('\n\n'), isFalse);
    },
  );

  test('missing file returns false and creates nothing', () async {
    expect(await retargetMentions(storage, notePath, 'new source'), isFalse);
    expect(await storage.exists(mentionsPath), isFalse);
  });

  test('malformed JSON and an array are unchanged', () async {
    for (final bad in ['{', '[1,2]']) {
      await storage.writeText(mentionsPath, bad);
      final before = await storage.readBytes(mentionsPath);
      expect(await retargetMentions(storage, notePath, 'new source'), isFalse);
      expect(await storage.readBytes(mentionsPath), before);
    }
  });

  test('repeating the same source produces identical bytes', () async {
    await storage.writeText(mentionsPath, original);
    const newSource = 'Edited note text\n';

    expect(await retargetMentions(storage, notePath, newSource), isTrue);
    final once = await storage.readBytes(bundlePath);
    expect(await retargetMentions(storage, notePath, newSource), isTrue);
    expect(await storage.readBytes(bundlePath), once);
  });
}
