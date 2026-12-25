/// The formatting mistakes of `page_format.dart` as repair records, so a
/// formatting fix has the same log, tiers and undo as a link repair (SL.2).
library;

import 'heal_apply.dart';
import 'heal_record.dart';
import 'models.dart';
import 'page_format.dart';

/// Formatting check -> tier. Automatic ones only make visible what the writer
/// typed. A card is shown where the fix adds something (a task, a link to a
/// guessed page) or the text may have been meant as it is.
const formatDetectorTier = <String, int>{
  'markdown-heading': 1,
  'star-bullet': 1,
  'markdown-inline': 1,
  'glued-link': 1,
  'escaped-bullet': 2,
  'plus-bullet': 2,
  'markdown-task': 2,
  'markdown-table': 2,
  'wiki-link': 2,
  'dangling-link': 2,
};

/// The formatting checks that look a page up in the index; the others read
/// only the note itself.
const linkedFormatDetectors = {'wiki-link', 'dangling-link'};

typedef FormatLinks = ({
  bool Function(String target) resolves,
  String? Function(String name) suggest,
});

/// Link lookups for [pageFormatFindings] over [notes].
FormatLinks formatLinks(Iterable<NoteRef> notes) {
  final targets = <String>{};
  final byName = <String, Set<String>>{};
  final renamed = <String, Set<String>>{};
  final suffix = RegExp(r'-\d+$');
  for (final note in notes) {
    targets
      ..add(note.id)
      ..add(note.path)
      ..add(note.path.replaceFirst(RegExp(r'\.typ$'), ''));
    for (final name in [note.title, ...note.aliases]) {
      targets.add(name);
      byName.putIfAbsent(name.toLowerCase(), () => {}).add(note.id);
    }
    // The duplicate-id repair renamed ids to `<id>-2` while links kept `<id>`.
    if (suffix.firstMatch(note.id) case final match?) {
      renamed
          .putIfAbsent(note.id.substring(0, match.start), () => {})
          .add(note.id);
    }
  }
  String? suggest(String name) {
    final ids = byName[name.toLowerCase()] ?? renamed[name];
    return ids?.length == 1 ? ids!.single : null;
  }

  return (resolves: targets.contains, suggest: suggest);
}

final _cache = <String, (int, int, List<PageFormatFinding>)>{};

/// [pageFormatFindings] without lookups, kept per page while its text stays
/// the same: Incoming asks again after every answer. A wrong hit is harmless,
/// [formatEdit] checks the lines again.
List<PageFormatFinding> cachedFormatFindings(
  String path,
  String source,
  String stem,
) {
  final known = _cache[path];
  if (known != null &&
      known.$1 == source.length &&
      known.$2 == source.hashCode) {
    return known.$3;
  }
  final findings = pageFormatFindings(source, stem: stem);
  _cache[path] = (source.length, source.hashCode, findings);
  return findings;
}

/// Whether [source] has a `[[name]]` or a link to a missing page.
bool mayNeedLinks(String source, FormatLinks links) =>
    source.contains('[[') ||
    _refTarget
        .allMatches(source)
        .any(
          (m) => !links.resolves(
            m[1]!.replaceAllMapped(RegExp(r'\\(.)'), (c) => c[1]!),
          ),
        );

final _refTarget = RegExp(
  r'#(?:tylog|anthorum)\.ref-note\(\s*"((?:\\.|[^"\\])*)"',
);

/// The check a finding belongs to: its code, except that a `[[name]]` turned
/// into a link is `wiki-link`, not `markdown-inline`.
String formatDetectorOf(PageFormatFinding finding) {
  int links(String text) => 'ref-note('.allMatches(text).length;
  return finding.code == 'markdown-inline' &&
          links(finding.fix ?? '') > links(finding.original)
      ? 'wiki-link'
      : finding.code;
}

/// One formatting fix as an edit of the whole lines it covers, or null when it
/// has no fix or [source] changed.
HealEdit? formatEdit(String path, String source, PageFormatFinding finding) {
  if (applyPageFix(source, finding) == null) return null;
  var start = 0;
  for (var line = 1; line < finding.line; line++) {
    start = source.indexOf('\n', start) + 1;
  }
  return HealEdit(
    path: path,
    start: start,
    before: finding.original,
    after: finding.fix!,
  );
}

/// Records of one [detector] for one page: an automatic fix is one record per
/// different text, so each can be undone alone; cards are one per page.
List<HealRecord> formatRecords({
  required String detector,
  required int tier,
  required String path,
  required String source,
  required List<PageFormatFinding> findings,
  required String at,
  required String device,
}) {
  final groups = <Object, List<HealEdit>>{};
  for (final finding in findings) {
    final edit = formatEdit(path, source, finding);
    if (edit == null) continue;
    final key = tier == 1 ? (edit.before, edit.after) : detector;
    groups.putIfAbsent(key, () => []).add(edit);
  }
  return [
    for (final edits in groups.values)
      HealRecord(
        // A card is known by the texts it covers: a new task id in the fix
        // must not bring a declined card back.
        id: tier == 1
            ? healRecordId(detector, path, edits[0].before, edits[0].after)
            : healRecordId(
                detector,
                path,
                edits.map((e) => e.before).join('\n'),
                '',
              ),
        detector: detector,
        tier: tier,
        status: 'proposed',
        at: at,
        device: device,
        subject: path,
        edits: edits,
        shaBefore: {path: healSha(source)},
        evidence: {'problem': detector, 'by': 'heal/1'},
      ),
  ];
}
