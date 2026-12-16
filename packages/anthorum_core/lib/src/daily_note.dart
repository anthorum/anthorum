import 'scanner.dart';
import 'values.dart';

/// The starter source for a brand-new note.
///
/// Every interpolation is escaped. This used to write `title: "$title"` raw, so
/// a page called `He said "hi"` produced Typst that could not compile — and
/// because the fallback parser reads a broken header back as a valid note,
/// nothing reported it; the note just never regained real metadata. The heading
/// is markup rather than a string literal, so it takes [escapeMarkup] instead:
/// a `#` or `[` in the title breaks it the same way.
///
/// The app and the MCP server both create notes from it, so a daily page the
/// MCP server creates is byte-identical to the one the app would start.
String starterNoteSource({
  required String id,
  required String title,
  String kind = 'note',
  String? date,
  List<String> tags = const [],
}) =>
    '''#import "/_system/tylog.typ" as tylog

${serializeNoteHeader(NoteMetadataDraft(id: id, title: title, kind: kind, date: date, tags: tags))}

= ${escapeMarkup(title)}

''';

/// The line every Anthorum-written note carries. Its absence means the file was
/// never a structured note — an empty buffer saved over a path, or foreign
/// content that has not been converted.
const noteHeaderMarker = '#show: tylog.note';

/// The starter daily page for `daily/YYYY/MM/YYYY-MM-DD.typ`, or null for any
/// other path.
String? emptyDailyTemplate(String path) {
  final match = RegExp(
    r'^daily/(\d{4})/(\d{2})/(\d{4}-\d{2}-\d{2})\.typ$',
  ).firstMatch(path);
  final day = match?.group(3);
  if (day == null || !day.startsWith('${match!.group(1)}-${match.group(2)}-')) {
    return null;
  }
  return starterNoteSource(
    id: day,
    title: day,
    kind: 'daily',
    date: day,
    tags: const ['journal'],
  );
}

bool isPristineStarterNote(String path, String source) =>
    emptyDailyTemplate(path) == source;
