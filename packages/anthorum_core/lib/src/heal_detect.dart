import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../safe_file_name.dart';
import 'attention.dart';
import 'heal_record.dart';
import 'heal_apply.dart';
import 'heal_format.dart';
import 'helper_name.dart';
import 'scanner.dart';
import 'models.dart';
import 'page_format.dart';
import 'storage.dart';
import 'values.dart';

class HealRefused implements Exception {
  const HealRefused(this.reason);
  final String reason; // counts only, never paths or text
  @override
  String toString() => reason;
}

/// detector name -> tier (1 auto, 2 review card). Every detector of Wave 59 is listed from the start.
const detectorTier = <String, int>{
  'empty-target': 1,
  'journal-date': 1,
  'literal-code': 1,
  'case-only': 1,
  'md-path': 1,
  'anchor': 1,
  'redirect': 1,
  'raw-ref': 1,
  'same-name': 2,
  'create-page': 2,
  'needs-import': 2,
  'drop-link': 2,
  'deleted-target': 2,
  ...formatDetectorTier,
};

/// How much a detector needs before it can run, cheapest first (Tinymist's
/// analysis levels): `source` reads only the note itself, `vault` needs the
/// vault index (link resolution over every note), `compile` needs a Typst
/// compile. Run a check at the cheapest level that can answer: source ones
/// on demand while editing, index ones after indexing, compile ones only in
/// the background.
enum HealLevel { source, vault, compile }

/// detector name -> level. A new detector must be listed here and in
/// [detectorTier] (`heal_levels_test.dart` fails otherwise).
const detectorLevel = <String, HealLevel>{
  'empty-target': HealLevel.source,
  'journal-date': HealLevel.vault,
  'literal-code': HealLevel.vault,
  'case-only': HealLevel.vault,
  'md-path': HealLevel.vault,
  'anchor': HealLevel.vault,
  'redirect': HealLevel.vault,
  'raw-ref': HealLevel.source,
  'same-name': HealLevel.vault,
  'create-page': HealLevel.vault,
  'needs-import': HealLevel.vault,
  'drop-link': HealLevel.vault,
  'deleted-target': HealLevel.vault,
  'markdown-heading': HealLevel.source,
  'star-bullet': HealLevel.source,
  'markdown-inline': HealLevel.source,
  'glued-link': HealLevel.source,
  'escaped-bullet': HealLevel.source,
  'plus-bullet': HealLevel.source,
  'markdown-task': HealLevel.source,
  'markdown-table': HealLevel.source,
  'wiki-link': HealLevel.vault,
  'dangling-link': HealLevel.vault,
};

class HealProblem {
  const HealProblem(this.path, this.target, {required this.ambiguous});
  final String path, target;
  final bool ambiguous;
}

class HealContext {
  HealContext({
    required this.index,
    required this.read,
    required this.problems,
    required this.ledger,
    required this.now,
    required this.device,
    this.redirects = const {},
    HealLooks? looks,
  }) : _looks = looks ?? HealLooks();
  final HealLooks _looks;
  final VaultIndex index;
  final Future<String> Function(String path) read;
  final List<HealProblem> problems;
  final HealLedger ledger;
  final DateTime now;
  final String device;
  final Map<String, String>
  redirects; // old target text -> new note id ('' = deleted)
  // Built once per run: detectors ask for every broken link, and a walk of
  // all notes per link froze the phone for minutes (FR recheck on the P30).
  late final List<NoteRef> notes = index.notesByPath.values.toList();
  late final HealNames names = HealNames(notes);
  final Map<String, String> _groups = {};
  String group(String target) =>
      _groups.putIfAbsent(target, () => names.group(target));
  final Map<String, Future<String>> _texts = {};
  Future<String> text(String path) =>
      _texts.putIfAbsent(path, () => read(path));
  late final Map<String, String> sameNames = sameNameMap(this);
  final Map<String, List<RefNoteCall>> _calls = {};
  List<RefNoteCall> calls(String source) =>
      _calls.putIfAbsent(source, () => refNoteCalls(source));
  late final FormatLinks _formatLinks = formatLinks(notes);
  final Map<(String, bool), Future<List<PageFormatFinding>>> _formats = {};

  final Map<String, Future<HealLook>> _looked = {};

  Future<HealLook> look(String path) =>
      _looked[path] ??= _looks.of(index.notesByPath[path], path, () async {
        final source = await text(path);
        return HealLook(
          path,
          source,
          _stem(path),
          rawRefs:
              hasHelperCall(source, 'ref-note') &&
              rawRefNoteCalls(source).isNotEmpty,
        );
      });

  static String _stem(String path) =>
      path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');

