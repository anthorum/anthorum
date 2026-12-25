// The coverage list of a total audit (FAST.49): every tracked file once, cut
// into slices for the readers, with marks of what was read and how much is
// left. Texts in, texts out; the command keeps the files.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'dead_code.dart';
import 'feature_list.dart';
import 'file_users.dart';
import 'repo_map.dart';
import 'test_reach.dart';

/// The kinds of files, in the order in which they are read.
const auditKinds = ['code', 'tests', 'docs', 'design', 'data', 'generated'];

/// The most files in one slice: pictures have no lines to count.
const _maxSliceFiles = 200;

/// One file of the list. [sha] is of the bytes when the audit started.
typedef AuditRow = ({
  String path,
  String sha,
  int lines,
  String kind,
  int slice,
});

/// A file that was read, with its [sha] at that moment.
typedef AuditMark = ({String path, String sha});

/// As [RepoFile.sha]: the first 16 hex digits of the sha1.
String auditSha(List<int> bytes) =>
    sha1.convert(bytes).toString().substring(0, 16);

/// Whether [name] can be the name of an audit, and so of its folder.
bool isAuditName(String name) =>
    RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*$').hasMatch(name);

final _dataFile = RegExp(r'\.(csv|tsv|jsonl|lock|sha256|golden)$|\.lock\.');

String _kindOf(String path, List<int> bytes, String? text) {
  if (text != null &&
      (saysGenerated(text) ||
          RegExp(
            r'\.(g|freezed)\.dart$|frb_generated|GeneratedPluginRegistrant',
          ).hasMatch(path))) {
    return 'generated';
  }
  if (path.startsWith('design/')) return 'design';
  if (path.startsWith('docs/')) return 'docs';
  if (isTestPath(path)) return 'tests';
  if (text == null || _dataFile.hasMatch(path)) return 'data';
  return RegExp(r'\.(md|markdown|rst)$').hasMatch(path) ? 'docs' : 'code';
}

/// The text of [bytes], or null when they are not text.
String? auditText(List<int> bytes) {
  if (bytes.take(8000).contains(0)) return null;
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}

/// Every file of [files] (all tracked paths to their bytes) exactly once. A
/// slice holds one kind, neighbouring paths, and at most [lines] lines unless
/// one file alone is longer.
List<AuditRow> auditLedger(Map<String, List<int>> files, {int lines = 8500}) {
  final rows = <String, List<AuditRow>>{};
  for (final path in files.keys.toList()..sort()) {
    if (path.contains(RegExp(r'[\t\r\n]'))) {
      throw FormatException('A path with a tab or a line break', path);
    }
    final bytes = files[path]!;
    final text = auditText(bytes);
    (rows[_kindOf(path, bytes, text)] ??= []).add((
      path: path,
      sha: auditSha(bytes),
      lines: text == null ? 0 : const LineSplitter().convert(text).length,
      kind: '',
      slice: 0,
    ));
  }
  final out = <AuditRow>[];
  var slice = 0;
  for (final kind in auditKinds) {
    var held = 0, count = 0;
    for (final row in rows[kind] ?? const <AuditRow>[]) {
      if (count == 0 || held + row.lines > lines || count == _maxSliceFiles) {
        slice++;
        held = count = 0;
      }
      held += row.lines;
      count++;
      out.add((
        path: row.path,
        sha: row.sha,
        lines: row.lines,
        kind: kind,
        slice: slice,
      ));
    }
  }
  return out;
}

String encodeAuditLedger(List<AuditRow> rows) => [
  'path\tsha\tlines\tkind\tslice',
  for (final r in rows)
    '${r.path}\t${r.sha}\t${r.lines}\t${r.kind}\t${r.slice}',
  '',
].join('\n');

List<AuditRow> decodeAuditLedger(String tsv) => [
  for (final line in const LineSplitter().convert(tsv).skip(1))
    if (line.split('\t') case [
      final path,
      final sha,
      final lines,
      final kind,
      final slice,
    ])
      (
        path: path,
        sha: sha,
        lines: int.parse(lines),
        kind: kind,
        slice: int.parse(slice),
      )
    else
      throw FormatException('Not a line of an audit ledger', line),
];

String encodeAuditMarks(Iterable<AuditMark> marks) =>
    marks.map((m) => '${m.path}\t${m.sha}\n').join();

/// A line that a stopped write cut short is left out: the file counts as
/// unread.
List<AuditMark> decodeAuditMarks(String tsv) => [
  for (final line in const LineSplitter().convert(tsv))
    if (line.split('\t') case [final path, final sha] when sha.length == 16)
      (path: path, sha: sha),
];

/// What is read and what is not. [now] is every tracked file with its sha; the
/// last of two marks of one file counts.
class AuditStatus {
  AuditStatus(this.ledger, Iterable<AuditMark> marks, Map<String, String> now) {
    final read = {for (final m in marks) m.path: m.sha};
    final listed = <String>{};
    for (final row in ledger) {
      listed.add(row.path);
      final sha = now[row.path];
      if (sha == null) {
        gone.add(row.path);
      } else if (read[row.path] == null) {
        unread.add(row);
      } else if (read[row.path] != sha) {
        stale.add(row);
      } else {
        done.add(row);
      }
    }
    added.addAll(now.keys.where((p) => !listed.contains(p)).toList()..sort());
  }
  final List<AuditRow> ledger;

  /// [stale]: read, but the file changed afterwards.
  final done = <AuditRow>[], unread = <AuditRow>[], stale = <AuditRow>[];

