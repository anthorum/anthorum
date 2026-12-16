import 'dart:math' as math;

import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum_core/scanner.dart';

Passage passageFromAnnotation(
  AnnotationData annotation,
  String idStem,
  math.Random random,
) {
  final match = annotation.context.indexOf(annotation.quote);
  final prefix = match < 0
      ? ''
      : annotation.context.substring(math.max(0, match - 32), match);
  final suffix = match < 0
      ? ''
      : annotation.context.substring(
          match + annotation.quote.length,
          math.min(
            annotation.context.length,
            match + annotation.quote.length + 32,
          ),
        );
  return Passage(
    id: newPassageId(idStem, annotation.page + 1, random),
    page: annotation.page + 1,
    quote: annotation.quote,
    prefix: prefix,
    suffix: suffix,
  );
}
