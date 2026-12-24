/// Opens a book of any supported format. A new format is one more reader here.
library;

import 'dart:typed_data';

import 'book_source.dart';
import 'epub.dart';
import 'fb2.dart';
import 'mobi.dart';

/// File name endings of the books [readBook] reads. A PDF is converted in the
/// app instead, which has the PDF engine (`pdf_reflow.dart`).
const bookFileExtensions = ['epub', 'fb2', 'mobi', 'azw', 'azw3', 'prc'];

/// The book in [bytes], by its content; [fileName] gives a title to a book
/// that names none.
BookSource readBook(Uint8List bytes, String fileName) {
  final BookSource book;
  try {
    book = isMobi(bytes)
        ? readMobi(bytes)
        : _isZip(bytes) && !_isZippedFb2(fileName)
        ? readEpub(bytes)
        : readFb2(bytes);
  } on BookProblem {
    // Whatever is no zip and no Kindle file was tried as FB2 last.
    if (!isMobi(bytes) &&
        !_isZip(bytes) &&
        !fileName.toLowerCase().endsWith('.fb2')) {
      throw const BookProblem('This file is damaged or not a book');
    }
    rethrow;
  } catch (_) {
    // A cut or damaged file fails in the zip, XML or record reader.
    throw const BookProblem('This file is damaged or not a book');
  }
  if (book.title.isNotEmpty) return book;
  return book.withTitle(
    fileName
        .split(RegExp(r'[/\\]'))
        .last
        .replaceFirst(RegExp(r'(?:\.fb2)?\.\w+$'), ''),
  );
}

bool _isZip(Uint8List bytes) =>
    bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;

bool _isZippedFb2(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.fb2.zip') || lower.endsWith('.fb2');
}
