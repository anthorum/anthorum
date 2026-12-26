import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/retrieval/note_chunk_sync.dart';
import 'package:anthorum/retrieval/semantic_model.dart';
import 'package:anthorum/retrieval/semantic_search_controller.dart';

import '../support/semantic_pages.dart';

List<int> _vector(double x, double y) =>
    Float32List.fromList([x, y]).buffer.asUint8List().toList(growable: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('not-installed models do not produce vector results', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    final root = await Directory.systemTemp.createTemp('semantic-test-');
    addTearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });
    final pages = FakePages();
    final store = SemanticModelStore(
      root,
      manifest: const [
        SemanticModelFile('model_O4.onnx', 1, 'x'),
        SemanticModelFile('tokenizer.json', 1, 'y'),
      ],
    );
    final controller = SemanticSearchController(
      db: db,
      modelRoot: root,
      modelStore: store,
      pages: pages.call,
      passageEmbedderFactory: (_, _) =>
          (_) async => _vector(1, 0),
      queryEmbedderFactory: (_, _) =>
          (_) async => _vector(1, 0),
    );
    addTearDown(controller.dispose);
    await controller.init();
    expect(controller.ready, isFalse);
    expect(await controller.searchNotes('anything'), isEmpty);
  });

  test('indexes notes and maps vector hits to their paths', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    final root = await Directory.systemTemp.createTemp('semantic-test-');
    addTearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });
    await File('${root.path}/model_O4.onnx').writeAsString('x');
    await File('${root.path}/tokenizer.json').writeAsString('y');
    await File('${root.path}/verified').writeAsString('verified');
    final pages = FakePages();
    final store = SemanticModelStore(
      root,
      manifest: const [
        SemanticModelFile('model_O4.onnx', 1, 'x'),
        SemanticModelFile('tokenizer.json', 1, 'y'),
      ],
    );
    pages.sources['notes/alpha.typ'] =
        '#show: tylog.note.with(id: "alpha", title: "Alpha")\nalpha';
    final started = Completer<void>();
    final release = Completer<void>();
    var factories = 0;
    final controller = SemanticSearchController(
      db: db,
      modelRoot: root,
      modelStore: store,
      pages: pages.call,
      passageEmbedderFactory: (_, _) {
        factories++;
        return (text) async {
          if (!started.isCompleted) started.complete();
          await release.future;
          return _vector(text.contains('alpha') ? 1 : 0, 0);
        };
      },
      queryEmbedderFactory: (_, _) =>
          (_) async => _vector(1, 0),
    );
    addTearDown(controller.dispose);
    await controller.init();
    final indexing = controller.refreshNotes();
    await started.future;
    // Workspace notifications, resume, and progress cannot start a second
    // stamp/content sync while this indexing flight is running.
    for (var i = 0; i < 20; i++) {
      expect(identical(controller.refreshNotes(), indexing), isTrue);
    }
    expect(factories, 1);
    release.complete();
    await indexing;
    expect(controller.ready, isTrue);
    expect(
      (await controller.searchNotes('alpha')).single.id,
      'notes/alpha.typ',
    );
  });

  test('the closest passage comes first', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    final root = await Directory.systemTemp.createTemp('semantic-test-');
    addTearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });
    await File('${root.path}/model_O4.onnx').writeAsString('x');
    await File('${root.path}/tokenizer.json').writeAsString('y');
    await File('${root.path}/verified').writeAsString('verified');
    final pages = FakePages();
    // The best one is neither first by name nor by the time it was written.
    pages.sources['notes/a.typ'] = 'far';
    pages.sources['notes/m.typ'] = 'near';
    pages.sources['notes/z.typ'] = 'between';
    final controller = SemanticSearchController(
      db: db,
      modelRoot: root,
      modelStore: SemanticModelStore(
        root,
        manifest: const [
          SemanticModelFile('model_O4.onnx', 1, 'x'),
          SemanticModelFile('tokenizer.json', 1, 'y'),
        ],
      ),
      pages: pages.call,
      passageEmbedderFactory: (_, _) =>
          (text) async => switch (text) {
            _ when text.contains('near') => _vector(1, 0),
            _ when text.contains('between') => _vector(1, 1),
            _ => _vector(0.1, 1),
          },
      queryEmbedderFactory: (_, _) =>
          (_) async => _vector(1, 0),
    );
    addTearDown(controller.dispose);
    await controller.init();
    await controller.refreshNotes();
    expect((await controller.citations('word')).map((c) => c.sourceLocator), [
      'notes/m.typ',
      'notes/z.typ',
      'notes/a.typ',
    ]);
  });

  test('resync reads only changed notes and drops deleted ones', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    final root = await Directory.systemTemp.createTemp('semantic-test-');
    addTearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });
    await File('${root.path}/model_O4.onnx').writeAsString('x');
    await File('${root.path}/tokenizer.json').writeAsString('y');
    await File('${root.path}/verified').writeAsString('verified');
    final pages = FakePages();
    final store = SemanticModelStore(
      root,
      manifest: const [
        SemanticModelFile('model_O4.onnx', 1, 'x'),
        SemanticModelFile('tokenizer.json', 1, 'y'),
      ],
    );
    for (final name in ['alpha', 'beta']) {
      pages.sources['notes/$name.typ'] =
          '#show: tylog.note.with(id: "$name", title: "$name")\n$name';
    }
    final embedded = <String>[];
    final controller = SemanticSearchController(
      db: db,
      modelRoot: root,
      modelStore: store,
      pages: pages.call,
      passageEmbedderFactory: (_, _) => (text) async {
        embedded.add(text);
        return _vector(1, 0);
      },
      queryEmbedderFactory: (_, _) =>
          (_) async => _vector(1, 0),
    );
    addTearDown(controller.dispose);
    await controller.init();
    await controller.refreshNotes();
    expect(embedded.where((text) => text.startsWith('#show:')), hasLength(2));

    embedded.clear();
    await controller.refreshNotes(); // nothing changed
    expect(embedded, isEmpty);

    pages.sources['notes/alpha.typ'] =
        '#show: tylog.note.with(id: "alpha", title: "alpha")\nalpha v2';
    await controller.refreshNotes();
    expect(embedded.single, contains('alpha v2'));

    pages.sources.remove('notes/beta.typ');
    await controller.refreshNotes();
    final paths = (await controller.searchNotes('q')).map((hit) => hit.id);
    expect(paths, ['notes/alpha.typ']);
  });

  test(
    'a new start reads only what changed and embeds nothing twice',
    () async {
      final db = AnthorumDatabase(NativeDatabase.memory());
      final root = await Directory.systemTemp.createTemp('semantic-test-');
      addTearDown(() async {
        await db.close();
        await root.delete(recursive: true);
      });
      for (final name in ['model_O4.onnx', 'tokenizer.json', 'verified']) {
        await File('${root.path}/$name').writeAsString('x');
      }
      await File('${root.path}/verified').writeAsString('verified');
      final pages = FakePages();
      for (final name in ['alpha', 'beta', 'gamma']) {
        pages.sources['notes/$name.typ'] = 'Text of $name';
      }
      final embedded = <String>[];
      Future<SemanticSearchController> start() async {
        final controller = SemanticSearchController(
          db: db,
          modelRoot: root,
          pages: pages.call,
          modelStore: SemanticModelStore(
            root,
            manifest: const [
              SemanticModelFile('model_O4.onnx', 1, 'x'),
              SemanticModelFile('tokenizer.json', 1, 'y'),
            ],
          ),
          passageEmbedderFactory: (_, _) => (text) async {
            embedded.add(text);
            return _vector(1, 0);
          },
          queryEmbedderFactory: (_, _) =>
              (_) async => _vector(1, 0),
        );
        addTearDown(controller.dispose);
        await controller.init();
        await controller.refreshNotes();
        return controller;
      }

      // Passages of an older version have no stamp: every page is read once
      // more, and no vector is made again.
      await syncNoteChunks(db, {
        for (final MapEntry(:key, :value) in pages.sources.entries)
          key: (title: pageTitle(key), text: value),
      });
      await start();
      expect(embedded, hasLength(3));
      expect(pages.read, hasLength(3));
      pages.read.clear();
      embedded.clear();

      await start();
      expect(pages.read, isEmpty);
      expect(embedded, isEmpty);

      // Changed, removed and moved outside the app, by a sync for example.
      pages.sources['notes/alpha.typ'] = 'New text';
      pages.sources.remove('notes/beta.typ');
      final last = await start();
      expect(pages.read, ['notes/alpha.typ']);
      expect(embedded, ['New text']);
      expect(
        (await last.searchNotes('q')).map((hit) => hit.id),
        unorderedEquals(['notes/alpha.typ', 'notes/gamma.typ']),
      );

      // No index yet, or a folder that can't be reached: nothing is lost.
      final kept = {...pages.sources};
      pages.sources.clear();
      await last.refreshNotes();
      pages
        ..open = false
        ..sources.addAll(kept);
      await last.refreshNotes();
      expect(await last.searchNotes('q again'), hasLength(2));
    },
  );

  test('the last page deleted takes its text out, a lost folder not; PDF text '
      'is not prepared', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    final root = await Directory.systemTemp.createTemp('semantic-test-');
    addTearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });
    for (final name in ['model_O4.onnx', 'tokenizer.json', 'verified']) {
      await File('${root.path}/$name').writeAsString('x');
    }
    await db.customStatement(
      "INSERT INTO sources (id, kind, created_at_ms, updated_at_ms) "
      "VALUES ('p', 'pdf', 1, 1)",
    );
    await db.customStatement(
      "INSERT INTO source_versions (id, source_id, sha256, status, pages_json, "
      "created_at_ms) VALUES ('v', 'p', 'x', 'extracted', '[]', 1)",
    );
    await db.customStatement(
      "INSERT INTO chunks (id, source_version_id, start_offset, end_offset, "
      "content, sha256) VALUES ('c', 'v', 0, 3, 'pdf', 'x')",
    );
    final pages = FakePages()..sources['notes/a.typ'] = 'Text';
    final embedded = <String>[];
    final controller = SemanticSearchController(
      db: db,
      modelRoot: root,
      pages: pages.call,
      modelStore: SemanticModelStore(
        root,
        manifest: const [
          SemanticModelFile('model_O4.onnx', 1, 'x'),
          SemanticModelFile('tokenizer.json', 1, 'y'),
        ],
      ),
      passageEmbedderFactory: (_, _) => (text) async {
        embedded.add(text);
        return _vector(1, 0);
      },
    );
    addTearDown(controller.dispose);
    await controller.init();
    await controller.refreshNotes();
    expect(embedded, ['Text']);
    expect(await db.select(db.chunks).get(), hasLength(1));

    pages.sources.clear();
    await controller.refreshNotes();
    expect(await db.select(db.chunks).get(), hasLength(1));
    pages.reachable = true;
    await controller.refreshNotes();
    expect(await db.select(db.chunks).get(), isEmpty);
  });
}
