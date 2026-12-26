part of '../scanner.dart';

final _issueStatus = RegExp(
  r'#metadata\(\(\s*"tylog-issue-status"\s*:\s*"(todo|doing|done|cancelled)"\s*,?\s*\)\)',
);

/// `@done` written by `/done` on an issue line (ADR 0005, SC.5b); the
/// status metadata, written by the board, wins when both are present.
final _issueDoneWord = RegExp(
  r'(?<![\p{L}\p{N}_\\])\\?@done(?![\p{L}\p{N}_])',
  unicode: true,
  caseSensitive: false,
);
final _issueGithub = RegExp(
  r'#metadata\(\(\s*"tylog-issue-gh"\s*:\s*(\d+)\s*,?\s*\)\)',
);
final _issueLink = RegExp(
  r'#(?:tylog|anthorum)\.ref-note\("([^"\n]+)"\)(?:\[[^\]\n]*\])?',
);
final _issuePrefix = RegExp(
  r'^\s*(?:(?:\\-|[-+*]|\d+\.)\s+)?(?:\d{1,2}:\d{2}\s+)?',
);
final _issueImport = RegExp(r'#import\s+"[^"]*"(?:\s+as\s+\w+)?');
final _issueShow = RegExp(r'#show:[^\n]*');
final _issueCall = RegExp(r'#(?:tylog|anthorum)\.[\w-]+');
final _issueMetadata = RegExp(r'#metadata\(\([^)]*\)\)');

String _issueProse(String text) {
  var prose = text.substring(0, _issueCommentStart(text));
  for (final pattern in [
    _issueImport,
    _issueShow,
    _issueCall,
    _issueMetadata,
  ]) {
    prose = prose.replaceAll(pattern, ' ');
  }
  return prose;
}

int _issueCommentStart(String text) {
  var quoted = false;
  var escaped = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (char == r'\') {
      escaped = true;
      continue;
    }
    if (char == '"') {
      quoted = !quoted;
      continue;
    }
    if (!quoted && char == '/' && i + 1 < text.length && text[i + 1] == '/') {
      return i;
    }
  }
  return text.length;
}

/// Updates only the issue metadata, provided the indexed line is unchanged.
String setIssueStatus(String source, IssueRef line, String status) {
  if (!const {'todo', 'doing', 'done', 'cancelled'}.contains(status)) {
    throw ArgumentError.value(status, 'status');
  }
  return _setIssueMetadata(
    source,
    line,
    _issueStatus,
    '#metadata(("tylog-issue-status": "$status"))',
  );
}

String setIssueGithubNumber(String source, IssueRef line, int number) {
  if (number <= 0) throw ArgumentError.value(number, 'number');
  return _setIssueMetadata(
    source,
    line,
    _issueGithub,
    '#metadata(("tylog-issue-gh": $number))',
  );
}

String _setIssueMetadata(
  String source,
  IssueRef line,
  RegExp pattern,
  String metadata,
) {
  final lines = source.split('\n');
  if (line.line < 1 ||
      line.line > lines.length ||
      lines[line.line - 1] != line.text) {
    throw StateError('Issue line changed');
  }
  final text = lines[line.line - 1];
  final comment = _issueCommentStart(text);
  final code = text.substring(0, comment);
  final matches = pattern.allMatches(code).toList();
  if (matches.length > 1) throw StateError('Duplicate issue status');
  final status = pattern == _issueGithub ? _issueStatus.firstMatch(code) : null;
  lines[line.line - 1] = matches.isEmpty
      ? status != null
            ? text.replaceRange(status.end, status.end, ' $metadata')
            : comment < text.length
            ? '${code.trimRight()} $metadata ${text.substring(comment)}'
            : text.endsWith('\r')
            ? '${text.substring(0, text.length - 1)} $metadata\r'
            : '$text $metadata'
      : text.replaceRange(matches.single.start, matches.single.end, metadata);
  return lines.join('\n');
}

