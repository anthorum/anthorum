// A made-up project leaves the main vault and comes back; a copy that is not
// right, a refused write or a stop halfway takes nothing away.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/removed_by_hand.dart';
import 'package:anthorum_core/write_turns.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

String _page(
  String id, {
  String kind = 'note',
  List<String> partOf = const [],
  String extra = '',
  String body = '',
}) =>
    '#import "/_system/anthorum.typ" as anthorum\n\n'
    '#show: anthorum.note.with(id: "$id", title: "Title $id", kind: "$kind"'
    '$extra${partOf.isEmpty ? '' : ', properties: ("part_of": (${partOf.map((p) => '"[[$p|$p]]",').join()}))'})\n\n'
    '= Title $id\n\n$body\n';

const _day = 'daily/2026/12/2026-12-01.typ';
const _bibliography =
    'alpha2020:\n  type: Book\n  title: A\nbeta2021:\n  type: Book\n  title: B\n';

Future<void> _fill(VaultStorage main) async {
  Future<void> put(String path, String text) => main.writeText(path, text);
  await put('.anthorum/settings.json', '{"version":5}');
  await put('_system/bibliography.yml', _bibliography);
  await put(
    'notes/kitchen.typ',
    _page(
      'kitchen',
      kind: 'project',
      extra: ', aliases: ("Cook room",)',
      body: 'See #anthorum.ref-note("loose")[Loose].',
    ),
  );
  await put(
    'notes/plan.typ',
    _page(
      'plan',
      partOf: ['kitchen'],
      body:
          '#image("/assets/plan.png") #image("/assets/logo.png") '
          '#cite(<beta2021>)',
    ),
  );
  await put('notes/below.typ', _page('below', partOf: ['plan']));
  await put('notes/field.typ', _page('field', extra: ', project: "kitchen"'));
  await put('notes/other.typ', _page('other', kind: 'project'));
  await put('notes/both.typ', _page('both', partOf: ['kitchen', 'other']));
  await put('notes/loose.typ', _page('loose'));
  await put(
    'notes/linker.typ',
    _page(
      'linker',
      body: '#anthorum.ref-note("kitchen")[K] #image("/assets/logo.png")',
    ),
  );
  await put(
    _day,
    _page(
      '2026-12-01',
      kind: 'daily',
      body:
          '#anthorum.task(id: "t1", text: "Call the plumber", project: "kitchen")',
    ),
  );
  await writeBoard(
    main,
    const Board(
      id: 'k',
      title: 'Kitchen board',
      layout: 'free',
      cards: [
        BoardCard(id: 'a', type: 'note', ref: 'plan'),
        BoardCard(id: 'b', type: 'image', ref: 'assets/boards/k/tile.png'),
      ],
    ),
  );
  await writeBoard(
    main,
    const Board(
      id: 'mix',
      title: 'Mixed board',
      layout: 'free',
      cards: [
        BoardCard(id: 'a', type: 'note', ref: 'plan'),
        BoardCard(id: 'b', type: 'note', ref: 'loose'),
      ],
    ),
  );
  for (final name in ['plan.png', 'logo.png', 'boards/k/tile.png']) {
    await main.writeBytes('assets/$name', name.codeUnits);
  }
}

/// Every file with its content, without what belongs to this device.
Future<Map<String, String>> _all(VaultStorage storage) async => {
  for (final entry in await storage.list(recursive: true))
    if (!entry.isDirectory &&
        !entry.path.startsWith('.anthorum/') &&
        !entry.path.startsWith('_system/removed/'))
      entry.path: await storage.hash(entry.path),
};

/// The project's page is back with its text and one empty line more: with the
/// very same text, a device that typed on the short page would win over it.
Future<void> _pageIsBack(VaultStorage main, Map<String, String> before) async {
  const page = 'notes/kitchen.typ';
  final text = await main.readText(page);
  expect(await main.hash(page), isNot(before[page]));
  expect(text, endsWith('\n\n'));
  await main.writeText(page, text.substring(0, text.length - 1));
}

/// Refuses or spoils what a test says.
class _Trouble extends LocalVaultStorage {
  _Trouble(super.root, {this.spoil = '', this.refuse = -1});

