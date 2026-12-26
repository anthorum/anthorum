import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review/review_store.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

/// Background colours of the leaf spans whose text equals [text].
List<Color?> _backgroundsOf(WidgetTester tester, String text) {
  final colours = <Color?>[];
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text == text) {
        colours.add(span.style?.backgroundColor);
      }
      return true;
    });
  }
  return colours;
}

void main() {
  group('applyReadMarks', () {
    test('splits leaf text and paints only the marked range', () {
      const root = TextSpan(
        children: [
          TextSpan(text: 'Hello '),
          WidgetSpan(child: SizedBox()),
          TextSpan(text: 'archive keeps'),
        ],
      );
      const red = Color(0xFFFF0000);
      final out = applyReadMarks(root, const [ReadMark(7, 14, red)]);
      final parts = out.children!;
      expect(parts, hasLength(4));
      expect((parts[2] as TextSpan).text, 'archive');
      expect((parts[2] as TextSpan).style?.backgroundColor, red);
      expect((parts[3] as TextSpan).text, ' keeps');
      expect((parts[3] as TextSpan).style?.backgroundColor, isNull);
      expect(identical(parts.first, root.children!.first), isTrue);
    });

    test('no marks returns the same span', () {
      const root = TextSpan(text: 'x');
      expect(identical(applyReadMarks(root, const []), root), isTrue);
    });
  });

  group('locateReadSelection', () {
    const visible = 'one two one two';
    test('picks the occurrence nearest the reported offset', () {
      expect(locateReadSelection(visible, 'two', 12)?.start, 12);
      expect(locateReadSelection(visible, 'two', 3)?.start, 4);
      expect(locateReadSelection(visible, ' one ', null)?.quote, 'one');
    });

    test('text across a chip is not found', () {
      expect(locateReadSelection(visible, 'three', 0), isNull);
      expect(locateReadSelection(visible, '   ', 0), isNull);
    });
  });

  testWidgets('a read view draws its annotations as highlights', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: 'The archive keeps everything.',
            annotations: [
              Annotation(
                id: 'a-1',
                target: 't',
                kind: AnnotationKind.comment,
                quote: 'archive',
                prefix: 'The ',
                suffix: ' keeps',
                comment: 'Define it',
              ),
              Annotation(
                id: 'a-2',
                target: 't',
                kind: AnnotationKind.highlight,
                quote: 'everything',
                resolved: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_backgroundsOf(tester, 'archive').single, isNotNull);
    // A resolved annotation is not drawn.
    expect(_backgroundsOf(tester, 'archive').length, 1);
    expect(_backgroundsOf(tester, ' keeps everything.').single, isNull);
  });

  testWidgets('selection menu offers the review actions', (tester) async {
    ReadSelection? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: 'The archive keeps everything.',
            selectionActions: [
              ReadSelectionAction('Highlight', (s) => picked = s),
              ReadSelectionAction('Comment', (_) {}),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final text = find.byType(RichText).first;
    final box = tester.getRect(text);
    await tester.longPressAt(box.topLeft + const Offset(40, 10));
    await tester.pumpAndSettle();
    expect(find.text('Highlight'), findsOneWidget);
    expect(find.text('Comment'), findsOneWidget);
    await tester.tap(find.text('Highlight'));
    await tester.pumpAndSettle();
    expect(picked, isNotNull);
    expect(
      'The archive keeps everything.'.substring(picked!.start, picked!.end),
      picked!.quote,
    );
  });

  group('review store', () {
    Future<LocalVaultStorage> vault(WidgetTester? _) async {
      final dir = await Directory.systemTemp.createTemp('review-store-');
      addTearDown(() => deleteTempDir(dir));
      return LocalVaultStorage(dir);
    }

    Annotation note(String id) => Annotation(
      id: id,
      target: 'chapter-01',
      kind: AnnotationKind.highlight,
      quote: 'archive',
    );

    test('saves own annotations and reads received reviews', () async {
      final storage = await vault(null);
      await saveAnnotation(
        storage,
        target: 'chapter-01',
        targetTitle: 'Introduction',
        annotation: note('a-1'),
        now: DateTime(2026, 12, 15),
      );
      final next = await saveAnnotation(
        storage,
        target: 'chapter-01',
        targetTitle: 'Introduction',
        annotation: note('a-2'),
        now: DateTime(2026, 12, 15),
      );
      expect(next.map((a) => a.id), ['a-1', 'a-2']);
      final source = await storage.readText('notes/reviews/chapter-01.typ');
      expect(source, contains('date: "2026-12-15"'));
      await storage.writeText(
        'notes/reviews/from-prof-thesis/chapter-01.typ',
        renderReviewNote(
          target: 'chapter-01',
          targetTitle: 'Introduction',
          annotations: [note('b-1')],
        ),
      );
      final review = await loadDocumentReview(storage, 'chapter-01');
      expect(review.own.map((a) => a.id), ['a-1', 'a-2']);
      expect(review.received.keys, ['from-prof-thesis']);
      expect(review.all.map((a) => a.id), ['a-1', 'a-2', 'b-1']);
    });

    test('in a shared space the notes go to mine/reviews', () async {
      final storage = await vault(null);
      await storage.writeText(
        '_system/share.json',
        jsonEncode(
          const ShareSpaceRecord(
            id: 'thesis',
            name: 'Thesis',
            owner: 'A',
            ownerId: 'o',
            version: 1,
            builtAt: '2026-12-15T00:00:00Z',
            files: {},
          ).toJson(),
        ),
      );
      await saveAnnotation(
        storage,
        target: 'chapter-01',
        targetTitle: 'Introduction',
        annotation: note('a-1'),
        now: DateTime(2026, 12, 15),
      );
      expect(await storage.exists('mine/reviews/chapter-01.typ'), isTrue);
      expect(await storage.exists('notes/reviews/chapter-01.typ'), isFalse);
      final review = await loadDocumentReview(storage, 'chapter-01');
      expect(review.own.single.id, 'a-1');
    });
  });
}
