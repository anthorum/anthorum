/// A book or PDF from outside the vault, held in memory while it is read:
/// nothing is written until the person keeps it (NU.3).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/book_import.dart' show BookProblem;
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;

import 'readable_files.dart';

/// A file from another app is untrusted: a larger one is not read into memory.
const maxOutsideBytes = 300 * 1024 * 1024;

class OutsideFile {
  const OutsideFile._(this.name, this.extension, this.bytes);

  /// The file [name], with its [bytes]. Throws [BookProblem] with words for
  /// the person when it is too large or of a kind Anthorum does not read.
  factory OutsideFile(String name, Uint8List bytes, {String? mime}) {
    final base = _baseName(name);
    if (bytes.length > maxOutsideBytes) throw _tooLarge(base);
    // Some apps hand a PDF over under a bare number.
    final extension =
        readableExtension(base, mime) ?? (_startsAsPdf(bytes) ? 'pdf' : null);
    if (extension == null) {
      throw BookProblem(
        'Anthorum can\'t open $base. It reads PDF, EPUB, FB2, MOBI and AZW3 '
        'files.',
      );
    }
    return OutsideFile._(base, extension, bytes);
  }

  final String name, extension;
  final Uint8List bytes;

  bool get isPdf => extension == 'pdf';

  /// A safe name for the file in a vault, without its ending.
  String get stem {
    final ending = '.$extension';
    return exportFileStem(
      name.toLowerCase().endsWith(ending)
          ? name.substring(0, name.length - ending.length)
          : name,
      fallback: 'document',
    );
  }
}

/// Reads [path] into memory; [name] and [mime] as the other app gave them.
Future<OutsideFile> readOutsideFile(
  String path, {
  String? name,
  String? mime,
}) async {
  final file = File(path);
  final shown = _baseName(name ?? path);
  if (await file.length() > maxOutsideBytes) throw _tooLarge(shown);
  return OutsideFile(shown, await file.readAsBytes(), mime: mime);
}

BookProblem _tooLarge(String name) =>
    BookProblem('$name is too large to open. The limit is 300 MB.');

String _baseName(String name) {
  final base = name
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')
      .trim();
  return base.isEmpty || base == '.' || base == '..' ? 'document' : base;
}

bool _startsAsPdf(Uint8List bytes) =>
    bytes.length > 4 && String.fromCharCodes(bytes.sublist(0, 5)) == '%PDF-';
