import 'package:anthorum_core/scanner.dart';

import 'pdf_extraction.dart';

enum ReattachmentStatus { exact, ambiguous, missing }

class ReattachedAnnotation {
  const ReattachedAnnotation({
    required this.status,
    this.page,
    this.startOffset,
    this.endOffset,
  });

  final ReattachmentStatus status;
  final int? page;
  final int? startOffset;
  final int? endOffset;
}

/// Finds a paper passage in current PDF text, using nearby text to resolve
/// repeated quotes when the saved page has moved.
ReattachedAnnotation anchorPassage({
  required Passage passage,
  required List<PdfTextPage> pages,
}) {
  if (passage.quote.isEmpty ||
      pages.any(
        (page) =>
            page.page < 0 ||
            page.start < 0 ||
            page.end < page.start ||
            page.end - page.start != page.text.length,
      )) {
    return const ReattachedAnnotation(status: ReattachmentStatus.missing);
  }
  final matches = <ReattachedAnnotation>[];
  final contexts =
      <({PdfTextPage page, int found, String before, String after})>[];
  final orderedPages = [
    ...pages.where((page) => page.page == passage.page - 1),
    ...pages.where((page) => page.page != passage.page - 1),
  ];
  for (final page in orderedPages) {
    var cursor = 0;
    while (true) {
      final found = page.text.indexOf(passage.quote, cursor);
      if (found < 0) break;
      final before = page.text.substring(0, found);
      final after = page.text.substring(found + passage.quote.length);
      matches.add(
        ReattachedAnnotation(
          status: ReattachmentStatus.exact,
          page: page.page,
          startOffset: page.start + found,
          endOffset: page.start + found + passage.quote.length,
        ),
      );
      cursor = found + 1;
      contexts.add((page: page, found: found, before: before, after: after));
    }
  }
  if (matches.length > 1 &&
      (passage.prefix.isNotEmpty || passage.suffix.isNotEmpty)) {
    final contextual = <ReattachedAnnotation>[];
    for (var i = 0; i < matches.length; i++) {
      final context = contexts[i];
      if ((passage.prefix.isEmpty || context.before.endsWith(passage.prefix)) &&
          (passage.suffix.isEmpty ||
              context.after.startsWith(passage.suffix))) {
        contextual.add(matches[i]);
      }
    }
    if (contextual.isNotEmpty) {
      matches
        ..clear()
        ..addAll(contextual);
    }
  }
  if (matches.length == 1) return matches.single;
  return ReattachedAnnotation(
    status: matches.isEmpty
        ? ReattachmentStatus.missing
        : ReattachmentStatus.ambiguous,
  );
}

/// Reattaches an annotation by quote and preserves its declared text offset.
/// Duplicate quotes are ambiguous because the old offset cannot prove identity.
ReattachedAnnotation reattachAnnotation({
  required String quote,
  required int oldStartOffset,
  required Iterable<PdfTextPage> pages,
}) {
  if (quote.isEmpty || oldStartOffset < 0) {
    return const ReattachedAnnotation(status: ReattachmentStatus.missing);
  }
  final pageList = pages.toList(growable: false);
  if (pageList.any(
    (page) =>
        page.page < 0 ||
        page.start < 0 ||
        page.end < page.start ||
        page.end - page.start != page.text.length,
  )) {
    return const ReattachedAnnotation(status: ReattachmentStatus.missing);
  }

  ReattachedAnnotation? match;
  for (final page in pageList) {
    var cursor = 0;
    while (true) {
      final found = page.text.indexOf(quote, cursor);
      if (found < 0) break;
      if (match != null) {
        return const ReattachedAnnotation(status: ReattachmentStatus.ambiguous);
      }
      match = ReattachedAnnotation(
        status: ReattachmentStatus.exact,
        page: page.page,
        startOffset: page.start + found,
        endOffset: page.start + found + quote.length,
      );
      cursor = found + 1;
    }
  }
  return match ??
      const ReattachedAnnotation(status: ReattachmentStatus.missing);
}
