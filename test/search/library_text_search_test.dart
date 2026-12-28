import 'dart:async';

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
  Future<Set<String>> Function(String) searchPaths,
) => MaterialApp(
  home: Scaffold(
    body: LibraryView(
      searchOpen: true,
      searchPaths: searchPaths,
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

Future<void> _openShots(WidgetTester tester) async {
  if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
    await tester.tap(find.byKey(const Key('kind-menu')));
  }
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('library-kind-Screenshots')));
  await tester.pumpAndSettle();
}

void main() {
  final notes = [_shot('a', 'Concert'), _shot('b', 'Receipt')];

  testWidgets('Screenshots tab finds a note by body text via searchPaths', (
    tester,
  ) async {
    await tester.pumpWidget(
      _surface(
        notes,
        (q) async => q == 'Оркестр' ? {'screenshots/a.typ'} : <String>{},
      ),
    );
    await tester.pumpAndSettle();
    await _openShots(tester);
    await tester.enterText(
      find.byKey(const Key('screenshots-search')),
      'Оркестр',
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('Concert'), findsOneWidget);
    expect(find.text('Receipt'), findsNothing);
  });

  testWidgets('a stale searchPaths answer is ignored', (tester) async {
    final first = Completer<Set<String>>();
    await tester.pumpWidget(
      _surface(notes, (q) {
        if (q == 'a') return first.future;
        return Future.value(<String>{'screenshots/b.typ'});
      }),
    );
    await tester.pumpAndSettle();
    await _openShots(tester);
    final field = find.byKey(const Key('screenshots-search'));
    await tester.enterText(field, 'a');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(field, 'ab');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    first.complete({'screenshots/a.typ'});
    await tester.pumpAndSettle();
    expect(find.text('Receipt'), findsOneWidget);
    expect(find.text('Concert'), findsNothing);
  });
}
