import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/pdf/annotation_migration.dart';
import 'package:anthorum_core/scanner.dart';

void main() {
  AnnotationData annotation({
    String quote = 'QUOTE',
    String context = 'xxxx before QUOTE after yyyy',
  }) => AnnotationData(
    id: 'annotation',
    sourceVersionId: 'version',
    page: 2,
    startOffset: 0,
    endOffset: quote.length,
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
