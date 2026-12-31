import 'dart:io';

import 'package:anthorum/review/review_store.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/linked_references.dart';
import 'package:anthorum/widgets/reading_mode.dart';
import 'package:anthorum/widgets/show_page_text.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

VaultStorage _vault() {
  final folder = Directory.systemTemp.createTempSync('reading_faults');
  addTearDown(() => folder.deleteSync(recursive: true));
  return LocalVaultStorage(folder);
}

void main() {
  test('a new page with the same text gets its own fold scope', () {
    final field = TextEditingController();
    final rich = AnthorumEditingController(
      source: 'Same text',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(field.dispose);
    addTearDown(rich.dispose);
    rich.foldScope = 'old.typ';
    showPageText('Same text', samePage: false, foldScope: 'new.typ',
        field: field, rich: rich, plain: null);
    expect(rich.foldScope, 'new.typ');
  });

  testWidgets('a failed progress save is retried on dispose', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(MaterialApp(home: ReadingMode(
      source: 'A page', path: 'a.typ', fontScale: 1, nightMode: false,
      onExit: () {}, onPreferencesChanged: (_, _) async {},
      onProgress: (_, _) async {
        attempts++;
        if (attempts == 1) throw StateError('failed');
      },
    )));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(attempts, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
    expect(attempts, 2);
  });

  testWidgets('the next article starts at its own place', (tester) async {
    final saved = <String, double>{};
    Widget page(String path, double at) => MaterialApp(
      home: ReadingMode(
        source: List.filled(200, 'A line of $path').join('\n\n'),
        path: path,
        fontScale: 1,
        nightMode: false,
        onExit: () {},
        onPreferencesChanged: (_, _) async {},
        onProgress: (path, progress) async => saved[path] = progress,
        initialProgress: at,
      ),
    );
    double offset() => tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;
    await tester.pumpWidget(page('a.typ', 0.5));
    await tester.pump();
    expect(offset(), greaterThan(0));
    await tester.pumpWidget(page('b.typ', 0));
    await tester.pump();
    expect(saved['a.typ'], closeTo(0.5, 0.05));
    expect(offset(), 0);
  });

  testWidgets('a reference shows the text its note has now', (tester) async {
    var text = 'old #tylog.ref-note("p")[Page]';
    Widget page(String hash) => MaterialApp(
      home: Scaffold(
        body: LinkedReferences(
          initiallyExpanded: true,
          backlinks: const ['notes/a.typ'],
          index: VaultIndex(
            notesByPath: {
              'notes/a.typ': NoteRef(
                id: 'a',
                path: 'notes/a.typ',
                title: 'A',
                kind: 'note',
                tags: const [],
                outgoingLinks: const [],
                contentHash: hash,
              ),
            },
            backlinksByTarget: const {},
          ),
          targets: const {'p'},
          readSource: (_) async => text,
          onOpenPath: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(page('1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('old', findRichText: true), findsWidgets);
    text = 'new #tylog.ref-note("p")[Page]';
    await tester.pumpWidget(page('2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('new', findRichText: true), findsWidgets);
    expect(find.textContaining('old', findRichText: true), findsNothing);
  });

  testWidgets('a caret moved after a search result stays there', (
    tester,
  ) async {
    final editor = AnthorumEditingController(
      source: 'Some words before the Needle here',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(editor.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: editor,
            revealQuery: 'needle',
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(editor.selectedPlainText, 'Needle');
    editor.value = const TextEditingValue(
      text: 'Some',
      selection: TextSelection.collapsed(offset: 2),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    expect(editor.selection, const TextSelection.collapsed(offset: 2));
  });

  testWidgets('Backspace and Delete join lines of a long page', (tester) async {
    var changed = '';
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirtualPlainEditor(
            key: key,
            source: 'one\ntwo\nthree',
            onChanged: (value) => changed = value,
          ),
        ),
      ),
    );
    Future<TextEditingController> caret(int line, int at) async {
      await tester.tap(find.byType(TextField).at(line));
      await tester.pump();
      return tester
            .widget<TextField>(find.byType(TextField).at(line))
            .controller!
        ..selection = TextSelection.collapsed(offset: at);
    }

    final second = await caret(1, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(second.text, 'onetwo');
    expect(second.selection.extentOffset, 3);
    await caret(0, 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump(const Duration(milliseconds: 400));
    expect(changed, 'onetwothree');
    // Inside a line the keys do what they always did.
    await caret(0, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump(const Duration(milliseconds: 400));
    expect(changed, 'ontwothree');
    key.currentState!.undo();
    key.currentState!.undo();
    await tester.pump();
    expect(changed, 'one\ntwo\nthree');
  });

  group('marks on two documents', () {
    Annotation mark(String id, String target) => Annotation(
      id: id,
      target: target,
      kind: AnnotationKind.highlight,
      quote: 'words',
    );
    Future<List<Annotation>> save(VaultStorage vault, Annotation mark) =>
        saveAnnotation(
          vault,
          target: mark.target,
          targetTitle: mark.target,
          annotation: mark,
          now: DateTime(2026, 1, 2),
        );

    test('with names in other letters stay apart', () async {
      final vault = _vault();
      await save(vault, mark('a', 'notes/один'));
      final second = await save(vault, mark('b', 'notes/два'));
      expect(second.map((m) => m.id), ['b']);
      final own = (await loadDocumentReview(vault, 'notes/один')).own;
      expect(own.map((m) => m.id), ['a']);
    });

    test('saved in one note before are still found', () async {
      final vault = _vault();
      const old = '$reviewsDir/notes.typ';
      await vault.createDirectory(reviewsDir);
      await vault.writeText(
        old,
        renderReviewNote(
          target: 'notes/два',
          targetTitle: 'два',
          annotations: [mark('a', 'notes/один'), mark('b', 'notes/два')],
        ),
      );
      Future<List<Annotation>> own(String target) async =>
          (await loadDocumentReview(vault, target)).own;
      expect((await own('notes/один')).map((m) => m.id), ['a']);
      await save(vault, mark('c', 'notes/один'));
      expect((await own('notes/один')).map((m) => m.id), ['a', 'c']);
      expect((await own('notes/два')).map((m) => m.id), ['b']);
      await resolveAnnotation(
        vault,
        target: 'notes/один',
        id: 'a',
        resolved: true,
      );
      expect((await own('notes/один')).first.resolved, isTrue);
    });

    test('a plain name keeps its file', () {
      expect(
        reviewNotePath('note-20261222-a'),
        '$reviewsDir/note-20261222-a.typ',
      );
      expect(reviewNotePaths('note-20261222-a'), hasLength(1));
      expect(reviewNotePath('a' * 90), isNot(reviewNotePath('a' * 91)));
    });
  });
}
