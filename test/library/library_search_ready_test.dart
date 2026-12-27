import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/models.dart';

NoteRef _shot(String id, String title) => NoteRef(
  id: id,
  path: 'screenshots/$id.typ',
  title: title,
  kind: 'screenshot',
  outgoingLinks: const [],
);

Widget _surface(
  List<NoteRef> notes,
  Future<Set<String>> Function(String) searchPaths, {
  required bool ready,
  required int revision,
}) => MaterialApp(
  home: Scaffold(
    body: LibraryView(
      searchOpen: true,
      searchPaths: searchPaths,
      searchReady: ready,
      searchRevision: revision,
      calendar: const [],
      dayMarks: (daily: <String>{}, refs: <String>{}),
      index: VaultIndex(
        notesByPath: {for (final n in notes) n.path: n},
        backlinksByTarget: const {},
        tasks: const [],
      ),
      progressByPath: const {},
      onOpenPath: (_) {},
      onOpenDay: (_) {},
      onSetTaskStatus: (_, _) async {},
      onSetReadStatus: (_, _) async {},
      onSetRelevance: (_, _) async {},
      onCreateNote: (_) {},
      onCreateEntity: () {},
      onImportMarkdownArticles: () async {},
      onReadPath: (_) {},
      onDeleteArticle: (_) async {},
    ),
  ),
);

void main() {
  final notes = [_shot('a', 'Concert'), _shot('b', 'Receipt')];

  testWidgets(
    'a query before search is ready shows Indexing search (W67.H-1)',
    (tester) async {
      var answer = <String>{};
      Future<Set<String>> paths(String q) async => answer;
      await tester.pumpWidget(
        _surface(notes, paths, ready: false, revision: 0),
      );
      await tester.pumpAndSettle();
      if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('kind-menu')));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-kind-Screenshots')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('screenshots-search')),
        'Оркестр',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Indexing search…'), findsOneWidget);
      expect(find.text('Nothing matches'), findsNothing);

      // The index finishes: the same query now answers without retyping.
      answer = {'screenshots/a.typ'};
      await tester.pumpWidget(_surface(notes, paths, ready: true, revision: 1));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Concert'), findsOneWidget);
      expect(find.text('Receipt'), findsNothing);
      expect(find.text('Indexing search…'), findsNothing);
    },
  );
}
