import 'dart:math' as math;

import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum_core/scanner.dart';

Passage passageFromAnnotation(
  AnnotationData annotation,
  String idStem,
  math.Random random,
) {
  // The same words can stand twice in the context. It has 40 characters on
  // each side of the marked ones, fewer where the page begins or ends.
  // At the start of the document the offset says how many.
  final AnnotationData(:context, :quote, :startOffset) = annotation;
  final match =
      [
        if (startOffset < 40) startOffset,
        40,
        context.length - quote.length - 40,
      ].firstWhere(
        (at) =>
            at >= 0 && at <= context.length && context.startsWith(quote, at),
        orElse: () => context.indexOf(quote),
      );
  final prefix = match < 0
      ? ''
      : context.substring(math.max(0, match - 32), match);
  final suffix = match < 0
      ? ''
      : context.substring(
          match + quote.length,
          math.min(context.length, match + quote.length + 32),
        );
  return Passage(
    id: newPassageId(idStem, annotation.page + 1, random),
    page: annotation.page + 1,
    quote: quote,
    prefix: prefix,
    suffix: suffix,
  );
}