  /// Whether the formatting check [detector] can repair something in
  /// the page at [path].
  Future<bool> mayFind(String path, String detector) async =>
      (await _lookOrNull(path))?.mayFind(detector, _formatLinks) ?? false;

  /// Null for a page that can't be looked at: it must not end the run.
  Future<HealLook?> _lookOrNull(String path) async {
    try {
      return await look(path);
    } on Object {
      return null; // The page went away since the index was made.
    }
  }

  /// Looks at the pages the checks go through, a few side by side.
  Future<void> lookAhead({required bool formats, required bool rawRefs}) async {
    final pages = [
      for (final note in notes)
        if (!isHealProtectedPath(note.path) &&
            (formats && note.path.startsWith('daily/') ||
                rawRefs && _imported(note)))
          note.path,
    ].iterator;
    Future<void> worker() async {
      while (pages.moveNext()) {
        await _lookOrNull(pages.current);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  }

  /// Formatting mistakes of [path]; [linked] also looks pages up.
  Future<List<PageFormatFinding>> format(String path, {bool linked = false}) =>
      _formats.putIfAbsent((path, linked), () async {
        final source = await text(path);
        final stem = _stem(path);
        if (!linked) return cachedFormatFindings(path, source, stem);
        if (!mayNeedLinks(source, _formatLinks)) return format(path);
        return (await look(path)).findLinked(source, stem, _formatLinks);
      });
}

/// The note names [healGroup] looks up, indexed once.
class HealNames {
  HealNames(List<NoteRef> notes) {
    for (final note in notes) {
      ids.add(note.id);
      idsAndTitles
        ..add(note.id)
        ..add(note.title);
      byId.putIfAbsent(note.id, () => note);
      byIdAll.putIfAbsent(note.id, () => []).add(note);
      final basename = note.path.split('/').last;
      final dot = basename.lastIndexOf('.');
      final stem = dot > 0 ? basename.substring(0, dot) : basename;
      for (final name in {note.title, ...note.aliases, stem}) {
        byName.putIfAbsent(name, () => []).add(note);
      }
      for (final name in [note.id, note.title, ...note.aliases, stem]) {
        if (name.isEmpty) continue;
        byFolded.putIfAbsent(name.toLowerCase(), () => {}).add(note.id);
      }
    }
  }

  final ids = <String>{};
  final idsAndTitles = <String>{};
  final byId = <String, NoteRef>{};
  final byIdAll = <String, List<NoteRef>>{};

  /// Exact title, alias or file stem -> notes, in index order.
  final byName = <String, List<NoteRef>>{};

  /// Lower-cased id, title, alias or file stem -> note ids.
  final byFolded = <String, Set<String>>{};

  String group(String target) {
    if (target.isEmpty) return 'empty';
    if (target.contains('#')) return 'anchor';
    if (target.toLowerCase().endsWith('.md')) return 'md_path';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(target) &&
        !idsAndTitles.contains(target)) {
      return 'date';
    }
    final suffix = RegExp(r'-\d+$').firstMatch(target);
    if (suffix != null && ids.contains(target.substring(0, suffix.start))) {
      return 'suffix_id';
    }
    // shortcut: toLowerCase is not full casefold (ß); upgrade if parity shows it
    if (byFolded[target.toLowerCase()]?.length == 1) return 'case_only';
    if (target.contains('/')) return 'namespace';
    if (RegExp(r'^(?:md|obs|lsq)-[0-9a-f]+$').hasMatch(target)) {
      return 'dead_id';
    }
    return 'plain_name';
  }
}

/// Parses the index problems; throws [HealRefused] on a degraded index.
HealContext healContextFor(
  VaultIndex index,
  Future<String> Function(String path) read, {
  HealLedger? ledger,
  DateTime? now,
  String device = '',
  Map<String, String> redirects = const {},
  bool ownTextOnly = false,
  HealLooks? looks,
}) {
  if (index.problems.any((p) => p.code == 'index-publish-held')) {
    throw const HealRefused('index publish held');
  }
  final fallbacks = index.problems
      .where((p) => p.code == 'metadata-fallback')
      .length;
  // A phone's index has more of these; checks that read only the note itself
  // do not depend on them.
  if (fallbacks > 100 && !ownTextOnly) {
    throw HealRefused('$fallbacks metadata-fallback problems');
  }
  final problems = <HealProblem>[];
  final seen = <(String, String)>{};
  final pattern = RegExp(r'^(unresolved|ambiguous) link: (.*)$');
  for (final problem in index.problems) {
    if ((problem.code != 'broken-link' && problem.code != 'ambiguous-link') ||
        isHealProtectedPath(problem.subject)) {
      continue;
    }
    final match = pattern.firstMatch(problem.message);
    if (match != null && seen.add((problem.subject, match[2]!))) {
      problems.add(
        HealProblem(
          problem.subject,
          match[2]!,
          ambiguous: match[1] == 'ambiguous',
        ),
      );
    }
  }
  return HealContext(
    index: index,
    read: read,
    problems: problems,
    ledger: ledger ?? HealLedger([]),
    now: now ?? DateTime.now(),
    device: device,
    redirects: redirects,
    looks: looks,
  );
}

/// 'empty', 'anchor', 'md_path', 'date', 'suffix_id', 'case_only', 'namespace', 'dead_id' or 'plain_name'.
String healGroup(String target, List<NoteRef> notes) =>
    HealNames(notes).group(target);

Map<String, String> redirectMap(List<Decision> ledger) {
  final latest = <String, Decision>{};
  for (final row in ledger) {
    if (row.source != 'redirect' || row.action != 'accepted') continue;
    final previous = latest[row.item];
    if (previous == null || row.at.compareTo(previous.at) >= 0) {
      latest[row.item] = row;
    }
  }
  return {
    for (final entry in latest.entries) entry.key: entry.value.target ?? '',
  };
}

Future<Map<String, String>> loadRedirects(VaultStorage storage) async =>
    redirectMap(await loadDecisions(storage, includeEnrichment: false));

typedef HealDetector = Future<List<HealRecord>> Function(HealContext context);
const healDetectors = <String, HealDetector>{
  'empty-target': detectEmptyTarget,
  'journal-date': detectJournalDate,
  'literal-code': detectLiteralCode,
  'case-only': detectCaseOnly,
  'md-path': detectMdPath,
  'anchor': detectAnchor,
  'redirect': detectRedirect,
  'raw-ref': detectRawRef,
  'same-name': detectSameName,
  'create-page': detectCreatePage,
  'needs-import': detectNeedsImport,
  'drop-link': detectDropLink,
  'deleted-target': detectDeletedTarget,
  // Formatting last: a line a link check also repairs waits for the next run.
  'markdown-heading': _detectMarkdownHeading,
  'star-bullet': _detectStarBullet,
  'markdown-inline': _detectMarkdownInline,
  'glued-link': _detectGluedLink,
  'escaped-bullet': _detectEscapedBullet,
  'plus-bullet': _detectPlusBullet,
  'markdown-task': _detectMarkdownTask,
  'markdown-table': _detectMarkdownTable,
  'wiki-link': _detectWikiLink,
  'dangling-link': _detectDanglingLink,
};

/// [looks] keeps between runs what was seen in each page, so that the next run
/// reads only the pages that changed.
Future<List<HealRecord>> detectHeal(
  VaultIndex index,
  Future<String> Function(String path) read,
  HealLedger ledger, {
  Set<String>? only,
  DateTime? now,
  String device = '',
  Map<String, String> redirects = const {},
  Map<String, HealDetector>? detectors,
  Set<HealLevel>? levels,
  HealLooks? looks,
}) async {
  final context = healContextFor(
    index,
    read,
    ledger: ledger,
    now: now,
    device: device,
    redirects: redirects,
    ownTextOnly: levels != null && levels.every((l) => l == HealLevel.source),
    looks: looks,
  );
  bool runs(String name) =>
      (only == null || only.contains(name)) &&
      (levels == null ||
          levels.contains(detectorLevel[name] ?? HealLevel.compile));
  final result = <HealRecord>[];
  final occupied = <String, List<HealEdit>>{};
  // By range: a formatting fix covers whole lines, a link repair a few words.
  bool taken(HealEdit e) => (occupied[e.path] ?? const []).any(
    (o) =>
        o.start == e.start ||
        o.start < e.start + e.before.length &&
            e.start < o.start + o.before.length,
  );
  void occupy(Iterable<HealEdit> edits) {
    for (final e in edits) {
      occupied.putIfAbsent(e.path, () => []).add(e);
    }
  }

  if (detectors == null) {
    await context.lookAhead(
      formats: formatDetectorTier.keys.any(runs),
      rawRefs: runs('raw-ref'),
    );
  }
  for (final entry in (detectors ?? healDetectors).entries) {
    if (!runs(entry.key)) continue;
    final records = [...await entry.value(context)];
    records.sort((a, b) => a.subject.compareTo(b.subject));
    final alternatives = <HealEdit>[];
    for (final record in records) {
      if (ledger.blocks(record.id) || record.edits.any(taken)) {
        continue;
      }
      result.add(record);
      if (entry.key == 'md-path' && record.tier == 2) {
        alternatives.addAll(record.edits);
      } else {
        occupy(record.edits);
      }
    }
    occupy(alternatives);
  }
  return result;
}

/// Daily pages only: imported and typed Markdown
/// collects there, other notes may show it on purpose.
Future<List<HealRecord>> _detectFormat(
  HealContext context,
  String detector,
) async {
  final records = <HealRecord>[];
  for (final note in context.notes) {
    if (!note.path.startsWith('daily/') || isHealProtectedPath(note.path)) {
      continue;
    }
    if (!await context.mayFind(note.path, detector)) continue;
    final String source;
    final List<PageFormatFinding> findings;
    try {
      source = await context.text(note.path);
      findings = [
        for (final finding in await context.format(
          note.path,
          linked: linkedFormatDetectors.contains(detector),
        ))
          if (formatDetectorOf(finding) == detector) finding,
      ];
    } on Exception {
      continue; // The page went away since it was looked at.
    }
    if (findings.isEmpty) continue;
    records.addAll(
      formatRecords(
        detector: detector,
        tier: detectorTier[detector]!,
        path: note.path,
        source: source,
        findings: findings,
        at: context.now.toIso8601String(),
        device: context.device,
      ),
    );
  }
  return records;
}

Future<List<HealRecord>> _detectMarkdownHeading(HealContext c) =>
    _detectFormat(c, 'markdown-heading');
Future<List<HealRecord>> _detectStarBullet(HealContext c) =>
    _detectFormat(c, 'star-bullet');
Future<List<HealRecord>> _detectMarkdownInline(HealContext c) =>
    _detectFormat(c, 'markdown-inline');
Future<List<HealRecord>> _detectGluedLink(HealContext c) =>
    _detectFormat(c, 'glued-link');
Future<List<HealRecord>> _detectEscapedBullet(HealContext c) =>
    _detectFormat(c, 'escaped-bullet');
Future<List<HealRecord>> _detectPlusBullet(HealContext c) =>
    _detectFormat(c, 'plus-bullet');
Future<List<HealRecord>> _detectMarkdownTask(HealContext c) =>
    _detectFormat(c, 'markdown-task');
Future<List<HealRecord>> _detectMarkdownTable(HealContext c) =>
    _detectFormat(c, 'markdown-table');
Future<List<HealRecord>> _detectWikiLink(HealContext c) =>
    _detectFormat(c, 'wiki-link');
Future<List<HealRecord>> _detectDanglingLink(HealContext c) =>
    _detectFormat(c, 'dangling-link');

Future<List<HealRecord>> detectEmptyTarget(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    if (context.group(problem.target) != 'empty' ||
        isHealProtectedPath(problem.path)) {
      continue;
    }
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final call in context.calls(source)) {
      if (call.target.isNotEmpty ||
          call.args.trim().isNotEmpty ||
          call.labelStart == null) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final after = source.substring(call.labelStart!, call.labelEnd!);
      groups
          .putIfAbsent(before, () => [])
          .add(
            HealEdit(
              path: problem.path,
              start: call.start,
              before: before,
              after: after,
            ),
          );
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'empty-target',
          tier: detectorTier['empty-target']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {'problem': 'broken-link', 'target': '', 'by': 'heal/1'},
        ),
      );
    }
  }
  return records;
}

