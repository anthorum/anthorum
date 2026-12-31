@Tags(['extension'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';

String _page(String id, String kind, {String header = '', String body = ''}) =>
    '#import "/_system/anthorum.typ" as anthorum\n'
    '#show: anthorum.note.with(id: "$id", title: "$id", kind: "$kind"$header)\n\n'
    '= $id\n\n$body\n';

/// Writes the content number [n] of one extension.
typedef _Write = Future<void> Function(WorkspaceController app, int n);

_Write _pages(String folder, String Function(int n) page) =>
    (app, n) => app.vault!.saveNote('$folder/page-$n.typ', page(n));

/// The first content of each extension (SIM.4).
final _content = <String, _Write>{
  'family': _pages(
    'notes',
    (n) => _page(
      'kim-$n',
      'person',
      header: ', properties: ("parents": ("[[ana|Ana Example]]",))',
    ),
  ),
  'flashcards': _pages(
    'notes',
    (n) => _page(
      'words-$n',
      'note',
      header: ', tags: ("flashcards",)',
      body: 'takk :: thank you',
    ),
  ),
  'research': _pages('articles', (n) => _page('moss-$n', 'article')),
  'web': _pages('articles', (n) => _page('moss-$n', 'article')),
  'books': _pages(
    'notes/books/Made-up Book',
    (n) => _page('chapter-$n', 'note'),
  ),
  'highlights': _pages('notes', (n) => _page('book-$n', 'book')),
  'news': _pages('notes/records', (n) => _page('draft-$n', 'news-item')),
  'scan': _pages(
    'scans',
    (n) => renderScanCollectionNote(
      ScanCollection(id: 'forms-$n', name: 'Forms', type: 'any'),
    ),
  ),
  'ai': (app, n) async {
    await app.vault!.storage.writeText(
      aiSettingsFile,
      jsonEncode({
        'schema': 1,
        'connections': [
          {'id': 'home-$n', 'url': 'http://example.org:11434'},
        ],
      }),
    );
    // As when the file comes from another device or with a pack.
    await app.reloadKindRegistry();
  },
};

/// Pages of a vault that uses no extension.
const _plain = {
  'notes/ana.typ': 'person',
  'notes/shop.typ': 'place',
  'notes/list.typ': 'note',
};

Future<WorkspaceController> _open(Directory root) async {
  final app = WorkspaceController(
    taskScheduler: TaskScheduler(),
    inspector: ScanInspector(),
    reconcileTasks: (_) async {},
    extensionInUse: (_) async => false,
  );
  await app.openVault(
    VaultEntry(id: 'mine', name: 'My notes', path: '${root.path}/vault'),
    storage: LocalVaultStorage(Directory('${root.path}/vault')),
  );
  await _look(app);
  return app;
}

/// Reads the vault again, as after every save.
Future<void> _look(WorkspaceController app) async {
  await app.refreshIndex(updateStatus: false, always: true);
  await pumpEventQueue();
}

/// The ways in of the extension [id] that show now.
Set<Surface> _ways(WorkspaceController app, String id) => {
  for (final surface in Surface.values)
    if (surface.owner == id && app.shows(surface)) surface,
};

Set<Surface> _all(String id) => {
  for (final surface in Surface.values)
    if (surface.owner == id) surface,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late WorkspaceController app;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shown-by-content');
    app = await _open(root);
    for (final MapEntry(key: path, value: kind) in _plain.entries) {
      await app.vault!.saveNote(path, _page(path.split('/').last, kind));
    }
    await _look(app);
    // The app marks the vault as looked at in the background: a test that
    // writes the same file before that would lose its text.
    final waited = Stopwatch()..start();
    while (!await extensionsInferred(app.vault!.storage)) {
      if (waited.elapsed > const Duration(seconds: 20)) fail('never looked at');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await pumpEventQueue();
  });
  tearDown(() async {
    app.dispose();
    await deleteTempDir(root);
  });

  Future<void> restart() async {
    app.dispose();
    app = await _open(root);
  }

  test('every extension has a first content or a switch', () {
    expect({
      ..._content.keys,
      ...switchedExtensions,
    }, optionalBuiltInExtensions.keys.toSet());
    expect(
      builtInExtensionStarts.keys.toSet(),
      _content.keys.toSet(),
      reason: 'Settings says what brings it into sight',
    );
  });

  for (final MapEntry(key: id, value: write) in _content.entries) {
    test(
      '$id shows with its first content, until it is switched off',
      () async {
        // A new vault with plain pages.
        expect(app.enabledExtensions.value, isEmpty);
        expect(_ways(app, id), isEmpty);

        // Its first content: there at once, and nothing is written for it.
        await write(app, 1);
        await _look(app);
        expect(app.enabledExtensions.value, contains(id));
        expect(_ways(app, id), _all(id));
        final storage = app.vault!.storage;
        expect(await readExtensionChoices(storage), isEmpty);
        await restart();
        expect(app.enabledExtensions.value, contains(id));

        // Switched off by hand: more content and a restart don't bring it back.
        await app.setExtensionEnabled(id, false);
        expect(_ways(app, id), isEmpty);
        await write(app, 2);
        await _look(app);
        expect(app.enabledExtensions.value, isNot(contains(id)));
        await restart();
        expect(app.enabledExtensions.value, isNot(contains(id)));
        expect(_ways(app, id), isEmpty);
        // It has its content still, so Settings keeps it with the used ones.
        expect(app.usedExtensions, contains(id));
      },
    );
  }

  for (final id in optionalBuiltInExtensions.keys) {
    test('$id stays on in a vault that had it on', () async {
      // As version 0.52 wrote it.
      await app.vault!.storage.writeText(
        extensionSettingsPath,
        jsonEncode({
          'enabled': {id: true},
          'inferred': 1,
        }),
      );
      await restart();
      expect(app.usedExtensions, isEmpty);
      expect(app.enabledExtensions.value, {id});
      expect(_ways(app, id), _all(id));
    });
  }

  test('Developer and OpenLabTwin come only by their switch', () async {
    // A vault that is marked as new.
    await applyInferredExtensions(app.vault!.storage, const {});
    await restart();
    for (final kind in ['equipment', 'loan', 'software', 'fact']) {
      await app.vault!.saveNote('notes/$kind.typ', _page(kind, kind));
    }
    await _look(app);
    expect(app.usedExtensions, switchedExtensions);
    expect(app.enabledExtensions.value, isEmpty);
    await app.setExtensionEnabled('dev', true);
    expect(app.enabledExtensions.value, {'dev'});
  });

  test('a link that waits already shows Articles', () async {
    app.linksWait = true;
    await pumpEventQueue();
    expect(app.shows(Surface.libraryArticles), isTrue);
    app.linksWait = false;
    await pumpEventQueue();
    expect(app.shows(Surface.libraryArticles), isFalse);
  });

  test('a kept PDF is a book, no research', () {
    NoteRef paper(String body) =>
        scanNote('notes/stairs.typ', _page('stairs', 'paper', body: body));
    expect(
      extensionsUsed([
        paper('#anthorum.attachment("/assets/books/stairs.pdf")[PDF]'),
      ]),
      {'books'},
    );
    expect(extensionsUsed([paper('Read in May.')]), {'research'});
  });

  test('a tag typed in a page makes it a page of cards', () {
    final typed = scanNote(
      'notes/words.typ',
      _page('words', 'note', body: '#anthorum.tag("flashcards")'),
    );
    expect(extensionsUsed([typed]), {'flashcards'});
  });

  test('it goes when its last content goes', () async {
    await _content['flashcards']!(app, 1);
    await _look(app);
    expect(app.enabledExtensions.value, {'flashcards'});
    await app.vault!.storage.delete('notes/page-1.typ');
    await _look(app);
    expect(app.enabledExtensions.value, isEmpty);
  });

  test('empty family fields are no family', () {
    NoteRef person(Object? parents) => NoteRef(
      id: 'kim',
      path: 'notes/kim.typ',
      title: 'Kim Example',
      kind: 'person',
      outgoingLinks: const [],
      properties: {'parents': parents},
    );
    expect(
      extensionsUsed([person(null), person(''), person(const [])]),
      isEmpty,
    );
    expect(extensionsUsed([person('Ana Example')]), {'family'});
  });
}
