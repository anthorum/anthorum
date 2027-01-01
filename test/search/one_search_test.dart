import 'dart:io';

import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/search_index.dart' show SearchMatch;
import 'package:flutter_test/flutter_test.dart';

import '../../packages/anthorum_core/test/support/search_questions.dart';
import '../support/temp_dir.dart';

/// The Search screen and the Library both ask [WorkspaceController.searchNotes],
/// with the vault worker as in the app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late WorkspaceController controller;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('one_search_');
    controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) async => '',
    );
    await controller.openVault(VaultEntry(id: 'v', name: 'v', path: root.path));
    final clock = Stopwatch()..start();
    while (controller.index == null) {
      if (clock.elapsed > const Duration(seconds: 20)) fail(controller.status);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    for (final MapEntry(key: path, value: source) in searchPages.entries) {
      final file = File('${root.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(source);
    }
    await controller.refreshIndex(always: true);
  });
  tearDown(() async {
    await controller.shutdown();
    controller.dispose();
    await deleteTempDir(root);
  });

  /// The pages, as the Search screen asks and as the Library does.
  Future<List<String>> search(String query) async => [
    for (final hit in await controller.searchNotes(query)) hit.path,
  ];
  Future<Set<String>> library(String query) async => {
    for (final hit in await controller.searchNotes(query, limit: 1000))
      hit.path,
  };

  test('Search and the Library find the same pages', () async {
    for (final MapEntry(key: question, value: path)
        in searchQuestions.entries) {
      final found = await search(question);
      expect(found.firstOrNull, path, reason: question);
      expect(await library(question), found.toSet(), reason: question);
    }
  });

  test(
    'a whole question finds its page in Search, no more in a list',
    () async {
      const question = 'who did we meet at the harbour, was it Maria?';
      final hits = await controller.searchNotes(question, someWords: true);
      expect(hits.first.path, 'notes/person.typ');
      expect(hits.first.matchedIn, SearchMatch.someWords);
      expect(await library(question), isEmpty);
    },
  );

  test('a whole question finds its page also right after an edit', () async {
    const path = 'notes/person.typ';
    controller.recentWrites.add(
      path,
      '${searchPages[path]!}\nOne more line.\n',
    );
    final hits = await controller.searchNotes(
      'who did we meet at the harbour, was it Maria?',
      someWords: true,
    );
    expect(hits.map((hit) => hit.path), contains(path));
  });

  test('a page saved after the scan is found, its old text is not', () async {
    const path = 'notes/zebra.typ';
    controller.recentWrites.add(
      path,
      searchPages[path]!.replaceFirst('A zebra', 'Uma girafa é rápida'),
    );
    expect(await search('rapida girafa'), [path]);
    expect(await library('rapida girafa'), {path});
    expect(await search('zebra'), isNot(contains(path)));
    controller.recentWrites.add(path, null);
    expect(await search('animals'), isEmpty);
  });

  test('a stopped worker is replaced and the search answers', () async {
    // The search file is made by the first question.
    expect(await search('pumpkin soup'), contains('notes/recipe.typ'));
    await controller.worker!.flushSearch();
    await controller.worker!.kill();
    expect(await search('pumpkin soup'), contains('notes/recipe.typ'));
  });
}
