import 'dart:convert';
import 'dart:io';

import 'package:anthorum/audio/processing_policy.dart';
import 'package:anthorum/review/review_store.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum/table/create_table.dart';
import 'package:anthorum/write_turns.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// Files that hold several things are read, changed and written: two changes
/// at the same moment, or one and a sync, must both stay.
void main() {
  late LocalVaultStorage storage;

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('at-once-');
    addTearDown(() => deleteTempDir(dir));
    storage = LocalVaultStorage(dir);
  });

  test('saved searches', () async {
    final store = SavedSearchStore(storage);
    await Future.wait([
      for (final name in ['a', 'b', 'c'])
        store.add(SavedSearch(name: name, query: name)),
    ]);
    expect((await store.load()).map((s) => s.name), ['a', 'b', 'c']);
  });

  test('two saved searches of one name, from two devices', () async {
    final store = SavedSearchStore(storage);
    const own = SavedSearch(name: 'Late', query: 'late');
    const other = SavedSearch(name: 'Late', query: 'overdue');
    const third = SavedSearch(name: 'Late (2)', query: 'x');
    await store.save(const [own, other, third]); // As a sync joins them.
    final shown = await store.load();
    expect(shown.map((s) => s.name), ['Late', 'Late (3)', 'Late (2)']);
    expect(await store.remove(shown.first), [shown[1], third]);
    expect((await store.load()).map((s) => s.query), ['overdue', 'x']);
  });

  test('kinds', () async {
    await Future.wait([
      for (final kind in ['boat', 'ship'])
        writeKindRegistryEntry(storage, kind, icon: 'star', label: kind),
    ]);
    expect(
      (await readKindRegistry(storage)).keys,
      containsAll(['boat', 'ship']),
    );
  });

  test('extension choices', () async {
    final ids = optionalBuiltInExtensions.keys.take(2).toList();
    await Future.wait([
      for (final id in ids) writeExtensionChoice(storage, id, true),
    ]);
    expect(await readExtensionChoices(storage), {
      for (final id in ids) id: true,
    });
  });

  test('marks on a document', () async {
    final now = DateTime(2026, 12, 27);
    await Future.wait([
      for (final id in ['one', 'two'])
        saveAnnotation(
          storage,
          target: 'assets/paper.pdf',
          targetTitle: 'Paper',
          annotation: Annotation(
            id: id,
            target: 'assets/paper.pdf',
            kind: AnnotationKind.highlight,
            quote: id,
          ),
          now: now,
        ),
    ]);
    final marks = await saveAnnotation(
      storage,
      target: 'assets/paper.pdf',
      targetTitle: 'Paper',
      annotation: Annotation(
        id: 'three',
        target: 'assets/paper.pdf',
        kind: AnnotationKind.highlight,
        quote: 'three',
      ),
      now: now,
    );
    expect(marks.map((m) => m.id).toSet(), {'one', 'two', 'three'});
  });

  test('a choice about recordings waits for a sync of the same file', () async {
    final sync = inWriteTurn(storage, processingSettingsPath, () async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await storage.createDirectory('_system/settings');
      await storage.writeText(
        processingSettingsPath,
        jsonEncode({'schema': 1, 'other': true}),
      );
    });
    await Future.wait([sync, writeAudioPolicy(storage, const AudioPolicy())]);
    final file = jsonDecode(await storage.readText(processingSettingsPath));
    expect(file, allOf(containsPair('other', true), contains('audio')));
  });

  test('two new tables of one name', () async {
    final made = await Future.wait([
      createDataTable(storage, 'List', 2),
      createDataTable(storage, 'List', 3),
    ]);
    expect(made.toSet(), hasLength(2));
  });
}