/// Issues are lines the user wrote: imported articles and screenshot OCR
/// (7.7k of 10k notes on the real vault) never hold one, and scanning their
/// lines cost ~18 s per startup on the P30.
bool _issuePath(String path) => const [
  'daily/',
  'notes/',
  'projects/',
  'ideas/',
  'events/',
].any(path.startsWith);

/// For a daily page's lines: the link each line begins with, and whether text
/// follows it.
final _leadLinks = Expando<List<(String, bool)>>();

(String, bool)? _leadLink(String candidate) {
  final line = candidate.substring(candidate.indexOf(':') + 1);
  final prefix = _issuePrefix.firstMatch(line)!;
  final link = _issueLink.matchAsPrefix(line, prefix.end);
  if (link == null) return null;
  return (link[1]!, line.substring(link.end).trim().isNotEmpty);
}

typedef _MarkedLine = ({
  int number,
  String text,
  String prose,
  List<String> links,
  Set<String> words,
});

/// For a page's lines: those that hold a link or a marker word, for the
/// markers of [signature].
final _markedLines = Expando<({String signature, List<_MarkedLine> lines})>();

_MarkedLine? _markedLine(
  String candidate,
  Map<String, List<RegExp>> markerPatterns,
  Map<String, List<String>> markerWords,
) {
  final separator = candidate.indexOf(':');
  final text = candidate.substring(separator + 1);
  final prose = _issueProse(text);
  final links = [for (final link in _issueLink.allMatches(text)) link[1]!];
  final lower = prose.toLowerCase();
  final words = <String>{
    for (final marker in markerPatterns.entries)
      if (markerWords[marker.key]!.any(lower.contains) &&
          marker.value.any((pattern) => pattern.hasMatch(prose)))
        marker.key,
  };
  if (links.isEmpty && words.isEmpty) return null;
  return (
    number: int.parse(candidate.substring(0, separator)),
    text: text,
    prose: prose,
    links: links,
    words: words,
  );
}

List<String> _issueCandidateLines(String source) {
  final lines = source.split('\n');
  return [
    for (var i = 0; i < lines.length; i++)
      if (lines[i].trim().isNotEmpty) '${i + 1}:${lines[i]}',
  ];
}

