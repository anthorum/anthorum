// A made-up project leaves the main vault and comes back; a copy that is not
// right, a refused write or a stop halfway takes nothing away.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/removed_by_hand.dart';
import 'package:anthorum_core/write_turns.dart';
import 'package:test/test.dart';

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

void main() {
  late Directory folder;
  late LocalVaultStorage main, own;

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
    return moveProject(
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
  }

  Future<void> back() => putProjectBack(
    main: main,
    from: own,
    id: 'title-kitchen',
    device: 'here',
  );

  test('bibliography merge waits for a write turn', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final held = inWriteTurn(own, '_system/bibliography.yml', () async {
      entered.complete();
      await release.future;
      await own.writeText('_system/bibliography.yml', 'new2022:\n  title: New\n');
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
    expect(moved.id, 'title-kitchen');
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
      ['kitchen', 'Title kitchen', 'project', 'Cook room', 'title-kitchen'],
    );
    expect((await readMounts(main)).single.source.path, '${folder.path}/own');
    expect((await movedProjects(main)).keys, ['title-kitchen']);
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
    final both = CompositeVaultStorage(main, {'title-kitchen': own});
    final index = await scanVaultStorage(both);
    expect(sharedNoteIds(index.notes), isEmpty);
    expect(
      index.notes.where((n) => n.path.startsWith('ext/')).map((n) => n.id),
      unorderedEquals(['plan', 'below', 'field']),
    );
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
    expect(await main.exists('.anthorum/undo/moved-title-kitchen'), isFalse);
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
    await main.writeText('.anthorum/undo/moved-title-kitchen/working', '');
    expect(await settleProjectMoves(main, device: 'here'), {
      'title-kitchen': 'Title kitchen',
    });
    expect(await _all(main), before);
    expect(await settleProjectMoves(main, device: 'here'), isEmpty);
  });

  test('the kept copies go after 30 days, the project stays moved', () async {
    await move();
    const kept = '.anthorum/undo/moved-title-kitchen';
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
    await own.delete('notes/field.typ');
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
    final moved = await move();
    expect(moved.id, 'title-kitchen-2');
    expect(await readMounts(main), hasLength(2));
    await putProjectBack(
      main: main,
      from: own,
      id: 'title-kitchen-2',
      device: 'here',
    );
    await _pageIsBack(main, before);
    expect(await _all(main), before);
  });
}
