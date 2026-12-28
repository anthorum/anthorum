import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum/widgets/work_surface.dart';

void main() {
  const unread = NoteRef(
    id: 'a1',
    path: 'articles/Fresh.typ',
    title: 'Fresh',
    kind: 'article',
    outgoingLinks: [],
    tags: ['Inbox'],
    properties: {'status': 'processed', 'relevance': 'high'},
    modifiedMillis: 3000,
  );
  const reading = NoteRef(
    id: 'a2',
    path: 'articles/Halfway.typ',
    title: 'Halfway',
    kind: 'article',
    outgoingLinks: [],
    tags: ['Inbox'],
    properties: {'status': 'reading'},
    modifiedMillis: 2000,
  );
  const summarized = NoteRef(
    id: 'a3',
    path: 'articles/Done.typ',
    title: 'Done',
    kind: 'article',
    outgoingLinks: [],
    properties: {'status': 'summarized'},
    modifiedMillis: 1000,
  );
  const plainNote = NoteRef(
    id: 'n1',
    path: 'notes/Not an article.typ',
    title: 'Not an article',
    kind: 'note',
    outgoingLinks: [],
  );

  Widget shelf({Future<void> Function(NoteRef note)? onDeleteArticle}) =>
      MaterialApp(
        home: Scaffold(
          body: LibraryView(
            calendar: const [],
            dayMarks: (daily: <String>{}, refs: <String>{}),
            index: VaultIndex(
              notesByPath: {
                for (final n in [unread, reading, summarized, plainNote])
                  n.path: n,
              },
              backlinksByTarget: const {},
              tasks: const [],
            ),
            progressByPath: const {'articles/Halfway.typ': 0.4},
            onOpenPath: (_) {},
            onOpenDay: (_) {},
            onSetTaskStatus: (_, _) async {},
            onSetReadStatus: (_, _) async {},
            onSetRelevance: (_, _) async {},
            onCreateNote: (_) {},
            onCreateEntity: () {},
            onImportMarkdownArticles: () async {},
            onReadPath: (_) {},
            onDeleteArticle: onDeleteArticle ?? (_) async {},
          ),
        ),
      );

  testWidgets('long-press opens article actions without deleting', (
    tester,
  ) async {
    final deleted = <String>[];
    await tester.pumpWidget(
      shelf(onDeleteArticle: (note) async => deleted.add(note.path)),
    );
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Fresh'));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);
    expect(find.text('Delete article'), findsOneWidget);

    await tester.ensureVisible(find.text('Delete article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete article'));
    await tester.pumpAndSettle();
    expect(deleted, ['articles/Fresh.typ']);
  });

  testWidgets('article list leaves room for the New button', (tester) async {
    await tester.pumpWidget(shelf());
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    final list = find.ancestor(
      of: find.text('Done'),
      matching: find.byType(ListView),
    );
    await tester.drag(list, const Offset(0, -1000));
    await tester.pumpAndSettle();
    final lastRow = find.ancestor(
      of: find.text('Done'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: lastRow, matching: find.byIcon(AppIcons.overflow)),
      findsOneWidget,
    );
    final padding = tester.widget<ListView>(list).padding;
    expect(
      padding?.resolve(TextDirection.ltr).bottom,
      greaterThanOrEqualTo(88),
    );
  });
}