Future<List<IssueRef>> _scanIssues(
  VaultStorage storage,
  Map<String, List<String>> sources,
  Map<String, NoteRef> notes,
) async {
  final byName = <String, NoteRef>{};
  for (final note in notes.values) {
    for (final name in [note.id, note.title, ...note.aliases]) {
      byName.putIfAbsent(name, () => note);
    }
  }
  List<String>? configured;
  try {
    const shared = '_system/settings/ai.json';
    const local = '_system/settings/ai.local.json';
    final path = await storage.exists(local) ? local : shared;
    final settings = await storage.exists(path)
        ? jsonDecode(await storage.readText(path))
        : <String, Object?>{};
    final value = settings['tasks']?['enrich']?['markers'];
    if (value is List) configured = value.whereType<String>().toList();
  } catch (_) {
    // Missing or malformed settings use the same discovery default as enrich.
  }
  final counts = <String, int>{};
  final lastUsed = <String, String>{};
  final recent = DateTime.now().subtract(const Duration(days: 365));
  final recentDay =
      '${recent.year.toString().padLeft(4, '0')}-${recent.month.toString().padLeft(2, '0')}-${recent.day.toString().padLeft(2, '0')}';
  if (configured == null) {
    for (final entry in sources.entries) {
      if (!entry.key.startsWith('daily/')) {
        continue;
      }
      for (final (name, hasText) in _leadLinks[entry.value] ??= [
        for (final candidate in entry.value) ?_leadLink(candidate),
      ]) {
        final id = byName[name]?.id ?? name;
        final day = entry.key.split('/').last.replaceFirst('.typ', '');
        if (day.compareTo(lastUsed[id] ?? '') > 0) lastUsed[id] = day;
        if (hasText) counts[id] = (counts[id] ?? 0) + 1;
      }
    }
  }
  final discovered =
      counts.entries
          .where(
            (e) =>
                e.value >= 5 &&
                (lastUsed[e.key] ?? '').compareTo(recentDay) >= 0,
          )
          .toList()
        ..sort((a, b) => b.value.compareTo(a.value));
  final markers = configured == null
      ? discovered.take(12).map((e) => e.key).toList()
      : configured.map((name) => byName[name]?.id ?? name).toList();
  // ADR 0005: the GitHub short commands write these markers (/bug -> @fixit,
  // /featurerequest -> @featurerequest), so they count before any use. An
  // explicitly empty marker list still turns issues off.
  for (final marker
      in configured?.isEmpty == true
          ? const <String>[]
          : githubIssueMarkers.keys) {
    if (!markers.contains(byName[marker]?.id ?? marker)) {
      markers.add(byName[marker]?.id ?? marker);
    }
  }
  RegExp wordPattern(String word) => RegExp(
    '(?<![\\p{L}\\p{N}_])${RegExp.escape(word)}(?![\\p{L}\\p{N}_])',
    unicode: true,
    caseSensitive: false,
  );

  final projectPatterns = {
    for (final note in notes.values.where((note) => note.kind == 'project'))
      note.id: [
        for (final name in [note.title, ...note.aliases])
          if (name.trim().isNotEmpty) wordPattern(name),
      ],
  };
  final markerPatterns = {
    for (final id in markers)
      id: [
        for (final name in [
          id,
          if (byName[id] != null) ...[
            byName[id]!.title,
            ...byName[id]!.aliases,
          ],
        ])
          if (name.trim().isNotEmpty) wordPattern(name),
      ],
  };
  // Cheap substring test before the Unicode word-boundary regexes.
  final markerWords = {
    for (final entry in markerPatterns.entries)
      entry.key: [
        for (final name in [
          entry.key,
          if (byName[entry.key] != null) ...[
            byName[entry.key]!.title,
            ...byName[entry.key]!.aliases,
          ],
        ])
          if (name.trim().isNotEmpty) name.toLowerCase(),
      ],
  };
  final issues = <IssueRef>[];
  final signature = jsonEncode(markerWords);
  for (final entry in sources.entries) {
    if (!_issuePath(entry.key)) continue;
    // The lines of a page that did not change are the same list as in the
    // last pass: only those with a link or a marker word are looked at again.
    // Reading every line of every page took 2 s of each pass on 15,000 pages.
    var kept = _markedLines[entry.value];
    if (kept == null || kept.signature != signature) {
      kept = (
        signature: signature,
        lines: [
          for (final candidate in entry.value)
            ?_markedLine(candidate, markerPatterns, markerWords),
        ],
      );
      _markedLines[entry.value] = kept;
    }
    for (final line in kept.lines) {
      final lineNumber = line.number;
      final text = line.text;
      final prose = line.prose;
      final links = line.links;
      final found = <String>{...line.words};
      for (final link in links) {
        final id = byName[link]?.id ?? link;
        if (markers.contains(id)) found.add(id);
      }
      if (found.isEmpty) continue;
      final projects = <String>{};
      for (final link in links) {
        final note = byName[link];
        if (note?.kind == 'project') projects.add(note!.id);
      }
      for (final project in projectPatterns.entries) {
        if (project.value.any((pattern) => pattern.hasMatch(prose))) {
          projects.add(project.key);
        }
      }
      for (final project in projects) {
        for (final marker in found) {
          if (marker == project) continue;
          issues.add(
            IssueRef(
              notePath: entry.key,
              line: lineNumber,
              text: text,
              projectId: project,
              marker: marker,
              githubNumber: int.tryParse(
                _issueGithub
                        .firstMatch(text.substring(0, _issueCommentStart(text)))
                        ?.group(1) ??
                    '',
              ),
              status:
                  _issueStatus.firstMatch(
                    text.substring(0, _issueCommentStart(text)),
                  )?[1] ??
                  (_issueDoneWord.hasMatch(prose) ? 'done' : 'todo'),
            ),
          );
        }
      }
    }
  }
  return issues;
}
