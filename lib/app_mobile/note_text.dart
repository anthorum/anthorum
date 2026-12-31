import 'package:anthorum_core/values.dart';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/project_vault.dart' show ownVaultOf;

const autoRelatedMarker = '// tylog:auto-related';

/// Asset paths a note's source needs to compile, as written: its images
/// (`"assets/…png"`) and the data files it [referencedDataPaths] reads.
Set<String> referencedAssetPaths(String source) => {
  ...RegExp(
    r'"(/?assets/[^"]+\.(?:png|jpe?g|gif|svg|webp|bmp))"',
    caseSensitive: false,
  ).allMatches(source).map((m) => m.group(1)!),
  ...referencedDataPaths(source),
};

/// Files a note's own Typst code reads, such as a chart's
/// `csv("/assets/data/x.csv")`.
Set<String> referencedDataPaths(String source) => RegExp(
  r'\b(?:csv|json|toml|yaml|xml|read)\(\s*"(/?assets/[^"]+)"',
).allMatches(source).map((m) => m.group(1)!).toSet();

/// Stable key of [referencedAssetPaths]: equal keys mean no asset to reload.
String referencedAssetKey(String source) =>
    (referencedAssetPaths(source).toList()..sort()).join('\n');

/// Removes the generated `// tylog:auto-related` block so a relink pass can
/// write a fresh one without duplicating.
///
/// Consumes only the block itself — its `== Related` heading and the
/// `#tylog.ref-note(...)` items — and keeps anything that follows. article-pipeline
/// writes the block last, so today nothing follows it in any of the 159 notes
/// that carry one; truncating to EOF was correct only for as long as that
/// holds. The moment a user types below their Related section, a relink would
/// delete what they wrote, with no error and nothing to undo.
String stripAutoRelated(String source) {
  final marker = RegExp(
    '(?:^|\\n)${RegExp.escape(autoRelatedMarker)}(?:\\r?\\n|\$)',
  ).firstMatch(source);
  if (marker == null) return source;
  final before = source
      .substring(0, marker.start)
      .replaceFirst(RegExp(r'[\r\n]+$'), '');
  final lines = source.substring(marker.end).split('\n');
  final relatedHeading = RegExp(r'^\s*=+\s');
  final refItem = RegExp(r'^\s*(?:[-+*]\s*)?#(?:tylog|anthorum)\.ref-note\(');
  var i = 0;
  if (i < lines.length && relatedHeading.hasMatch(lines[i])) i++;
  while (i < lines.length &&
      (lines[i].trim().isEmpty || refItem.hasMatch(lines[i]))) {
    i++;
  }
  final tail = lines
      .sublist(i)
      .join('\n')
      .replaceFirst(RegExp(r'^[\r\n]+'), '')
      .trimRight();
  return tail.isEmpty ? before : '$before\n\n$tail';
}

/// Typst for the screen: a formula wider than the page is made smaller, where
/// it would run off both sides of a phone. On one line, without a line break.
const shrinkWideFormulas =
    '#show math.equation.where(block: true): it => layout(size => { '
    'let wide = measure(it).width; '
    'if wide <= size.width { it } '
    'else { scale(size.width / wide * 100%, reflow: true, it) } })';

/// [source] with a `#bibliography` of [paths] appended when it cites
/// anything, so `@key` and `#cite(<key>)` resolve in a preview.
String withBibliography(String source, List<String> paths) {
  if (paths.isEmpty ||
      !RegExp(r'(^|[\s\[(])@[A-Za-z0-9_.:-]+|#cite\(').hasMatch(source)) {
    return source;
  }
  final files = paths.map((path) => '"$path"');
  final directive = paths.length == 1
      ? '#bibliography(${files.single})'
      : '#bibliography((${files.join(', ')}))';
  return '$source\n$directive\n';
}

String? refNoteHeading(String source) => _refNoteField(source, 'heading');

/// The passage id a `label:` link points at.
String? refNoteLabel(String source) => _refNoteField(source, 'label');

String? _refNoteField(String source, String name) {
  final match = RegExp(
    '(?:^|[(,\\s])$name'
    r'\s*:\s*"((?:\\.|[^"\\])*)"',
  ).firstMatch(source);
  return match == null ? null : unescapeTypstString(match.group(1)!);
}

/// The articles a "Relink vault" pass may rewrite.
///
/// An `llm_provider` property means article-pipeline generated that note's
/// auto-related block from a language model. Those suggestions beat
/// [suggestLinkTargets], which only matches tags/citations/titles exactly, and
/// both write the same `// tylog:auto-related` block — so relinking such a
/// note would silently replace better links with worse ones. Leave them alone.
List<NoteRef> relinkCandidates(Iterable<NoteRef> notes) => [
  for (final note in notes)
    if (note.kind == 'article' && !_hasLlmLinks(note)) note,
];

bool _hasLlmLinks(NoteRef note) {
  final provider = note.properties['llm_provider'];
  return provider is String && provider.isNotEmpty;
}

/// Whether the page's ⋮ offers Delete page… for [page]: regular pages only.
/// Daily pages, app files and the protected thesis folder are kept; articles
/// and screenshots have their own delete in the Library. Only the page that a
/// project left behind can put it back from its own vault: it stays.
bool canDeletePage(NoteRef page) {
  final path = page.path;
  return path.endsWith('.typ') &&
      !path.startsWith('daily/') &&
      !path.startsWith('_system/') &&
      // Kept in its own place, not in the vault.
      !path.startsWith('ext/') &&
      !path.startsWith('projects/thesis/') &&
      !path.startsWith('articles/') &&
      !path.startsWith('screenshots/') &&
      ownVaultOf(page) == null;
}

List<String> csvValues(String value) =>
    value
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
