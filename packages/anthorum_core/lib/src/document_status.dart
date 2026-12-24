import 'document_templates.dart' show documentSlug;
import 'typst_projects.dart';

/// Words in a Typst [source] as a reader sees them (DV.4): comments, raw
/// blocks, `#set`/`#show`/`#let`/`#import`/`#include` lines, labels and
/// references are left out; headings and body text count.
int typstWordCount(String source) {
  var text = source
      .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ')
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
      .replaceAll(RegExp(r'(^|[^:])//.*$', multiLine: true), r'$1')
      .replaceAll(
        RegExp(r'^[ \t]*#(set|show|let|import|include)\b.*$', multiLine: true),
        ' ',
      )
      .replaceAll(RegExp(r'<[\w:.-]+>'), ' ')
      .replaceAll(RegExp(r'@[\w:.-]+'), ' ')
      .replaceAll(RegExp(r'#[\w.-]+'), ' ');
  text = text.replaceAll(RegExp(r'[=*_`$\\\[\](){}#]'), ' ');
  return RegExp(
    r"[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*",
    unicode: true,
  ).allMatches(text).length;
}

/// One chapter of a Document: a file the main file includes, or a file
/// under `chapters/` it does not include yet.
class DocumentChapter {
  const DocumentChapter({
    required this.path,
    required this.title,
    required this.words,
    required this.included,
  });

  /// Vault path, e.g. `projects/thesis/thesis/chapters/01-intro.typ`.
  final String path;
  final String title;
  final int words;

  /// False for a `chapters/` file that the main file does not include.
  final bool included;
}

final _includeLine = RegExp(r'^[ \t]*#include\s+"([^"]+)"', multiLine: true);

/// The Document's chapters in reading order: the main file's `#include`
/// lines first (as written), then `.typ` files under a `chapters` folder
/// that are not included, by path. [files] maps vault paths to sources of
/// the project's files (main included).
List<DocumentChapter> documentChapters(
  TypstProject project,
  Map<String, String> files,
) {
  final mainPath = '${project.root}/${project.main}';
  final mainDir = mainPath.contains('/')
      ? mainPath.substring(0, mainPath.lastIndexOf('/'))
      : '';
  final result = <DocumentChapter>[];
  final seen = <String>{};
  DocumentChapter chapter(String path, bool included) {
    final source = files[path]!;
    final stem = path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');
    return DocumentChapter(
      path: path,
      title: projectFileTitle(source, stem),
      words: typstWordCount(source),
      included: included,
    );
  }

  final main = files[mainPath];
  if (main != null) {
    for (final match in _includeLine.allMatches(main)) {
      final path = _join(mainDir, match.group(1)!);
      if (path == null || !files.containsKey(path) || !seen.add(path)) {
        continue;
      }
      result.add(chapter(path, true));
    }
  }
  final loose =
      files.keys
          .where(
            (path) =>
                path.endsWith('.typ') &&
                path.startsWith('${project.root}/') &&
                path.split('/').contains('chapters') &&
                !seen.contains(path),
          )
          .toList()
        ..sort();
  for (final path in loose) {
    result.add(chapter(path, false));
  }
  return result;
}

String? _join(String dir, String rel) {
  final parts = <String>[if (dir.isNotEmpty) ...dir.split('/')];
  if (rel.startsWith('/')) return null;
  for (final segment in rel.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(segment);
    }
  }
  return parts.join('/');
}

/// Days from [today] to the Document's deadline (negative when past), or
/// null when it has none or it is not a `YYYY-MM-DD` date.
int? daysToDeadline(TypstProject project, DateTime today) {
  final deadline = DateTime.tryParse(project.deadline ?? '');
  if (deadline == null) return null;
  final day = DateTime.utc(today.year, today.month, today.day);
  return DateTime.utc(
    deadline.year,
    deadline.month,
    deadline.day,
  ).difference(day).inDays;
}

/// Tags that put a daily line into the Document's Inbox: the slug of its
/// name and its root folder's name (`#tylog.tag("thesis")`).
Set<String> documentInboxTags(TypstProject project) => {
  documentSlug(project.displayName),
  project.root.split('/').last.toLowerCase(),
};

/// A daily-page line tagged for a Document.
class DocumentInboxLine {
  const DocumentInboxLine({
    required this.path,
    required this.line,
    required this.text,
  });

  /// Vault path of the page and the line's 1-based number.
  final String path;
  final int line;

  /// The line as a reader sees it: tag calls, task markers and link
  /// wrappers removed.
  final String text;
}

final _tagCall = RegExp(
  r'''#(?:tylog|anthorum)\.tag\(\s*"((?:\\.|[^"\\])*)"\s*\)''',
);

/// Lines of [source] (a daily page at [path]) carrying one of [tags], top
/// to bottom.
List<DocumentInboxLine> documentInboxLines(
  String path,
  String source,
  Set<String> tags,
) {
  final wanted = {for (final tag in tags) tag.toLowerCase()};
  final result = <DocumentInboxLine>[];
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final hit = _tagCall
        .allMatches(line)
        .any((m) => wanted.contains(m.group(1)!.toLowerCase()));
    if (!hit) continue;
    final text = _readable(line);
    if (text.isEmpty) continue;
    result.add(DocumentInboxLine(path: path, line: i + 1, text: text));
  }
  return result;
}

String _readable(String line) => line
    .replaceAll(_tagCall, '')
    .replaceAllMapped(
      RegExp(r'#(?:tylog|anthorum)\.[\w-]+\([^()]*\)\[([^\]]*)\]'),
      (m) => m.group(1)!,
    )
    .replaceFirst(RegExp(r'^\s*(?:[-+]|\d+\.)\s*(?:\[[ xX]\]\s*)?'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
