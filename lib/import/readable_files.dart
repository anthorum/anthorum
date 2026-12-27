/// The files Anthorum opens for reading (NU.3). The one list: the platform
/// files (Android manifest, Info.plist, Linux desktop file, Windows registry)
/// are compared with it by test/reading/platform_file_types_test.dart.
library;

import 'package:anthorum_core/book_import.dart' show bookFileExtensions;

/// File name endings without the dot. `fb2.zip` is read too; a platform can
/// only name it by its type ([readableMimeTypes]).
const readableExtensions = ['pdf', ...bookFileExtensions];

/// The types phones and Linux give these files.
const readableMimeTypes = {
  'application/pdf': 'pdf',
  'application/epub+zip': 'epub',
  'application/x-fictionbook+xml': 'fb2',
  'application/x-fictionbook': 'fb2',
  'application/x-zip-compressed-fb2': 'fb2.zip',
  'application/x-mobipocket-ebook': 'mobi',
  'application/vnd.amazon.ebook': 'azw',
  'application/vnd.amazon.mobi8-ebook': 'azw3',
  'application/x-mobi8-ebook': 'azw3',
};

/// The kind of [name], by its ending or else by [mime]; null for any other
/// file.
String? readableExtension(String name, [String? mime]) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.fb2.zip')) return 'fb2.zip';
  final dot = lower.lastIndexOf('.');
  final ending = dot < 0 ? '' : lower.substring(dot + 1);
  return readableExtensions.contains(ending)
      ? ending
      : readableMimeTypes[mime?.toLowerCase()];
}
