import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/review/review_store.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/reading_mode.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show Annotation, AnnotationKind, LocalVaultStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

Future<void> _noStartup() async {}

/// The marks of reading mode belong to one page of one vault.
void main() {
  const path = 'notes/a.typ';

  Future<void> mark(LocalVaultStorage storage, String id) => saveAnnotation(
    storage,
    target: 'a',
    targetTitle: 'A',
    now: DateTime(2026, 12, 25),
    annotation: Annotation(
      id: id,
      target: 'a',
      kind: AnnotationKind.highlight,
      quote: 'archive',
    ),
  );

  testWidgets('another vault and a synced review note are read again', (
    tester,
  ) async {
    Future<LocalVaultStorage> make(String name) async {
      final dir = await Directory.systemTemp.createTemp('marks-$name');
      addTearDown(() => deleteTempDir(dir));
      final storage = LocalVaultStorage(dir);
      await storage.writeText(
        path,
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "a", title: "A")\n\nThe archive keeps.\n',
      );
      return storage;
    }

    final one = (await tester.runAsync(() => make('one')))!;
    final two = (await tester.runAsync(() => make('two')))!;
    await tester.runAsync(() => mark(one, 'first'));

    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _noStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));

    Future<List<String>> shown() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      return [
        for (final a
            in tester.widget<ReadingMode>(find.byType(ReadingMode)).annotations)
          a.id,
      ];
    }

    Future<void> open(LocalVaultStorage storage) async {
      home.workspace.vault = Vault.withStorage(storage);
      home.workspace.index = await tester.runAsync(
        () => scanVaultStorage(storage),
      );
      home.workspace.note = path;
      home.mode = 'read';
      home.workspace.notifyListeners();
      await tester.pump();
    }

    await open(one);
    expect(await shown(), ['first']);

    // A sync brings a mark: the vault's files changed.
    await tester.runAsync(() => mark(one, 'second'));
    home.workspace.indexRevision++;
    home.workspace.notifyListeners();
    expect(await shown(), ['first', 'second']);

    // The page on the same path in another vault has no marks.
    await open(two);
    expect(await shown(), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
