import 'package:anthorum/controlled_editor.dart' show unescapeTypstString;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart' show Passage;

/// Paper pages whose file references point at [pdfPath].
List<NoteRef> paperPagesForPdf(VaultIndex index, String pdfPath) {
  String normalize(String path) => path.replaceFirst(RegExp(r'^/+'), '');

  final normalizedPath = normalize(pdfPath);
  final matches = index.notes
      .where(
        (note) =>
            note.kind == 'paper' &&
            note.fileRefs.any((ref) => normalize(ref) == normalizedPath),
      )
      .toList(growable: false);
  final primary = matches
      .where((note) {
        final value = note.properties['pdf-primary'];
        return value is String && normalize(value) == normalizedPath;
      })
      .toList(growable: false);
  return primary.isEmpty ? matches : primary;
}

/// The vault path a tap on a `file`, `audio` or kind-less attachment chip opens; null
/// for any other source (images render inline and keep their block editor).
String? tappedAttachmentPath(String source) {
  final match = RegExp(
    r'^#(?:tylog|anthorum)\.attachment\("((?:\\.|[^"])*)"(?:,\s*kind:\s*"(?:audio|file)"|\s*\))',
  ).firstMatch(source.trim());
  if (match == null) return null;
  return unescapeTypstString(match[1]!).replaceFirst(RegExp(r'^/+'), '');
}

/// Title for a note started from [passage]: citekey, page and the first
/// eight words of the quote.
String passageNoteTitle(String citekey, Passage passage) {
  final words = passage.quote.trim().split(RegExp(r'\s+'));
  final quote = words.length > 8
      ? '${words.take(8).join(' ')}…'
      : words.join(' ');
  return '$citekey p. ${passage.page} — $quote';
}
