/// The formatting mistakes of `page_format.dart` as repair records, so a
/// formatting fix has the same log, tiers and undo as a link repair (SL.2).
library;

import 'heal_apply.dart';
import 'heal_record.dart';
import 'models.dart';
import 'page_format.dart';
import 'values.dart' show unescapeTypstString;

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

/// How many pages were checked and not found in the cache, for tests.
var formatPagesChecked = 0;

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
  formatPagesChecked++;
  final findings = pageFormatFindings(source, stem: stem);
  _cache[path] = (source.length, source.hashCode, findings);
  return findings;
}

/// Whether [source] has a `[[name]]` or a link to a missing page.
bool mayNeedLinks(String source, FormatLinks links) =>
    source.contains('[[') ||
    _linkTargets(source).any((target) => !links.resolves(target));

Iterable<String> _linkTargets(String source) => _refTarget
    .allMatches(source)
    .map((match) => unescapeTypstString(match[1]!));

/// What the repair checks need to know of a page to pass over it. The
/// formatting checks go through the days only.
class HealLook {
  HealLook(String path, String source, String stem, {required this.rawRefs})
    : _codes = path.startsWith('daily/')
          ? _fixable(cachedFormatFindings(path, source, stem))
          : const {},
      _wiki = source.contains('[['),
      _targets = _linkTargets(source).toSet();

  static Set<String> _fixable(List<PageFormatFinding> findings) => {
    for (final finding in findings)
      if (finding.fix != null) formatDetectorOf(finding),
  };

  /// The formatting checks that can repair something without looking a page up.
  final Set<String> _codes;

  /// It has links that an import left as they were.
  final bool rawRefs;
  final bool _wiki;
  final Set<String> _targets;

  /// What the checks that look pages up asked last time, with the answers, and
  /// which of them can repair something.
  ({Map<String, bool> resolved, Map<String, String?> named, Set<String> codes})?
  _linked;

  /// Whether the formatting check [detector] can repair something in the page,
  /// with the pages there are now.
  bool mayFind(String detector, FormatLinks links) {
    if (_codes.contains(detector)) return true;
    if (!linkedFormatDetectors.contains(detector)) return false;
    if (!_wiki && _targets.every(links.resolves)) return false;
    final last = _linked;
    if (last == null ||
        last.resolved.entries.any((e) => links.resolves(e.key) != e.value) ||
        last.named.entries.any((e) => links.suggest(e.key) != e.value)) {
      return true;
    }
    return last.codes.contains(detector);
  }

  /// [pageFormatFindings] with lookups; remembers what it asked.
  List<PageFormatFinding> findLinked(
    String source,
    String stem,
    FormatLinks links,
  ) {
    final resolved = <String, bool>{};
    final named = <String, String?>{};
    final findings = pageFormatFindings(
      source,
      stem: stem,
      linkResolves: (target) => resolved[target] ??= links.resolves(target),
      suggestTarget: (name) =>
          named.putIfAbsent(name, () => links.suggest(name)),
    );
    _linked = (resolved: resolved, named: named, codes: _fixable(findings));
    return findings;
  }
}

/// The looks at the pages of one vault, kept between runs: a page is read
/// again only when the index has another fingerprint for it. Reading every
/// day of some years took a phone many seconds each time Incoming opened.
class HealLooks {
  final _pages = <String, (String, Future<HealLook>)>{};

  /// The look at the page at [path], [note] in the index, made by [look] when
  /// the page changed. Two runs at the same time share it.
  Future<HealLook> of(
    NoteRef? note,
    String path,
    Future<HealLook> Function() look,
  ) {
    final now = note?.fingerprint;
    if (now == null) return look();
    if (_pages[path] case (final at, final kept) when at == now) {
      return kept;
    }
    final made = look();
    final entry = _pages[path] = (now, made);
    // A page that could not be read is tried again.
    made.then<void>(
      (_) {},
      onError: (Object _) {
        if (_pages[path] == entry) _pages.remove(path);
      },
    );
    return made;
  }
}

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