Future<List<HealRecord>> detectJournalDate(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    final date = journalDate(problem.target);
    if (date == null || isHealProtectedPath(problem.path)) continue;
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final call in context.calls(source)) {
      if (call.target != problem.target ||
          call.args.trim().isNotEmpty ||
          call.labelStart == null) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final label = source.substring(call.labelStart!, call.labelEnd!);
      groups
          .putIfAbsent(before, () => [])
          .add(
            HealEdit(
              path: problem.path,
              start: call.start,
              before: before,
              after: '#$helperName.date-ref("$date")[$label]',
            ),
          );
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'journal-date',
          tier: detectorTier['journal-date']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': problem.target,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

/// ISO date a journal-title link means, or null.
String? journalDate(String name) {
  final match = RegExp(
    r'^(?:(\d{4})[-_](\d{1,2})[-_](\d{1,2})(?: (?:Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day)?|(\d{4})(\d{2})(\d{2}))$',
  ).firstMatch(name);
  if (match == null) return null;
  final year = int.parse(match[1] ?? match[4]!);
  final month = int.parse(match[2] ?? match[5]!);
  final day = int.parse(match[3] ?? match[6]!);
  final date = DateTime(year, month, day);
  if (year == 0 ||
      date.year != year ||
      date.month != month ||
      date.day != day) {
    return null;
  }
  return '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
}

Future<List<HealRecord>> detectLiteralCode(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    final group = context.group(problem.target);
    final kind = plainNameKind(problem.target);
    if ((group != 'plain_name' && group != 'namespace') ||
        (kind != 'code' && kind != 'junk') ||
        isHealProtectedPath(problem.path)) {
      continue;
    }
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final call in context.calls(source)) {
      if (call.target != problem.target ||
          call.args.trim().isNotEmpty ||
          call.labelStart == null) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final label = source.substring(call.labelStart!, call.labelEnd!);
      groups
          .putIfAbsent(before, () => [])
          .add(
            HealEdit(
              path: problem.path,
              start: call.start,
              before: before,
              after: r'\[\[' + label + r'\]\]',
            ),
          );
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'literal-code',
          tier: detectorTier['literal-code']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': problem.target,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

/// 'damaged', 'iade_assets', 'journal_date', 'code', 'junk' or 'other'.
String plainNameKind(String name) {
  if (name.contains('\n') ||
      name.contains('[[') ||
      name.contains(']]') ||
      name.runes.length > 80) {
    return 'damaged';
  }
  if (name.startsWith('IADE/') ||
      name.startsWith('_assets/') ||
      RegExp(
        r'\.(pdf|png|jpe?g|pptx|docx|zip)$',
        caseSensitive: false,
      ).hasMatch(name)) {
    return 'iade_assets';
  }
  if (journalDate(name) != null) return 'journal_date';
  if (RegExp(r'["$=<>{}`\\%;]|!=|\*/').hasMatch(name)) return 'code';
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(name) ||
      name.contains('email protected')) {
    return 'junk';
  }
  return 'other';
}

Future<List<HealRecord>> detectCaseOnly(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    if (context.group(problem.target) != 'case_only' ||
        isHealProtectedPath(problem.path)) {
      continue;
    }
    // shortcut: toLowerCase is not full casefold (ß); upgrade if parity shows it
    final folded = problem.target.toLowerCase();
    // case_only means one id; only its id is used below.
    final note = context.names.byId[context.names.byFolded[folded]!.single]!;
    // Two pages with one id: the link is already exact, and only a new id on
    // one of them helps.
    if (note.id == problem.target) continue;
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final call in context.calls(source)) {
      if (call.target != problem.target ||
          call.args.trim().isNotEmpty ||
          call.labelStart == null) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final label = source.substring(call.labelStart!, call.labelEnd!);
      groups
          .putIfAbsent(before, () => [])
          .add(
            HealEdit(
              path: problem.path,
              start: call.start,
              before: before,
              after: '#$helperName.ref-note(${typstString(note.id)})[$label]',
            ),
          );
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'case-only',
          tier: detectorTier['case-only']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': problem.target,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

Future<List<HealRecord>> detectMdPath(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    if (context.group(problem.target) != 'md_path' ||
        isHealProtectedPath(problem.path)) {
      continue;
    }
    final name = problem.target
        .split('/')
        .last
        .replaceFirst(RegExp(r'(?:\.md)+$', caseSensitive: false), '');
    final candidates = <String, NoteRef>{
      for (final note in context.names.byName[name] ?? const <NoteRef>[])
        note.id: note,
    };
    if (candidates.isEmpty) continue;
    final source = await context.text(problem.path);
    for (final note in candidates.values) {
      final groups = <String, List<HealEdit>>{};
      for (final call in context.calls(source)) {
        if (call.target != problem.target ||
            call.args.trim().isNotEmpty ||
            call.labelStart == null) {
          continue;
        }
        final before = source.substring(call.start, call.end);
        final label = source.substring(call.labelStart!, call.labelEnd!);
        groups
            .putIfAbsent(before, () => [])
            .add(
              HealEdit(
                path: problem.path,
                start: call.start,
                before: before,
                after: '#$helperName.ref-note(${typstString(note.id)})[$label]',
              ),
            );
      }
      for (final edits in groups.values) {
        records.add(
          HealRecord.proposed(
            detector: 'md-path',
            tier: candidates.length == 1 ? detectorTier['md-path']! : 2,
            at: context.now.toIso8601String(),
            device: context.device,
            subject: problem.path,
            edits: edits,
            shaBefore: {problem.path: healSha(source)},
            evidence: {
              'problem': 'broken-link',
              'target': problem.target,
              'by': 'heal/1',
              if (candidates.length > 1) 'candidates': candidates.length,
            },
          ),
        );
      }
    }
  }
  return records;
}

Future<List<HealRecord>> detectAnchor(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    if (context.group(problem.target) != 'anchor' ||
        isHealProtectedPath(problem.path)) {
      continue;
    }
    final hash = problem.target.indexOf('#');
    final page = problem.target.substring(0, hash);
    NoteRef? note;
    if (page.isEmpty) {
      note = context.index.notesByPath[problem.path];
    } else {
      final candidates = <String, NoteRef>{
        for (final candidate in [
          ...?context.names.byIdAll[page],
          ...?context.names.byName[page],
        ])
          candidate.id: candidate,
      };
      if (candidates.length == 1) note = candidates.values.single;
    }
    if (note == null) continue;
    final heading = findHeading(
      await context.text(note.path),
      problem.target.substring(hash + 1),
    );
    if (heading == null) continue;
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final call in context.calls(source)) {
      if (call.target != problem.target ||
          call.args.trim().isNotEmpty ||
          call.labelStart == null) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final label = source.substring(call.labelStart!, call.labelEnd!);
      groups
          .putIfAbsent(before, () => [])
          .add(
            HealEdit(
              path: problem.path,
              start: call.start,
              before: before,
              after:
                  '#$helperName.ref-note(${typstString(note.id)}, heading: ${typstString(heading)})[$label]',
            ),
          );
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'anchor',
          tier: detectorTier['anchor']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': problem.target,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

/// The heading of [text] that equals [heading] after dropping backslashes before punctuation, or null (port of `_heading`).
String? findHeading(String text, String heading) {
  // shortcut: unicode-aware \w
  String normalise(String value) => value
      .replaceAll(RegExp(r'\\(?=[^\p{L}\p{N}_\s])', unicode: true), '')
      .trim();
  final wanted = normalise(heading);
  final pattern = RegExp(r'^=+\s+(.*?)\s*$');
  for (final line in text.split('\n')) {
    final match = pattern.firstMatch(line);
    if (match != null) {
      final found = normalise(match[1]!);
      if (found == wanted) return found;
    }
  }
  return null;
}

Future<List<HealRecord>> detectRedirect(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    if (isHealProtectedPath(problem.path)) continue;
    var target = problem.target;
    final seen = <String>{};
    var hops = 0;
    while (context.redirects[target]?.isNotEmpty == true) {
      if (!seen.add(target) || ++hops > 5) break;
      target = context.redirects[target]!;
    }
    if (hops == 0 ||
        hops > 5 ||
        seen.contains(target) ||
        !context.names.ids.contains(target)) {
      continue;
    }
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final call in context.calls(source)) {
      if (call.target != problem.target ||
          call.args.trim().isNotEmpty ||
          call.labelStart == null) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final label = source.substring(call.labelStart!, call.labelEnd!);
      groups
          .putIfAbsent(before, () => [])
          .add(
            HealEdit(
              path: problem.path,
              start: call.start,
              before: before,
              after: '#$helperName.ref-note(${typstString(target)})[$label]',
            ),
          );
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'redirect',
          tier: detectorTier['redirect']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': problem.target,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

bool _imported(NoteRef note) => switch (note.properties['import_format']) {
  final String format => format.isNotEmpty,
  _ => false,
};

Future<List<HealRecord>> detectRawRef(HealContext context) async {
  final records = <HealRecord>[];
  for (final note in context.notes) {
    if (!_imported(note) || isHealProtectedPath(note.path)) continue;
    if (!(await context.look(note.path)).rawRefs) continue;
    final source = await context.text(note.path);
    final groups = <String, (String, List<HealEdit>)>{};
    for (final call in rawRefNoteCalls(source)) {
      if (call.args.trim().isNotEmpty ||
          call.labelStart == null ||
          call.target.contains('|') ||
          call.target.contains('[[') ||
          call.target.contains(']]')) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final label = unescapeMarkup(
        source.substring(call.labelStart!, call.labelEnd!),
      );
      final after = label == call.target
          ? '[[${call.target}]]'
          : '[[${call.target}|$label]]';
      groups
          .putIfAbsent(before, () => (call.target, []))
          .$2
          .add(
            HealEdit(
              path: note.path,
              start: call.start,
              before: before,
              after: after,
            ),
          );
    }
    for (final (target, edits) in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'raw-ref',
          tier: detectorTier['raw-ref']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: note.path,
          edits: edits,
          shaBefore: {note.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': target,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

Future<List<HealRecord>> detectSameName(HealContext context) async {
  final records = <HealRecord>[];
  final matches = context.sameNames;
  for (final problem in context.problems) {
    final candidate = matches[problem.target];
    if (candidate == null || isHealProtectedPath(problem.path)) continue;
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final call in context.calls(source)) {
      if (call.target != problem.target ||
          call.args.trim().isNotEmpty ||
          call.labelStart == null) {
        continue;
      }
      final before = source.substring(call.start, call.end);
      final label = source.substring(call.labelStart!, call.labelEnd!);
      groups
          .putIfAbsent(before, () => [])
          .add(
            HealEdit(
              path: problem.path,
              start: call.start,
              before: before,
              after: '#$helperName.ref-note(${typstString(candidate)})[$label]',
            ),
          );
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: 'same-name',
          tier: detectorTier['same-name']!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': problem.target,
            'candidate': candidate,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

/// Broken target -> id of the one page it plainly means (port of `same_page_map`); ambiguous targets are left out.
Map<String, String> sameNameMap(HealContext context) {
  final notes = context.notes;
  final byTitle = <String, Set<String>>{};
  for (final note in notes) {
    for (final name in [note.title, ...note.aliases]) {
      for (final key in [name, normPageName(name)]) {
        byTitle.putIfAbsent(key, () => {}).add(note.id);
      }
    }
  }
  final result = <String, String>{};
  for (final problem in context.problems) {
    final target = problem.target;
    final group = context.group(target);
    if ((group != 'plain_name' && group != 'namespace') ||
        plainNameKind(target) != 'other') {
      continue;
    }
    for (final key in [target.replaceAll('/', '___'), normPageName(target)]) {
      final ids = byTitle[key];
      if (ids != null && ids.length == 1) {
        result[target] = ids.single;
        break;
      }
    }
  }
  return result;
}

/// NFKC, runs of non-letters/digits to one space, lower case, trimmed (port of `norm`).
String normPageName(String text) => unorm
    .nfkc(text)
    // shortcut: Python \W also treats combining marks as separators
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .toLowerCase()
    .trim();

Future<List<HealRecord>> detectCreatePage(HealContext context) async {
  final notes = context.notes;
  final existing = <String>{};
  final paths = <String>{};
  for (final note in notes) {
    final stem = note.path
        .split('/')
        .last
        .replaceFirst(RegExp(r'\.typ$', caseSensitive: false), '');
    existing.addAll([note.title, ...note.aliases, stem].map(foldPageName));
    paths.add(note.path.toLowerCase());
  }
  final same = context.sameNames;
  final groups = <String, (String, String, int)>{};
  for (final problem in context.problems) {
    final target = problem.target;
    final group = context.group(target);
    final folded = foldPageName(target);
    if (isHealProtectedPath(problem.path) ||
        (group != 'plain_name' && group != 'namespace') ||
        plainNameKind(target) != 'other' ||
        same.containsKey(target) ||
        existing.contains(folded)) {
      continue;
    }
    final source = await context.text(problem.path);
    final count = context
        .calls(source)
        .where(
          (call) =>
              call.target == target &&
              call.args.trim().isEmpty &&
              call.labelStart != null,
        )
        .length;
    // Python plan_pages names every broken page, also ones only written as text, so count may be 0.
    final previous = groups[folded];
    groups[folded] = previous == null
        ? (target, problem.path, count)
        : (previous.$1, previous.$2, previous.$3 + count);
  }
  final records = <HealRecord>[];
  for (final entry in groups.entries) {
    final (title, subject, refs) = entry.value;
    final base = safeNoteFileName(title);
    var path = 'notes/$base.typ';
    var number = 2;
    while (!paths.add(path.toLowerCase())) {
      path = 'notes/$base (${number++}).typ';
    }
    final id = 'heal-${healSha(entry.key).substring(0, 12)}';
    final header = serializeNoteHeader(
      NoteMetadataDraft(id: id, title: title, kind: 'note'),
    );
    records.add(
      HealRecord.proposed(
        detector: 'create-page',
        tier: detectorTier['create-page']!,
        at: context.now.toIso8601String(),
        device: context.device,
        subject: subject,
        edits: [
          HealEdit(
            path: path,
            start: 0,
            before: '',
            after:
                '#import "/_system/$helperName.typ" as $helperName\n\n$header\n\n= ${escapeMarkup(title)}\n\n',
          ),
        ],
        evidence: {
          'problem': 'broken-link',
          'target': title,
          'title': title,
          'kind': 'note',
          'refs': refs,
          'by': 'heal/1',
        },
      ),
    );
  }
  return records;
}

Future<List<HealRecord>> detectNeedsImport(HealContext context) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    if (problem.ambiguous ||
        isHealProtectedPath(problem.path) ||
        plainNameKind(problem.target) != 'iade_assets') {
      continue;
    }
    final source = await context.text(problem.path);
    final calls = context
        .calls(source)
        .where(
          (call) =>
              call.target == problem.target &&
              call.args.trim().isEmpty &&
              call.labelStart != null,
        )
        .length;
    records.add(
      HealRecord.proposed(
        detector: 'needs-import',
        tier: detectorTier['needs-import']!,
        at: context.now.toIso8601String(),
        device: context.device,
        subject: problem.path,
        edits: [],
        evidence: {
          'problem': 'broken-link',
          'target': problem.target,
          'calls': calls,
          'by': 'heal/1',
        },
      ),
    );
  }
  return records;
}

List<HealEdit> _dropEdits(String path, String text, String target) {
  final calls = refNoteCalls(text)
      .where(
        (call) =>
            call.target == target &&
            call.args.trim().isEmpty &&
            call.labelStart != null,
      )
      .toList();
  final edits = <HealEdit>[];
  final removed = <(int, int)>[];
  var start = 0;
  for (final part in text.split('\n')) {
    final end =
        start + part.length + (start + part.length < text.length ? 1 : 0);
    final line = text.substring(start, end);
    for (final call in calls) {
      if (call.start < start || call.end > end) continue;
      if (RegExp(r'^\s*[-+]\s*$').hasMatch(text.substring(start, call.start)) &&
          text.substring(call.end, end).trim().isEmpty) {
        edits.add(HealEdit(path: path, start: start, before: line, after: ''));
        removed.add((start, end));
        break;
      }
    }
    start = end;
  }
  for (final call in calls) {
    if (removed.any(
      (range) => call.start >= range.$1 && call.end <= range.$2,
    )) {
      continue;
    }
    edits.add(
      HealEdit(
        path: path,
        start: call.start,
        before: text.substring(call.start, call.end),
        after: text.substring(call.labelStart!, call.labelEnd!),
      ),
    );
  }
  return edits;
}

Future<List<HealRecord>> _detectDrops(
  HealContext context,
  String detector,
) async {
  final records = <HealRecord>[];
  for (final problem in context.problems) {
    if (isHealProtectedPath(problem.path)) continue;
    final group = context.group(problem.target);
    if (detector == 'drop-link'
        ? (group != 'suffix_id' && group != 'dead_id') ||
              context.redirects.containsKey(problem.target)
        : !context.redirects.containsKey(problem.target) ||
              context.redirects[problem.target] != '') {
      continue;
    }
    final source = await context.text(problem.path);
    final groups = <String, List<HealEdit>>{};
    for (final edit in _dropEdits(problem.path, source, problem.target)) {
      groups.putIfAbsent(edit.before, () => []).add(edit);
    }
    for (final edits in groups.values) {
      records.add(
        HealRecord.proposed(
          detector: detector,
          tier: detectorTier[detector]!,
          at: context.now.toIso8601String(),
          device: context.device,
          subject: problem.path,
          edits: edits,
          shaBefore: {problem.path: healSha(source)},
          evidence: {
            'problem': 'broken-link',
            'target': problem.target,
            'by': 'heal/1',
          },
        ),
      );
    }
  }
  return records;
}

Future<List<HealRecord>> detectDropLink(HealContext context) =>
    _detectDrops(context, 'drop-link');
Future<List<HealRecord>> detectDeletedTarget(HealContext context) =>
    _detectDrops(context, 'deleted-target');

/// The fixes for a link of note [path] that matches several notes (graph
/// format GF.6): one record per note it may mean (its id in [ids]), each
/// rewriting the note's `#tylog.ref-note("<target>")` calls and
/// `[[<target>]]` / `[[<target>|label]]` links to that id, the label kept.
/// Applied and undone like any heal record (the person picks one).
List<HealRecord> pickTargetRecords({
  required String path,
  required String source,
  required String target,
  required List<String> ids,
  required String at,
  required String device,
}) {
  final calls = refNoteCalls(source);
  final markup = linkMarkupText(source);
  final records = <HealRecord>[];
  for (final id in ids) {
    final edits = <HealEdit>[
      for (final call in calls)
        if (call.target == target)
          HealEdit(
            path: path,
            start: call.start,
            before: source.substring(call.start, call.end),
            after:
                '#$helperName.ref-note(${typstString(id)}${call.args})'
                '${call.labelStart == null ? '' : '[${source.substring(call.labelStart!, call.labelEnd!)}]'}',
          ),
      for (final m in RegExp(
        '\\[\\[${RegExp.escape(target)}(\\|[^\\]]*)?\\]\\]',
      ).allMatches(markup))
        // A `[[..]]` inside a ref-note label goes with that call's edit.
        if (!calls.any((c) => m.start >= c.start && m.start < c.end))
          HealEdit(
            path: path,
            start: m.start,
            before: m[0]!,
            after: '[[$id${m[1] ?? '|$target'}]]',
          ),
    ]..sort((a, b) => a.start.compareTo(b.start));
    if (edits.isEmpty) continue;
    records.add(
      HealRecord.proposed(
        detector: 'pick-target',
        tier: 2, // a person's pick, not a detector
        at: at,
        device: device,
        subject: path,
        edits: edits,
        shaBefore: {path: healSha(source)},
        evidence: {
          'problem': 'ambiguous-link',
          'target': target,
          'candidate': id,
          'by': 'person',
        },
      ),
    );
  }
  return records;
}