  final String spoil;

  /// The delete that fails, counted from 0.
  final int refuse;
  var _deletes = 0;

  @override
  Future<Uint8List> readBytes(String path) async => path == spoil
      ? Uint8List.fromList([...await super.readBytes(path), 0])
      : await super.readBytes(path);

  @override
  Future<void> delete(String path) async {
    if (!path.startsWith('.anthorum/') && _deletes++ == refuse) {
      throw const FileSystemException('refused');
    }
    await super.delete(path);
  }
}

/// Another program adds a row to [log] just after it was read.
class _AnswersOnRead extends LocalVaultStorage {
  _AnswersOnRead(super.root, this.log);

  final String log;
  var _done = false;

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await super.readBytes(path);
    if (path == log && !_done) {
      _done = true;
      await super.appendBytes(path, utf8.encode('{"n":3}\n'));
    }
    return bytes;
  }
}

void main() {
  late Directory folder;
  late LocalVaultStorage main, own;
  late String id;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('project_vault_');
    main = LocalVaultStorage(Directory('${folder.path}/main'));
    own = LocalVaultStorage(Directory('${folder.path}/own'));
    await _fill(main);
    await own.writeText('.anthorum/settings.json', '{"version":5}');
  });
  tearDown(() => folder.delete(recursive: true));

  Future<(VaultIndex, ProjectChoice)> choose([VaultStorage? from]) async {
    final index = await scanVaultStorage(from ?? main);
    return (
      index,
      await chooseProject(
        from ?? main,
        index,
        index.notesByPath['notes/kitchen.typ']!,
      ),
    );
  }

  Future<MovedProject> move({
    VaultStorage? from,
    VaultStorage? to,
    Set<String> also = const {},
    bool keep = false,
  }) async {
    final (index, choice) = await choose();
    final moved = await moveProject(
      main: from ?? main,
      target: to ?? own,
      index: index,
      project: choice.project,
      paths: {...choice.chosen, ...also},
      name: 'Kitchen',
      device: 'here',
      folder: '${folder.path}/own',
      keep: keep,
    );
    id = moved.id ?? '';
    return moved;
  }

  Future<void> back() =>
      putProjectBack(main: main, from: own, id: id, device: 'here');

  /// Deletes a page in the project's vault as the app does.
  Future<void> deleteThere(String path) async {
    final source = await own.readText(path);
    await own.delete(path);
    await recordDeletion(own, path: path, source: source, device: 'here');
  }

  test('bibliography merge waits for a write turn', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final held = inWriteTurn(own, '_system/bibliography.yml', () async {
      entered.complete();
      await release.future;
      await own.writeText(
        '_system/bibliography.yml',
        'new2022:\n  title: New\n',
      );
    });
    await entered.future;
    final moving = move(keep: true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    } finally {
      release.complete();
    }
    await held;
    await moving;
    final references = await own.readText('_system/bibliography.yml');
    expect(references, contains('new2022'));
    expect(references, contains('beta2021'));
  });

  test('a bibliography written in braces goes along and takes more', () async {
    await main.writeText(
      '_system/bibliography.yml',
      '{alpha2020: {type: Book, title: A},\n'
          ' beta2021: {type: Book,\n title: "B: a {river}"}}\n',
    );
    await own.writeText(
      '_system/bibliography.yml',
      '{new2022: {type: Book, title: New}}\n',
    );
    await move(keep: true);
    final references =
        loadYaml(await own.readText('_system/bibliography.yml')) as Map;
    expect(references, {
      'new2022': {'type': 'Book', 'title': 'New'},
      'beta2021': {'type': 'Book', 'title': 'B: a {river}'},
    });
  });

  test('the list says what goes, what is offered and what stays', () async {
    final before = await _all(main);
    final (_, choice) = await choose();
    expect(
      [for (final page in choice.pages.where((p) => p.goes)) page.path],
      [
        'notes/kitchen.typ',
        'notes/below.typ',
        'notes/field.typ',
        'notes/plan.typ',
      ],
    );
    expect(
      {
        for (final page in choice.pages.where((p) => !p.goes))
          page.path: page.why,
      },
      {
        'notes/both.typ': 'also in Title other',
        'notes/linker.typ': 'links to it',
        'notes/loose.typ': 'linked from its page',
      },
    );
    expect(
      {for (final board in choice.boards) board.title: board.goes},
      {'Kitchen board': true, 'Mixed board': false},
    );
    expect(choice.filesOf(choice.chosen), {
      'assets/plan.png',
      'assets/logo.png',
      'assets/boards/k/tile.png',
    });
    expect(choice.stayingTasks, 1);
    expect(await _all(main), before);
  });

  test('a project moves out and back with the main vault as before', () async {
    final before = await _all(main);
    final moved = await move();
    expect(id, matches(RegExp(r'^title-kitchen-[a-z0-9]{8}$')));
    expect(moved.shared.keys, ['assets/logo.png']);
    expect(await main.exists('notes/plan.typ'), isFalse);
    expect(await main.exists('assets/plan.png'), isFalse);
    expect(await main.exists('assets/logo.png'), isTrue);
    expect(await main.exists('boards/k.board.json'), isFalse);
    expect(await own.readText('notes/plan.typ'), contains('plan.png'));
    // Only the reference it cites goes along.
    final references = await own.readText('_system/bibliography.yml');
    expect(references, contains('beta2021'));
    expect(references, isNot(contains('alpha2020')));

    final left = (await scanVaultStorage(
      main,
    )).notesByPath['notes/kitchen.typ']!;
    expect(
      [left.id, left.title, left.kind, ...left.aliases, ownVaultOf(left)],
      ['kitchen', 'Title kitchen', 'project', 'Cook room', id],
    );
    expect((await readMounts(main)).single.source.path, '${folder.path}/own');
    expect((await movedProjects(main)).keys, [id]);
    expect(await readRemoved(main), hasLength(moved.moved.length - 1));

    await back();
    await _pageIsBack(main, before);
    expect(await _all(main), before);
    expect(await main.exists(movedProjectsDir), isFalse);
    expect(await readRemoved(main), isEmpty);
  });

  test('the main vault finds the pages in the other one, each once', () async {
    await move();
    await own.writeText(_day, _page('2026-12-01', kind: 'daily', body: 'x'));
    final both = CompositeVaultStorage(main, {id: own});
    final index = await scanVaultStorage(both);
    expect(sharedNoteIds(index.notes), isEmpty);
    expect(
      index.notes.where((n) => n.path.startsWith('ext/')).map((n) => n.id),
      unorderedEquals(['plan', 'below', 'field']),
    );
  });

  test('another page with the same file name is found there too', () async {
    await move();
    await main.writeText('notes/ideas.typ', _page('ideas-here'));
    await own.writeText('notes/ideas.typ', _page('ideas-there'));
    final index = await scanVaultStorage(
      CompositeVaultStorage(main, {id: own}),
    );
    expect(
      index.notes.map((n) => n.id),
      containsAll(['ideas-here', 'ideas-there']),
    );
    expect(sharedNoteIds(index.notes), isEmpty);
  });

  test('a page that is ticked by hand goes too', () async {
    await move(also: {'notes/both.typ'});
    expect(await main.exists('notes/both.typ'), isFalse);
    expect(await own.exists('notes/both.typ'), isTrue);
  });

  test('a copy leaves the main vault alone', () async {
    final before = await _all(main);
    final copied = await move(keep: true);
    expect(copied.id, isNull);
    expect(await _all(main), before);
    expect(await main.exists('.anthorum/undo'), isFalse);
    expect(await projectVaultId(own), isNull);
    expect(await projectVaultPage(own), 'notes/kitchen.typ');
    expect(
      await own.readText('notes/kitchen.typ'),
      await main.readText('notes/kitchen.typ'),
    );
  });

  test('a copy that is not the same removes nothing', () async {
    final before = await _all(main);
    await expectLater(
      move(
        to: _Trouble(Directory('${folder.path}/own'), spoil: 'assets/plan.png'),
      ),
      throwsA(isA<ProjectNotMoved>()),
    );
    expect(await _all(main), before);
    expect(await main.list(path: '.anthorum/undo'), isEmpty);
  });

  test('a delete that is refused brings everything back', () async {
    final before = await _all(main);
    for (var refuse = 0; refuse < 6; refuse++) {
      final target = LocalVaultStorage(Directory('${folder.path}/try$refuse'));
      await expectLater(
        move(
          from: _Trouble(Directory('${folder.path}/main'), refuse: refuse),
          to: target,
        ),
        throwsA(isA<ProjectNotMoved>().having((e) => e.lost, 'lost', isEmpty)),
        reason: '$refuse',
      );
      expect(await _all(main), before, reason: '$refuse');
    }
  });

  test('a move that a stop cut off is undone at the next start', () async {
    final before = await _all(main);
    await move();
    await main.writeText('.anthorum/undo/moved-$id/working', '');
    expect(await settleProjectMoves(main, device: 'here'), {
      id: 'Title kitchen',
    });
    expect(await _all(main), before);
    expect(await settleProjectMoves(main, device: 'here'), isEmpty);
  });

  test('the kept copies go after 30 days, the project stays moved', () async {
    await move();
    final kept = '.anthorum/undo/moved-$id';
    await settleProjectMoves(main, device: 'here');
    expect(await main.exists(kept), isTrue);
    await settleProjectMoves(
      main,
      device: 'here',
      now: DateTime.now().add(const Duration(days: 31)),
    );
    expect(await main.exists(kept), isFalse);
    expect(await main.exists('notes/plan.typ'), isFalse);
    await back();
    expect(await main.exists('notes/plan.typ'), isTrue);
  });

  test('what was written in its own vault comes back with it', () async {
    await move();
    await own.writeText('notes/plan.typ', _page('plan', body: 'Changed there'));
    await own.writeText('notes/new.typ', _page('new', body: 'New there'));
    await deleteThere('notes/field.typ');
    await own.writeText(
      _day,
      _page(
        '2026-12-01',
        kind: 'daily',
        body: 'Tiles came',
      ).replaceFirst('= Title 2026-12-01', '= 2026-12-01'),
    );
    await main.writeText('assets/logo.png', 'newer here');
    await back();
    expect(await main.readText('notes/plan.typ'), contains('Changed there'));
    expect(await main.readText('notes/new.typ'), contains('New there'));
    expect(await main.exists('notes/field.typ'), isFalse);
    expect(await main.readText('assets/logo.png'), 'newer here');
    final day = await main.readText(_day);
    expect(day, contains('Call the plumber'));
    expect(day, contains('== Title kitchen\n\nTiles came\n'));
  });

  test('a file made in both vaults stops the way back first', () async {
    await move();
    await own.writeText('notes/new.typ', _page('new', body: 'There'));
    await main.writeText('notes/new.typ', _page('new', body: 'Here'));
    await main.writeText('notes/plan.typ', _page('plan', body: 'Made anew'));
    final before = await _all(main);
    await expectLater(
      back(),
      throwsA(
        isA<ProjectClash>().having((e) => e.paths, 'paths', [
          'notes/new.typ',
          'notes/plan.typ',
        ]),
      ),
    );
    expect(await _all(main), before);
  });

  test('words typed on the page that stays are not written over', () async {
    await move();
    final stub = await main.readText('notes/kitchen.typ');
    await main.writeText('notes/kitchen.typ', '$stub\nMy own words\n');
    await expectLater(back(), throwsA(isA<ProjectClash>()));
    expect(await main.readText('notes/kitchen.typ'), contains('My own words'));
  });

  test('another vault is not taken for the project', () async {
    await move();
    await own.delete(projectVaultMarkerPath);
    await expectLater(back(), throwsStateError);
    expect(await main.exists('notes/plan.typ'), isFalse);
  });

  test('two moves keep apart, and other connected folders stay', () async {
    await main.writeText(
      mountsSettingsPath,
      encodeMounts([
        Mount(
          id: 'title-kitchen',
          name: 'Taken',
          source: MountSource(kind: 'folder', path: '/x'),
          push: false,
        ),
      ]),
    );
    final before = await _all(main);
    await move();
    expect(await readMounts(main), hasLength(2));
    await back();
    await _pageIsBack(main, before);
    expect(await _all(main), before);
  });

  test('two main vaults never give the same id', () async {
    final before = await _all(main);
    await move();
    final first = id;
    await back();
    await _pageIsBack(main, before);
    // As a second main vault with the same project: it knows nothing of it.
    await move(to: LocalVaultStorage(Directory('${folder.path}/own2')));
    expect(id, isNot(first));
  });

  test('a long title gives an id that a connected folder can have', () async {
    final page = await main.readText('notes/kitchen.typ');
    await main.writeText(
      'notes/kitchen.typ',
      page.replaceFirst('"Title kitchen"', '"${'long ' * 12}"'),
    );
    await move();
    expect((await readMounts(main)).single.id, id);
  });

  test('a project moved under an old id still comes back', () async {
    await move();
    const old = 'title-kitchen';
    for (final (storage, path) in [
      (main, '$movedProjectsDir/$id.json'),
      (main, mountsSettingsPath),
      (main, 'notes/kitchen.typ'),
      (own, projectVaultMarkerPath),
    ]) {
      final text = (await storage.readText(path)).replaceAll(id, old);
      await storage.writeText(path.replaceAll(id, old), text);
    }
    await main.delete('$movedProjectsDir/$id.json');
    id = old;
    await back();
    expect(await main.exists('notes/plan.typ'), isTrue);
    expect(await main.exists(movedProjectsDir), isFalse);
  });

  test(
    'what was set and answered there comes back, main entries stay',
    () async {
      Future<void> put(VaultStorage to, String path, Object json) =>
          to.writeText('_system/$path', jsonEncode(json));
      Future<Object?> got(String path) async =>
          jsonDecode(await main.readText('_system/$path'));
      String row(String at, String item) => '{"at":"$at","item":"$item"}\n';
      await put(main, 'settings/kinds.json', {
        'tile': {
          'icon': 'square',
          'fields': ['size'],
        },
      });
      await put(main, 'settings/ontology/user.json', {
        'schema': 1,
        'id': 'user',
        'classes': {
          'tile': {
            'fields': ['size'],
          },
        },
        'slots': {
          'size': {'type': 'number'},
        },
      });
      await move();
      await put(own, 'settings/kinds.json', {
        'tile': {
          'icon': 'circle',
          'label': 'Tile',
          'fields': ['size', 'maker'],
        },
        'tap': {'icon': 'drop'},
      });
      await put(own, 'settings/ontology/user.json', {
        'schema': 1,
        'id': 'user',
        'classes': {
          'tile': {
            'fields': ['size', 'maker'],
          },
        },
        'slots': {
          'size': {'type': 'string'},
          'maker': {'type': 'entity'},
        },
      });
      Object views(List<List<String>> all) => {
        'schema': 1,
        'views': [
          for (final [id, name] in all) {'id': id, 'name': name},
        ],
      };
      await put(
        main,
        'databases/tile.views.json',
        views([
          ['all', 'Main'],
        ]),
      );
      await put(
        own,
        'databases/tile.views.json',
        views([
          ['all', 'Own'],
          ['v2', 'Large'],
        ]),
      );
      await put(
        own,
        'databases/tap.views.json',
        views([
          ['all', 'All'],
        ]),
      );
      await put(main, 'favorites.json', {
        'schema': 1,
        'ids': ['other'],
      });
      await put(own, 'favorites.json', {
        'schema': 1,
        'ids': ['plan', 'other'],
      });
      await put(main, 'highlights/book.json', {
        'schema': 1,
        'seen': ['a', 'b'],
      });
      for (final book in ['book', 'new']) {
        await put(own, 'highlights/$book.json', {
          'schema': 1,
          'seen': ['b', 'c'],
        });
      }
      await put(main, 'saved-searches.json', {
        'schema': 1,
        'searches': [
          {'name': 'Tiles', 'query': 'main'},
        ],
      });
      await put(own, 'saved-searches.json', {
        'schema': 1,
        'searches': [
          {'name': 'Tiles', 'query': 'own'},
          {'name': 'Taps', 'query': 'tap'},
        ],
      });
      for (final log in ['flashcards/here', 'decisions/here']) {
        await main.writeText(
          '_system/$log.jsonl',
          row('2026-12-01T10:00:00Z', 'a') + row('2026-12-03T10:00:00Z', 'c'),
        );
        await own.writeText(
          '_system/$log.jsonl',
          row('2026-12-02T10:00:00Z', 'b') + row('2026-12-03T10:00:00Z', 'c'),
        );
      }
      await own.writeText(
        '_system/decisions/phone.jsonl',
        row('2026-12-02T10:00:00Z', 'd'),
      );
      // Of the device or of that vault only.
      await put(own, 'index/here.json', {});
      await put(own, 'settings/ai.local.json', {});
      await put(own, 'settings/vault-id.json', {'id': 'x'});
      await put(own, 'reading/here.json', {});

      await back();
      expect(await got('settings/kinds.json'), {
        'tile': {
          'icon': 'square',
          'fields': ['size', 'maker'],
          'label': 'Tile',
        },
        'tap': {'icon': 'drop'},
      });
      expect(await got('settings/ontology/user.json'), {
        'schema': 1,
        'id': 'user',
        'classes': {
          'tile': {
            'fields': ['size', 'maker'],
          },
        },
        'slots': {
          'size': {'type': 'number'},
          'maker': {'type': 'entity'},
        },
      });
      expect(
        await got('databases/tile.views.json'),
        views([
          ['all', 'Main'],
          ['v2', 'Large'],
        ]),
      );
      expect(
        await got('databases/tap.views.json'),
        views([
          ['all', 'All'],
        ]),
      );
      expect((await got('favorites.json') as Map)['ids'], ['other', 'plan']);
      expect((await got('highlights/book.json') as Map)['seen'], [
        'a',
        'b',
        'c',
      ]);
      expect((await got('highlights/new.json') as Map)['seen'], ['b', 'c']);
      expect((await got('saved-searches.json') as Map)['searches'], [
        {'name': 'Tiles', 'query': 'main'},
        {'name': 'Taps', 'query': 'tap'},
      ]);
      for (final log in ['flashcards/here', 'decisions/here']) {
        expect(
          await main.readText('_system/$log.jsonl'),
          row('2026-12-01T10:00:00Z', 'a') +
              row('2026-12-03T10:00:00Z', 'c') +
              row('2026-12-02T10:00:00Z', 'b'),
        );
      }
      expect(await main.exists('_system/decisions/phone.jsonl'), isTrue);
      for (final path in [
        projectVaultMarkerPath,
        '_system/index/here.json',
        '_system/settings/ai.local.json',
        '_system/settings/vault-id.json',
        '_system/reading/here.json',
      ]) {
        expect(await main.exists(path), isFalse, reason: path);
      }
    },
  );

  test('a damaged settings file stops the way back before the pages', () async {
    await move();
    await main.writeText('_system/favorites.json', '{');
    await own.writeText('_system/favorites.json', '{"schema":1,"ids":["a"]}');
    await expectLater(back(), throwsA(isA<UnreadableSettings>()));
    expect(await main.readText('_system/favorites.json'), '{');
    expect(await main.exists('notes/plan.typ'), isFalse);
    expect(await movedProjects(main), hasLength(1));
  });

  group('the settings of a table', () {
    const alone = 'assets/tiles.csv', both = 'assets/prices.csv';

    setUp(() async {
      for (final csv in [alone, both]) {
        await main.writeText(csv, 'a,b\n1,2\n');
        await main.writeText('$csv.table.json', '{"types":{"a":"number"}}');
      }
      await main.writeText(
        'notes/plan.typ',
        _page(
          'plan',
          partOf: ['kitchen'],
          body: '#csv("/$alone") #csv("/$both")',
        ),
      );
      await main.writeText('notes/loose.typ', _page('loose', body: '"/$both"'));
    });

    test('go with it and come back', () async {
      final before = await _all(main);
      final moved = await move();
      expect(moved.moved.keys, contains('$alone.table.json'));
      expect(moved.shared.keys, unorderedEquals([both, '$both.table.json']));
      expect(await main.exists('$alone.table.json'), isFalse);
      expect(await own.exists('$alone.table.json'), isTrue);
      await back();
      await _pageIsBack(main, before);
      expect(await _all(main), before);
    });

    test('left behind by an older move, the newer ones win', () async {
      await move();
      await main.writeText('$alone.table.json', '{}');
      await back();
      expect(await main.readText('$alone.table.json'), contains('number'));
    });
  });

  test('a vault that is not all here yet puts nothing back', () async {
    await move();
    final before = await _all(main);
    await own.delete('notes');
    await expectLater(back(), throwsA(isA<ProjectNotAllHere>()));
    expect(await _all(main), before);
  });

  test('one file that has not arrived is enough to put nothing back', () async {
    await move();
    final before = await _all(main);
    for (final path in [
      'notes/below.typ',
      'assets/plan.png',
      'boards/k.board.json',
    ]) {
      final bytes = await own.readBytes(path);
      await own.delete(path);
      await expectLater(
        back(),
        throwsA(isA<ProjectNotAllHere>().having((e) => e.missing, '', [path])),
      );
      expect(await _all(main), before, reason: path);
      await own.writeBytes(path, bytes);
    }
    await back();
  });

  test('what was taken away there does not stop the way back', () async {
    await move();
    // Renamed: the old name opens the page.
    final plan = await own.readText('notes/plan.typ');
    await own.delete('notes/plan.typ');
    await own.writeText(
      'notes/layout.typ',
      plan.replaceFirst('#image("/assets/plan.png")', ''),
    );
    // No page names it now.
    await own.delete('assets/plan.png');
    // Joined with another page.
    await own.delete('notes/field.typ');
    await appendDecisions(own, 'here', [
      const Decision(
        at: '2026-12-02T10:00:00Z',
        device: 'here',
        item: 'field',
        source: redirectDecisionSource,
        action: 'accepted',
        target: 'below',
        context: 'merge',
      ),
    ]);
    // Deleted with a trip or book.
    const board = 'boards/k.board.json';
    await recordRemoved(own, 'here', {board: await own.hash(board)});
    await own.delete(board);
    await back();
    expect(await main.exists('notes/layout.typ'), isTrue);
    for (final path in ['notes/plan.typ', 'notes/field.typ', board]) {
      expect(await main.exists(path), isFalse, reason: path);
    }
  });

  test('a board deleted there does not stop the way back', () async {
    await move();
    const board = 'boards/k.board.json';
    // As the app deletes a board: a kept copy, then the file.
    await own.writeBytes(
      '.anthorum/undo/sync-1/$board',
      await own.readBytes(board),
    );
    await own.delete(board);
    await back();
    expect(await main.exists('notes/plan.typ'), isTrue);
    expect(await main.exists(board), isFalse);
  });

  test('an answer given while the logs are joined is kept', () async {
    const log = '_system/flashcards/here.jsonl';
    await move();
    await main.writeText(log, '{"n":1}\n{"cut');
    await own.writeText(log, '{"n":2}\n');
    // The MCP server or the command line, which take no turn.
    final busy = _AnswersOnRead(Directory('${folder.path}/main'), log);
    await putProjectBack(main: busy, from: own, id: id, device: 'here');
    expect(await main.readText(log), '{"n":1}\n{"cut{"n":3}\n\n{"n":2}\n');
  });

  test('a kind deleted here after the move stays deleted', () async {
    Future<void> put(VaultStorage to, String path, Object json) =>
        to.writeText('_system/settings/$path', jsonEncode(json));
    Future<Object?> got(String path) async =>
        jsonDecode(await main.readText('_system/settings/$path'));
    Map<String, Object?> ontology(
      Map<String, List<String>> classes,
      List<String> slots,
    ) => {
      'schema': 1,
      'id': 'user',
      'classes': {
        for (final MapEntry(:key, :value) in classes.entries)
          key: {'fields': value},
      },
      'slots': {
        for (final slot in slots) slot: {'type': 'string'},
      },
    };
    const user = 'ontology/user.json', old = 'ontology/old.json';
    await put(main, 'kinds.json', {
      'tile': {
        'icon': 'square',
        'fields': ['size', 'glaze'],
      },
      'tap': {'icon': 'drop'},
    });
    await put(
      main,
      user,
      ontology(
        {
          'tile': ['size', 'glaze'],
          'tap': [],
        },
        ['size', 'glaze'],
      ),
    );
    await put(main, old, {'id': 'old'});
    await move();
    await put(main, 'kinds.json', {
      'tile': {
        'fields': ['size'],
      },
    });
    await put(
      main,
      user,
      ontology(
        {
          'tile': ['size'],
        },
        ['size'],
      ),
    );
    await main.delete('_system/settings/$old');
    await put(own, 'kinds.json', {
      'tile': {
        'icon': 'square',
        'fields': ['size', 'glaze', 'maker'],
      },
      'tap': {'icon': 'drop'},
      'pipe': {'icon': 'line'},
    });
    await put(
      own,
      user,
      ontology(
        {
          'tile': ['size', 'glaze', 'maker'],
          'tap': [],
          'pipe': [],
        },
        ['size', 'glaze', 'maker'],
      ),
    );
    await back();
    expect(await got('kinds.json'), {
      'tile': {
        'fields': ['size', 'maker'],
      },
      'pipe': {'icon': 'line'},
    });
    expect(
      await got(user),
      ontology(
        {
          'tile': ['size', 'maker'],
          'pipe': [],
        },
        ['size', 'maker'],
      ),
    );
    expect(await main.exists('_system/settings/$old'), isFalse);
  });

  test('a project does not leave a vault that others are in', () async {
    final now = DateTime.utc(2026, 12, 2);
    Future<void> share(VaultStorage storage) async {
      await createGroupSpace(
        storage,
        const GroupSpace(
          id: 'g1',
          name: 'Main',
          members: [
            GroupMember(id: 'ann', name: 'Ann', role: GroupRole.owner),
            GroupMember(id: 'ben', name: 'Ben'),
            GroupMember(id: 'cleo', name: 'Cleo'),
          ],
        ),
      );
      await writeGroupMe(storage, 'ann');
    }

    expect(await othersInVault(main), isFalse);
    await share(main);
    expect(await othersInVault(main), isTrue);
    final before = await _all(main);
    await expectLater(move(), throwsA(isA<ProjectNotMoved>()));
    expect(await _all(main), before);
    await move(
      keep: true,
      to: LocalVaultStorage(Directory('${folder.path}/c')),
    );

    await markGroupLeft(main, 'ben', now: now);
    expect(await othersInVault(main), isTrue);
    await markGroupLeft(main, 'ann', now: now);
    expect(await othersInVault(main), isFalse, reason: 'this person left');
    await markGroupLeft(main, 'ann', now: now, back: true);
    await markGroupLeft(main, 'ben', now: now, back: true);
    expect(await othersInVault(main), isTrue);
    await endGroupSpace(main, now: now);
    expect(await othersInVault(main), isFalse, reason: 'sharing has ended');
    final ended = await main.readText(groupSpacePath);
    await main.writeText(groupSpacePath, '{"schema": 1, "id"');
    expect(await othersInVault(main), isTrue, reason: 'the list is damaged');
    await main.writeText(groupSpacePath, ended);
    await move();
    expect(await main.exists('notes/plan.typ'), isFalse);

    // Nor does it leave a vault of its own that others are in by now.
    await share(own);
    final left = await _all(main);
    await expectLater(
      back(),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('Other'), contains('back from Recently deleted')),
        ),
      ),
    );
    expect(await _all(main), left);
    await endGroupSpace(own, now: now);
    await back();
    expect(await main.exists('notes/plan.typ'), isTrue);
  });

  test('a project page that was deleted there takes the short one', () async {
    await move();
    await deleteThere('notes/kitchen.typ');
    await back();
    expect(await main.exists('notes/kitchen.typ'), isFalse);
    expect(await main.exists('notes/plan.typ'), isTrue);
  });
}
