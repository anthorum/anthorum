import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  late LocalVaultStorage storage;
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('search_metadata_');
    storage = LocalVaultStorage(root);
    await storage.createDirectory('notes');
    await storage.writeText('notes/lamp.typ', 'Plain words about a thing.');
  });
  tearDown(() => root.delete(recursive: true));

  NoteRef lamp({
    String title = 'Lamp',
    List<String> aliases = const [],
    List<String> tags = const [],
    Map<String, Object?> properties = const {},
  }) => NoteRef(
    id: 'lamp',
    path: 'notes/lamp.typ',
    title: title,
    outgoingLinks: const [],
    aliases: aliases,
    tags: tags,
    properties: properties,
    contentHash: 'same-bytes',
  );
  VaultIndex index(NoteRef note, [List<TaskRef> tasks = const []]) =>
      VaultIndex(
        notesByPath: {note.path: note},
        backlinksByTarget: const {},
        tasks: tasks,
      );
  Future<PkmsSearchIndex> build(
    NoteRef note, {
    PkmsSearchIndex? previous,
    List<TaskRef> tasks = const [],
  }) => PkmsSearchIndex.buildStorage(
    storage,
    index(note, tasks),
    previous: previous,
  );
  List<String> paths(PkmsSearchIndex search, String query) => [
    for (final hit in search.search(query)) hit.path,
  ];

  test(
    'metadata read anew for the same bytes is searched (25.4, 25.5)',
    () async {
      final first = await build(
        lamp(aliases: ['Torch'], properties: {'maker': 'Acme'}),
      );
      expect(paths(first, 'torch'), isNotEmpty);

      // The bytes are the same, so nothing needs reading again.
      await File('${root.path}/notes/lamp.typ').delete();
      final second = await build(
        lamp(title: 'Lantern', aliases: ['Beacon'], tags: ['light']),
        previous: first,
      );
      for (final word in ['lantern', 'beacon', 'light', 'plain']) {
        expect(paths(second, word), ['notes/lamp.typ'], reason: word);
      }
      expect(second.search('lantern').single.title, 'Lantern');
      for (final gone in ['torch', 'acme']) {
        expect(paths(second, gone), isEmpty, reason: gone);
      }
    },
  );

  test('a word of the text stays when the metadata loses it', () async {
    final first = await build(lamp(aliases: ['words', 'plain']));
    final second = await build(lamp(), previous: first);
    expect(second.search('words').single.textHits, 1);
  });

  test('metadata terms survive saving and loading', () async {
    final first = await build(lamp(aliases: ['Torch']));
    await first.saveStorage(storage, 'search.gz');
    final loaded = await PkmsSearchIndex.loadStorage(storage, 'search.gz');
    expect(
      identical(
        await build(lamp(aliases: ['Torch']), previous: loaded),
        loaded,
      ),
      isTrue,
    );
    final second = await build(lamp(aliases: ['Beacon']), previous: loaded);
    expect(paths(second, 'beacon'), isNotEmpty);
    expect(paths(second, 'torch'), isEmpty);
  });

  test('a file of an older version gains the new words, unread', () async {
    await (await build(lamp())).saveStorage(storage, 'search.gz');
    final json =
        jsonDecode(
              utf8.decode(gzip.decode(await storage.readBytes('search.gz'))),
            )
            as Map<String, Object?>;
    json['documents'] = [
      for (final document in json['documents'] as List)
        (document as List).sublist(0, 13),
    ];
    await storage.writeBytes(
      'search.gz',
      gzip.encode(utf8.encode(jsonEncode(json))),
    );
    final old = await PkmsSearchIndex.loadStorage(storage, 'search.gz');
    await File('${root.path}/notes/lamp.typ').delete();
    final now = await build(lamp(aliases: ['Beacon']), previous: old);
    expect(paths(now, 'beacon'), isNotEmpty);
    expect(
      now.search('lamp').single.textHits,
      old.search('lamp').single.textHits,
    );
  });

  TaskRef task(String note, String text) =>
      TaskRef(id: 'call', text: text, notePath: note);

  test('two pages may have a task with the same id (25.10)', () async {
    final search = await build(
      lamp(),
      tasks: [task('notes/a.typ', 'Call Ann'), task('notes/b.typ', 'Call Bo')],
    );
    expect(paths(search, 'call')..sort(), ['notes/a.typ', 'notes/b.typ']);
  });

  test('a task read anew for the same bytes is searched (25.4)', () async {
    final first = await build(lamp(), tasks: [task('notes/lamp.typ', 'Buy')]);
    final second = await build(
      lamp(),
      previous: first,
      tasks: [task('notes/lamp.typ', 'Repair')],
    );
    expect(second.search('repair').single.title, 'Repair');
    expect(paths(second, 'buy'), isEmpty);
  });
}
