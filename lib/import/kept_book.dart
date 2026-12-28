/// The page of an e-book that is kept but not turned into pages (NU.3).
library;

import 'package:anthorum_core/anthorum_core.dart' show bookKind;
import 'package:anthorum_core/book_import.dart' show BookPages;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/scanner.dart'
    show NoteMetadataDraft, replaceNoteHeader;
import 'package:anthorum_core/values.dart';

/// [page] (null: the book has none yet) with the kept [original] attached.
/// The same page back when it has it already.
String keptBookSource(BookPages pages, String? page, String original) {
  final book = pages.source;
  final source =
      page ??
      replaceNoteHeader(
        '= ${escapeMarkup(book.title)}\n',
        NoteMetadataDraft(
          id: pages.id,
          title: book.title,
          kind: bookKind,
          properties: {
            if (book.author.isNotEmpty) 'author': book.author,
            if (book.language.isNotEmpty) 'language': book.language,
          },
        ),
      );
  if (source.contains(typstString('/$original'))) return source;
  final kind = original.split('.').last.toUpperCase();
  return '${source.trimRight()}\n\n'
      '#$helperName.attachment(${typstString('/$original')}, kind: "file")'
      '[Original $kind]\n';
}