  /// Listed but no longer in the repository, and the other way round.
  final gone = <String>[], added = <String>[];

  /// [most] paths of each list, null for all.
  String toText({int? most = 40}) {
    final out = <String>[];
    int sum(Iterable<AuditRow> rows) => rows.fold(0, (n, r) => n + r.lines);
    String share(String what, Iterable<AuditRow> has, Iterable<AuditRow> of) {
      final percent = of.isEmpty ? 100.0 : 100 * has.length / of.length;
      // Rounded down: 100% only when every file is read.
      final shown = (percent * 10).floor() / 10;
      return '$what: read ${has.length} of ${of.length} files ($shown%), '
          '${sum(has)} of ${sum(of)} lines';
    }

    final left = gone.toSet();
    final still = ledger.where((r) => !left.contains(r.path)).toList();
    out.add(share('all', done, still));
    for (final kind in auditKinds) {
      final of = still.where((r) => r.kind == kind).toList();
      if (of.isEmpty) continue;
      out.add('  ${share(kind, done.where((r) => r.kind == kind), of)}');
    }
    void list(String title, List<String> paths) {
      if (paths.isEmpty) return;
      final shown = most == null ? paths : paths.take(most).toList();
      out.add('$title: ${paths.length}');
      out.addAll(shown.map((p) => '  $p'));
      if (shown.length < paths.length) {
        out.add('  ... ${paths.length - shown.length} more (--all lists them)');
      }
    }

    final open = {
      for (final r in unread) r.slice,
      for (final r in stale) r.slice,
    };
    if (open.isNotEmpty) {
      out.add('slices open: ${open.length} (${_ranges(open)})');
    }
    String named(AuditRow r) => '${r.path} (slice ${r.slice})';
    list('unread', [for (final r in unread) named(r)]);
    list('changed after it was read', [for (final r in stale) named(r)]);
    list('new, in no slice', added);
    list('gone since the start', gone);
    return out.join('\n');
  }
}

/// One line per file of [rows] with what the map knows, for the reader of a
/// slice. [files] are the tracked files as bytes, [changed] the day of each
/// file's last commit, [cycles] what `tool/cycles.py --files` says of a file.
String auditFacts(
  List<AuditRow> rows,
  Map<String, List<int>> files,
  RepoMap map, {
  Map<String, String> changed = const {},
  Map<String, String> cycles = const {},
  FeatureList? features,
}) {
  String? text(String path) =>
      files[path] == null ? null : auditText(files[path]!);
  final users = FileUsers(map, text);
  final walk = TestWalk(
    map,
    testSources: {
      for (final f in map.files)
        if (f.lang == 'dart' &&
            RegExp(r'^(packages/[^/]+/)?test/').hasMatch(f.path))
          f.path: text(f.path) ?? '',
    },
  );
  final report = findDeadCode(files, map);
  final dead = <String, Map<String, int>>{};
  void count(String path, String status, bool sure, [String what = '']) {
    final label =
        '$what${status == 'testOnly' ? 'test-only' : status}${sure ? '' : '?'}';
    final all = dead[path] ??= {};
    all[label] = (all[label] ?? 0) + 1;
  }

  for (final d in report.declarations) {
    count(d.path, d.status, d.sure);
  }
  for (final f in report.files) {
    count(f.path, f.status, f.sure, 'whole file ');
  }

  bool tool(String path) =>
      RegExp(r'^(packages/[^/]+/)?(tool|scripts)/').hasMatch(path);
  String facts(AuditRow row) {
    final file = walk.files[row.path];
    final source = text(row.path) ?? '';
    final known = file != null && isCodeLang(file.lang);
    final by = known ? users.of(row.path) : const <String>[];
    final tests = by.where(isTestPath).toList();
    final tools = by.where((p) => !isTestPath(p) && tool(p)).length;
    final app = by.length - tests.length - tools;
    final entry =
        known &&
        (isEntryFile(row.path, source) ||
            file.defs.any((d) => d.name == 'main'));
    return [
      row.path,
      '${row.lines}',
      !known
          ? '-'
          : by.isEmpty
          ? (entry ? 'entry' : 'nobody')
          : '${entry ? 'entry ' : ''}$app/$tools/${tests.length}',
      if (!known)
        '-'
      else ...[
        [
          '${walk.reaching([row.path]).where((p) => p != row.path && _testRun.hasMatch(p)).length}',
          for (final t in tests.take(3)) t.split('/').last,
        ].join(' '),
      ],
      dead[row.path]?.entries.map((e) => '${e.value} ${e.key}').join(', ') ??
          '-',
      cycles[row.path] ?? '-',
      changed[row.path] ?? 'unknown',
      features?.of(row.path) ?? '-',
    ].join('\t');
  }

  return [
    'path\tlines\tusers app/tools/tests\ttests that reach it\tdead\tcycles\tlast change\tfeature',
    for (final row in rows) facts(row),
  ].join('\n');
}

/// A file whose tests a runner starts; not a helper in a test folder.
final _testRun = RegExp(
  r'_test\.[^./]+$|(^|/)test_[^/]*\.py$|(^|[/_])tests\.rs$',
);

/// `1-3, 7` for {1, 2, 3, 7}.
String _ranges(Set<int> numbers) {
  final out = <String>[];
  int? first, last;
  for (final n in [...numbers.toList()..sort(), null]) {
    if (last != null && n == last + 1) {
      last = n;
      continue;
    }
    if (first != null) out.add(first == last ? '$first' : '$first-$last');
    first = last = n;
  }
  return out.join(', ');
}
