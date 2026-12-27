import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/pdf/annotation_migration.dart';
import 'package:anthorum_core/scanner.dart';

void main() {
  AnnotationData annotation({
    String quote = 'QUOTE',
    String context = 'xxxx before QUOTE after yyyy',
    int startOffset = 0,
  }) => AnnotationData(
    id: 'annotation',
    sourceVersionId: 'version',
    page: 2,
    startOffset: startOffset,
    endOffset: startOffset + quote.length,
    quote: quote,
    context: context,
    createdAtMs: 0,
    updatedAtMs: 0,
  );

  test('converts an annotation with nearby context and one-based page', () {
    final passage = passageFromAnnotation(annotation(), 'paper', Random(1));
    expect(passage.page, 3);
    expect(passage.quote, 'QUOTE');
    expect(passage.prefix, endsWith('before '));
    expect(passage.suffix, startsWith(' after'));
  });

  test('the same words twice near each other are two places', () {
    const page =
        'Before the start. We see what we know and we see what we '
        'like, and then a long tail of other words follows here.';
    final passages = [
      for (final at in [
        'see'.allMatches(page).first,
        'see'.allMatches(page).last,
      ])
        passageFromAnnotation(
          annotation(
            quote: 'see',
            context: page.substring(max(0, at.start - 40), at.end + 40),
          ),
          'paper',
          Random(1),
        ),
    ];
    expect(passages.first.prefix, endsWith('We '));
    expect(passages.last.prefix, endsWith('and we '));
    expect(passages.first.marksSame(passages.last), isFalse);
  });

  test('near the start of the document a repeat 40 characters on', () {
    final page = '${'We see '.padRight(40, '.')}see${'.' * 60}';
    final passage = passageFromAnnotation(
      annotation(quote: 'see', context: page.substring(0, 46), startOffset: 3),
      'paper',
      Random(1),
    );
    expect(passage.prefix, 'We ');
    final later = passageFromAnnotation(
      annotation(
        quote: 'see',
        context: page.substring(0, 46),
        startOffset: 903,
      ),
      'paper',
      Random(1),
      pageStart: 900,
    );
    expect(later.prefix, 'We ');
  });

  test('context is empty when it does not contain the quote', () {
    final passage = passageFromAnnotation(
      annotation(context: 'no matching selection'),
      'paper',
      Random(1),
    );
    expect(passage.prefix, isEmpty);
    expect(passage.suffix, isEmpty);
  });

  test('appending the same migrated annotation twice is idempotent', () {
    final passage = passageFromAnnotation(annotation(), 'paper', Random(1));
    const base = '= Marked passages\n';
    final once = appendPassage(base, passage);
    expect(appendPassage(once, passage), once);
    expect(parsePassages(once), hasLength(1));
  });
}
