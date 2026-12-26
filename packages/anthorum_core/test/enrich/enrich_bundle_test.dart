import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

Map<String, Object?> _record(String note) => {
  'schema': 1,
  'note': note,
  'content_sha': 'sha-$note',
  'mentions': <Object?>[],
};

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('enrich-bundle-');
    storage = LocalVaultStorage(root);
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> legacy(String note, Map<String, Object?> record) async {
    final path = enrichMentionsPath(note);
    await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
    await storage.writeText(path, jsonEncode(record));
  }

  test('one bundle per note folder, keyed by file name', () {
    expect(
      enrichBundlePath('daily/2026/12/2026-12-20.typ'),
      '_system/enrich/by-folder/daily/2026/12/mentions.json',
    );
    expect(
      enrichBundlePath('Inbox.typ'),
      '_system/enrich/by-folder/mentions.json',
    );
  });

  test('writes go to the bundle and drop the old per-note file', () async {
    const note = 'daily/2026/12/2026-12-20.typ';
    await legacy(note, _record('old'));
    expect((await readEnrichRecord(storage, note))!['content_sha'], 'sha-old');
    await writeEnrichRecord(storage, note, _record(note));
    await writeEnrichRecord(
      storage,
      'daily/2026/12/2026-12-19.typ',
      _record('b'),
    );
    expect(await storage.exists(enrichMentionsPath(note)), isFalse);
    expect(
      (await readEnrichRecord(storage, note))!['content_sha'],
      'sha-$note',
    );
    final bundle =
        jsonDecode(await storage.readText(enrichBundlePath(note))) as Map;
    expect(bundle.keys, ['2026-12-20.typ', '2026-12-19.typ']);
    expect(await readEnrichRecord(storage, 'daily/2026/12/x.typ'), isNull);
  });

  test('bundling moves old files, keeps bundled records, loads all', () async {
    await legacy('daily/2026/11/2026-11-01.typ', _record('a'));
    await legacy('daily/2026/11/2026-11-02.typ', _record('b'));
    await legacy('Inbox.typ', _record('root'));
    await writeEnrichRecord(
      storage,
      'daily/2026/10/2026-10-01.typ',
      _record('bundled'),
    );
    await legacy('daily/2026/10/2026-10-01.typ', _record('stale'));
    expect(
      (await loadAllEnrichRecords(
        storage,
      )).map((note, record) => MapEntry(note, record['content_sha'])),
      {
        'daily/2026/10/2026-10-01.typ': 'sha-bundled',
        'Inbox.typ': 'sha-root',
        'daily/2026/11/2026-11-01.typ': 'sha-a',
        'daily/2026/11/2026-11-02.typ': 'sha-b',
      },
    );
    expect(await bundleEnrichRecords(storage), 4);
    expect(await bundleEnrichRecords(storage), 0);
    final all = await loadAllEnrichRecords(storage);
    expect(all['daily/2026/10/2026-10-01.typ']!['content_sha'], 'sha-bundled');
    expect(all['daily/2026/11/2026-11-02.typ']!['content_sha'], 'sha-b');
    expect(all['Inbox.typ']!['content_sha'], 'sha-root');
    expect(all, hasLength(4));
    expect(await storage.exists(enrichMentionsDir), isFalse);
  });

  test('retargeting an edit keeps the record in its bundle', () async {
    const note = 'daily/2026/12/2026-12-20.typ';
    await legacy(note, {
      ..._record(note),
      'keywords': ['x'],
    });
    expect(await retargetMentions(storage, note, 'new text'), isTrue);
    final record = (await readEnrichRecord(storage, note))!;
    expect(record['content_sha'], enrichContentSha('new text'));
    expect(record['keywords'], ['x']);
    expect(await storage.exists(enrichMentionsPath(note)), isFalse);
  });
}
