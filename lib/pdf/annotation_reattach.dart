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

typedef _Found = ({PdfTextPage page, int at});

/// Every place of [quote] in [pages]; none when the pages don't fit together.
List<_Found> _places(String quote, Iterable<PdfTextPage> pages) {
  if (quote.isEmpty ||
      pages.any(
        (page) =>
            page.page < 0 ||
            page.start < 0 ||
            page.end - page.start != page.text.length,
      )) {
    return const [];
  }
  return [
    for (final page in pages)
      for (
        var at = page.text.indexOf(quote);
        at >= 0;
        at = page.text.indexOf(quote, at + 1)
      )
        (page: page, at: at),
  ];
}

ReattachedAnnotation _only(List<_Found> places, String quote) {
  if (places.length != 1) {
    return ReattachedAnnotation(
      status: places.isEmpty
          ? ReattachmentStatus.missing
          : ReattachmentStatus.ambiguous,
    );
  }
  final (:page, :at) = places.single;
  return ReattachedAnnotation(
    status: ReattachmentStatus.exact,
    page: page.page,
    startOffset: page.start + at,
    endOffset: page.start + at + quote.length,
  );
}

/// Finds a paper passage in current PDF text, using nearby text to tell
/// repeated quotes apart.
ReattachedAnnotation anchorPassage({
  required Passage passage,
  required List<PdfTextPage> pages,
}) {
  final quote = passage.quote;
  final places = _places(quote, pages);
  if (places.length < 2 || (passage.prefix.isEmpty && passage.suffix.isEmpty)) {
    return _only(places, quote);
  }
  final near = [
    for (final place in places)
      if (place.page.text.substring(0, place.at).endsWith(passage.prefix) &&
          place.page.text.startsWith(passage.suffix, place.at + quote.length))
        place,
  ];
  return _only(near.isEmpty ? places : near, quote);
}

/// Finds a device highlight by its quote. A quote that stands there twice is
/// ambiguous: its old offset cannot say which of the two it was.
ReattachedAnnotation reattachAnnotation({
  required String quote,
  required Iterable<PdfTextPage> pages,
}) => _only(_places(quote, pages), quote);
