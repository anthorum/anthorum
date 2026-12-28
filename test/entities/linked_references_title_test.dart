import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/index_views.dart';
import 'package:anthorum/widgets/linked_references.dart';
import 'package:anthorum_core/scanner.dart' show PagePart, Passage;

void main() {
  testWidgets('uses a custom title when provided and keeps the default', (
    tester,
  ) async {
    const index = VaultIndex(notesByPath: {}, backlinksByTarget: {});

    Future<void> pump({String? title}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LinkedReferences(
              title: title,
              backlinks: const ['notes/thought.typ'],
              index: index,
              targets: const {'paper'},
              readSource: (_) async => '',
              onOpenPath: (_) {},
            ),
          ),
        ),
      );
    }

    await pump(title: 'Thoughts elsewhere');
    expect(find.text('Thoughts elsewhere (1)'), findsOneWidget);

    await pump();
    expect(find.text('Pages that link here (1)'), findsOneWidget);
  });

  testWidgets('a page with sections groups its references by part', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const sources = {
      'daily/a.typ': 'x #tylog.ref-note("ch2", heading: "Memory models")[2.3]',
      'daily/b.typ':
          'y #tylog.ref-note("ch2", label: "ch2-p4-a3f")[p. 4]\n\n'
          'z #tylog.ref-note("ch2", heading: "Memory models")[again]',
      'daily/c.typ': 'w #tylog.ref-note("ch2")[Ch 2]',
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkedReferences(
            initiallyExpanded: true,
            backlinks: sources.keys.toList(),
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            targets: const {'ch2'},
            parts: const [
              PagePart.heading('Memory models', 2),
              PagePart.heading('Unlinked section', 2),
              PagePart.passage(
                Passage(id: 'ch2-p4-a3f', page: 4, quote: 'the buffer'),
              ),
            ],
            readSource: (path) async => sources[path]!,
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final headers = tester
        .widgetList<Text>(find.byKey(const Key('linked-part')))
        .map((t) => t.data)
        .toList();
    expect(headers, [
      'Whole page (1)',
      'Memory models (2)',
      'p. 4: “the buffer” (1)',
    ]);
    expect(find.text('x 2.3'), findsOneWidget);
    expect(find.text('z again'), findsOneWidget);
  });

  testWidgets('a page that cannot be read hides no other reference', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkedReferences(
            initiallyExpanded: true,
            backlinks: const ['daily/a.typ', 'daily/b.typ'],
            citedIn: const ['daily/a.typ'],
            citeKey: 'key',
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            targets: const {'ch2'},
            parts: const [PagePart.heading('Memory models', 2)],
            readSource: (path) async => path == 'daily/a.typ'
                ? throw StateError('no')
                : 'w #tylog.ref-note("ch2")[Ch 2]',
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('w Ch 2'), findsOneWidget);
    expect(find.text('daily/a.typ'), findsNWidgets(2));
  });

  testWidgets('only whole-page links show no part headers', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkedReferences(
            initiallyExpanded: true,
            backlinks: const ['daily/c.typ'],
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            targets: const {'ch2'},
            parts: const [PagePart.heading('Memory models', 2)],
            readSource: (_) async => 'w #tylog.ref-note("ch2")[Ch 2]',
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('linked-part')), findsNothing);
    expect(find.text('w Ch 2'), findsOneWidget);
  });

  testWidgets('a paper page lists each citing note once under Cited in', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const chapter = 'projects/thesis/thesis/chapters/01.typ';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkedReferences(
            initiallyExpanded: true,
            title: 'Thoughts elsewhere',
            backlinks: const [],
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            targets: const {'paper'},
            parts: const [PagePart.heading('My thoughts', 1)],
            citedIn: const [chapter],
            citeKey: 'Baddeley2000',
            readSource: (_) async =>
                'As #cite(<Baddeley2000>) shows.\n\nAgain @Baddeley2000.',
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cited in (1)'), findsOneWidget);
    expect(find.text(chapter), findsOneWidget);
  });

  testWidgets('collapse survives the panel being rebuilt (window resize)', (
    tester,
  ) async {
    Widget panel() => LinkedReferences(
      title: 'Resize check',
      backlinks: const ['notes/thought.typ'],
      index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
      targets: const {'paper'},
      readSource: (_) async => '',
      onOpenPath: (_) {},
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: panel())));
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    await tester.tap(find.text('Resize check (1)'));
    await tester.pump();
    expect(find.byIcon(Icons.expand_more), findsOneWidget);

    // A different parent, as when the layout switches to the side rail.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(children: [Expanded(child: panel())]),
        ),
      ),
    );
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
  });

  testWidgets('shows the new text after a scan changed the index in place', (
    tester,
  ) async {
    NoteRef note(String hash) => NoteRef(
      id: 'c',
      path: 'daily/c.typ',
      title: 'C',
      contentHash: hash,
      outgoingLinks: const ['ch2'],
    );
    final index = VaultIndex(
      notesByPath: {'daily/c.typ': note('1')},
      backlinksByTarget: {},
    );
    var text = 'old #tylog.ref-note("ch2")[Ch 2]';
    var reads = 0;
    Widget panel() => MaterialApp(
      home: Scaffold(
        body: LinkedReferences(
          title: 'In place',
          backlinks: const ['daily/c.typ'],
          index: index,
          targets: const {'ch2'},
          initiallyExpanded: true,
          readSource: (_) async {
            reads++;
            return text;
          },
          onOpenPath: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    expect(find.text('old Ch 2'), findsOneWidget);

    // Another page changed: this one is not read again.
    index.viewsChanged();
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    expect(reads, 1);

    text = 'new #tylog.ref-note("ch2")[Ch 2]';
    index.notesByPath['daily/c.typ'] = note('2');
    index.viewsChanged();
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    expect(find.text('new Ch 2'), findsOneWidget);
    expect(find.text('old Ch 2'), findsNothing);
  });

  testWidgets('starts collapsed: header and count only', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkedReferences(
            title: 'Collapsed check',
            backlinks: const ['daily/c.typ'],
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            targets: const {'ch2'},
            readSource: (_) async => 'w #tylog.ref-note("ch2")[Ch 2]',
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Collapsed check (1)'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    expect(find.text('w Ch 2'), findsNothing);
    await tester.tap(find.text('Collapsed check (1)'));
    await tester.pumpAndSettle();
    expect(find.text('w Ch 2'), findsOneWidget);
  });

  testWidgets('a page that could not be read is read again', (tester) async {
    var broken = true;
    Future<void> pump() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LinkedReferences(
              initiallyExpanded: true,
              backlinks: const ['notes/thought.typ'],
              index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
              targets: const {'paper'},
              readSource: (_) async => broken
                  ? throw StateError('busy')
                  : 'It rests on #tylog.ref-note("paper")[Paper].',
              onOpenPath: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump();
    expect(find.textContaining('It rests on'), findsNothing);
    broken = false;
    await pump();
    expect(find.textContaining('It rests on'), findsOneWidget);
  });
}
