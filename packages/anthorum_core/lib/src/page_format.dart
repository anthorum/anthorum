/// Known formatting mistakes on a page, mostly Markdown or Logseq pasted or
/// imported into Typst. Each finding names the exact lines it covers and,
/// when a safe one exists, the replacement for them.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'helper_name.dart';
import 'scanner.dart' show refNoteCalls, typstCommentEnd, typstRawEnd;
import 'storage.dart';
import 'values.dart';

/// `_system/format/proposals/<sha1 hex of the note path's UTF-8>.json`, where a
/// worker may write its proposal for that note. No worker does today.
String modelFixProposalPath(String notePath) =>
    '_system/format/proposals/${sha1.convert(utf8.encode(notePath))}.json';

/// The proposal for [path] as a reviewable finding ([modelFixFinding]) for the
/// current [source]; `[]` when there is no proposal, it is malformed, its
/// `path` is another note, or it is stale. Never throws.
Future<List<PageFormatFinding>> loadModelFixes(
  VaultStorage storage,
  String path,
  String source,
) async {
  try {
    final proposalPath = modelFixProposalPath(path);
    if (!await storage.exists(proposalPath)) return [];
    final proposal = jsonDecode(await storage.readText(proposalPath));
    if (proposal is! Map || proposal['path'] != path) return [];
    final finding = modelFixFinding(source, proposal.cast<String, Object?>());
    return finding == null ? [] : [finding];
  } catch (_) {
    return [];
  }
}

/// A reviewable [PageFormatFinding] (code `model-fix`) from a model's proposal
/// `{line, original, fix, error, model}` for the note text [source], or null
/// when it is not safe to offer. Never throws.
PageFormatFinding? modelFixFinding(
  String source,
  Map<String, Object?> proposal,
) {
  final line = proposal['line'];
  final original = proposal['original'];
  final fix = proposal['fix'];
  final error = proposal['error'];
  if (line is! int ||
      original is! String ||
      fix is! String ||
      error is! String) {
    return null;
  }
  if (fix == original ||
      fix.trim().isEmpty ||
      original.split('\n').length > 5 ||
      fix.split('\n').length > 8 ||
      fix.length > 2000 ||
      fix.contains('\u0000')) {
    return null;
  }
  final header = RegExp(
    r'^#show: (?:tylog|anthorum)\.note\.with\(',
    multiLine: true,
  );
  if (header.hasMatch(original) || header.hasMatch(fix)) {
    return null;
  }
  for (final token in [
    '#import',
    '#include',
    '#read(',
    '#eval(',
    '#plugin(',
    '#sys',
  ]) {
    if (fix.contains(token) && !original.contains(token)) return null;
  }
  final finding = PageFormatFinding(
    code: 'model-fix',
    line: line,
    original: original,
    fix: fix,
    message: 'Typst error: $error',
  );
  return applyPageFix(source, finding) == null ? null : finding;
}

/// The first error in `typst compile --diagnostic-format short` output.
/// Lines look like `notes/a.typ:12:5: error: unclosed delimiter` (the path may
/// be a Windows path with a drive colon). [line] is the 1-based line, [message]
/// the text after `error: `, trimmed. Warnings, `hint:` lines and anything else
/// are skipped; null when there is no error line.
({int line, String message})? firstTypstError(String diagnostics) {
  final pattern = RegExp(r'^(.*):(\d+):(\d+): error: (.*)$');
  for (final line in diagnostics.split('\n')) {
    final match = pattern.firstMatch(line);
    if (match != null) {
      return (line: int.parse(match[2]!), message: match[4]!.trim());
    }
  }
  return null;
}

class PageFormatFinding {
  const PageFormatFinding({
    required this.code,
    required this.line,
    required this.original,
    required this.fix,
    required this.message,
  });

  factory PageFormatFinding.fromJson(Map json) => PageFormatFinding(
    code: json['code'] as String,
    line: json['line'] as int,
    original: json['original'] as String,
    fix: json['fix'] as String?,
    message: json['message'] as String,
  );

  final String code;

  /// 1-based first line.
  final int line;

  /// The covered lines as they were when checked, joined by `\n`.
  final String original;

  /// Replacement for [original], or null when only a person can fix it.
  final String? fix;
  final String message;

  Map<String, Object?> toJson() => {
    'code': code,
    'line': line,
    'original': original,
    'fix': fix,
    'message': message,
  };
}

/// [source] with [finding] applied, or null when its lines changed since the
/// check (or it has no fix).
String? applyPageFix(String source, PageFormatFinding finding) {
  final fix = finding.fix;
  if (fix == null) return null;
  final lines = source.split('\n');
  final count = finding.original.split('\n').length;
  final start = finding.line - 1;
  if (start < 0 || start + count > lines.length) return null;
  if (lines.sublist(start, start + count).join('\n') != finding.original) {
    return null;
  }
  return [...lines.take(start), fix, ...lines.skip(start + count)].join('\n');
}

/// [source] with every still-valid fix in [findings] applied bottom-up, and
/// how many applied.
(String, int) applyPageFixes(String source, List<PageFormatFinding> findings) {
  var applied = 0;
  for (final finding in [
    ...findings,
  ]..sort((a, b) => b.line.compareTo(a.line))) {
    final fixed = applyPageFix(source, finding);
    if (fixed == null) continue;
    source = fixed;
    applied++;
  }
  return (source, applied);
}

const _messages = {
  'markdown-table': 'A Markdown table shows as | text; make it a table',
  'markdown-task': 'A Logseq or Markdown task shows as text; make it a task',
  'markdown-heading': 'A Markdown heading; Typst headings start with =',
  'star-bullet': 'A * bullet starts bold text in Typst; make it a - bullet',
  'plus-bullet': 'Imported + bullets show as a numbered list',
  'escaped-bullet': 'Escaped dash shows as text, not a bullet',
  'markdown-inline': 'Markdown link, bold, break or [[link]] shows as raw text',
  'glued-link': 'A link runs into the next item and breaks the page',
  'dangling-link': 'A link to a missing page; a page with that name exists',
};

/// Findings for [source]. [stem] seeds new task ids. [linkResolves] says
/// whether a link target exists; [suggestTarget] maps a name or dead target
/// to the one page it should point at, or null.
List<PageFormatFinding> pageFormatFindings(
  String source, {
  String stem = 'fix',
  bool Function(String target)? linkResolves,
  String? Function(String name)? suggestTarget,
}) {
  final raw = source.split('\n');
  final masked = _maskCode(source).split('\n');
  // Columns of the live links, by line; one shown in raw text or a comment is
  // an example.
  final links = <int, Set<int>>{};
  if (linkResolves != null) {
    var line = 0, lineStart = 0;
    for (final call in refNoteCalls(source)) {
      while (call.start > lineStart + raw[line].length) {
        lineStart += raw[line++].length + 1;
      }
      (links[line] ??= {}).add(call.start - lineStart);
    }
  }
  final imported = RegExp(
    r'import_format"?\s*:\s*"(?:logseq|markdown|obsidian)"',
  ).hasMatch(source);
  final findings = <PageFormatFinding>[];
  void add(String code, int start, int end, String? fix) => findings.add(
    PageFormatFinding(
      code: code,
      line: start + 1,
      original: raw.sublist(start, end).join('\n'),
      fix: fix,
      message: _messages[code]!,
    ),
  );

  final usedIds = <String>{};
  var i = 0;
  while (i < raw.length) {
    final m = masked[i];
    final table = _tableEnd(masked, i);
    if (table != null) {
      add('markdown-table', i, table, _tableFix(raw, masked, i, table));
      i = table;
      continue;
    }
    // The mask blanks escapes, so match the raw line; text left after the dash
    // in the masked line means it is not inside code.
    final escapedBullet = RegExp(r'^(\s*)\\- ').firstMatch(raw[i]);
    if (escapedBullet != null &&
        m.substring(escapedBullet.end).trim().isNotEmpty) {
      add(
        'escaped-bullet',
        i,
        i + 1,
        raw[i].replaceFirstMapped(
          RegExp(r'^(\s*)\\- '),
          (match) => '${match[1]}- ',
        ),
      );
      i++;
      continue;
    }
    if (imported && _plusBullet.hasMatch(m)) {
      var end = i + 1;
      while (end < raw.length && _plusBullet.hasMatch(masked[end])) {
        end++;
      }
      add(
        'plus-bullet',
        i,
        end,
        [
          for (var k = i; k < end; k++)
            raw[k].replaceFirstMapped(
              RegExp(r'^(\s*)\+'),
              (match) => '${match[1]}-',
            ),
        ].join('\n'),
      );
      i = end;
      continue;
    }
    final task = _task.firstMatch(m);
    if (task != null) {
      var id = '$stem-l${i + 1}';
      for (var n = 2; source.contains('"$id"') || !usedIds.add(id); n++) {
        id = '$stem-l${i + 1}-$n';
      }
      final status = switch (task[2] ?? task[3]) {
        'x' || 'X' || 'DONE' => 'done',
        'DOING' || 'NOW' => 'doing',
        'CANCELED' || 'CANCELLED' => 'cancelled',
        _ => 'todo',
      };
      final text = raw[i].substring(task.end - task[4]!.length).trim();
      add(
        'markdown-task',
        i,
        i + 1,
        '${task[1]}- #$helperName.task(id: ${typstString(id)}, '
            'text: ${typstString(text)}, status: "$status")',
      );
      i++;
      continue;
    }
    final heading = RegExp(r'^(#{1,6})\s+\S').firstMatch(m);
    if (heading != null) {
      add(
        'markdown-heading',
        i,
        i + 1,
        '${'=' * heading[1]!.length}${raw[i].substring(heading[1]!.length)}',
      );
      i++;
      continue;
    }
    if (_isStarBullet(m) &&
        !_insideStrong(masked, i, 0) &&
        !_strongEndsLater(masked, i)) {
      add(
        'star-bullet',
        i,
        i + 1,
        raw[i].replaceFirstMapped(
          RegExp(r'^(\s*)\*'),
          (match) => '${match[1]}-',
        ),
      );
      i++;
      continue;
    }
    final inline = _inlineFix(
      raw[i],
      m,
      (column) => _insideStrong(masked, i, column),
      (name) => _labelUsed(source, name),
      linkResolves,
      suggestTarget,
      links[i] ?? const {},
    );
    if (inline != null) add(inline.$1, i, i + 1, inline.$2);
    i++;
  }
  return findings;
}

/// Bold as Markdown writes it: exactly two stars, tight around the text, and
/// not inside a word, where Typst would show a single star as text.
final _markdownBold = RegExp(
  r'(?<![*\p{L}\p{N}])\*\*(?![\s*])([^*\n]+)(?<!\s)\*\*(?![*\p{L}\p{N}])',
  unicode: true,
);

/// An address as Typst reads it: stars and underscores belong to it.
final _url = RegExp(r"https?://[0-9A-Za-z!#$%&*+,\-./:;=?@_~'()\[\]]*");

bool _isStarBullet(String line) =>
    RegExp(r'^\s*\*\s+\S').hasMatch(line) && '*'.allMatches(line).length.isOdd;

/// Whether [column] of line [line] is inside `*bold*` that opened earlier in
/// the same paragraph. Lines that are themselves * bullets don't count.
bool _insideStrong(List<String> masked, int line, int column) {
  var start = line;
  while (start > 0 && masked[start - 1].trim().isNotEmpty) {
    start--;
  }
  final before = [
    for (var k = start; k < line; k++)
      if (!_isStarBullet(masked[k]) || _strongEndsLater(masked, k)) masked[k],
    masked[line].substring(0, column),
  ].join('\n');
  return RegExp(r'(?<!\*)\*(?!\*)').allMatches(before).length.isOdd;
}

/// Whether the star that starts [line] is closed on a later line of the same
/// paragraph: bold text over several lines, not a bullet.
bool _strongEndsLater(List<String> masked, int line) {
  var stars = 0;
  for (var k = line + 1; k < masked.length; k++) {
    if (masked[k].trim().isEmpty || _isStarBullet(masked[k])) break;
    stars += '*'.allMatches(masked[k]).length;
  }
  return stars.isOdd;
}

bool _labelUsed(String source, String name) =>
    RegExp('@$name(?![\\w:-])|[(,]\\s*<$name>').hasMatch(source);

final _plusBullet = RegExp(r'^\s*\+\s+\S');
final _task = RegExp(
  r'^(\s*)[-*+]\s+(?:\[([ xX])\]|(TODO|DOING|NOW|LATER|DONE|CANCELED|CANCELLED|WAITING))\s+(\S.*)$',
);
final _tableRow = RegExp(r'^(\s*(?:[-+*]\s+)?)\|.*\|\s*$');

/// End (exclusive) of a pipe table starting at [start], or null. Blank lines
/// between rows belong to the table, as pasted from web pages.
int? _tableEnd(List<String> masked, int start) {
  if (!_tableRow.hasMatch(masked[start])) return null;
  var rows = 1;
  var end = start + 1;
  while (end < masked.length) {
    if (masked[end].trim().isEmpty &&
        end + 1 < masked.length &&
        _tableRow.hasMatch(masked[end + 1]) &&
        !_listMarker(masked[end + 1])) {
      end += 2;
    } else if (_tableRow.hasMatch(masked[end]) && !_listMarker(masked[end])) {
      end++;
    } else {
      break;
    }
    rows++;
  }
  if (rows < 2) return null;
  // A table needs the same pipe shape on its first two rows.
  final rowLines = [
    for (var k = start; k < end; k++)
      if (masked[k].trim().isNotEmpty) masked[k],
  ];
  return _cellRanges(rowLines[0]).length > 1 ? end : null;
}

bool _listMarker(String line) => RegExp(r'^\s*[-+*]\s+\|').hasMatch(line);

/// Character ranges of the cells of a masked table row.
List<(int, int)> _cellRanges(String masked) {
  final first = masked.indexOf('|');
  final last = masked.lastIndexOf('|');
  final pipes = [
    for (var k = first; k <= last; k++)
      if (masked[k] == '|') k,
  ];
  return [
    for (var k = 0; k + 1 < pipes.length; k++) (pipes[k] + 1, pipes[k + 1]),
  ];
}

String _tableFix(List<String> raw, List<String> masked, int start, int end) {
  final rows = <List<String>>[];
  for (var k = start; k < end; k++) {
    if (masked[k].trim().isEmpty) continue;
    rows.add([
      for (final (from, to) in _cellRanges(masked[k]))
        raw[k].substring(from, to).trim(),
    ]);
  }
  final rule =
      rows.length > 1 &&
      rows[1].every((cell) => RegExp(r'^:?-+:?$').hasMatch(cell));
  final body = [rows.first, ...rows.skip(rule ? 2 : 1)];
  final columns = body.fold(0, (n, row) => row.length > n ? row.length : n);
  final prefix = _tableRow.firstMatch(masked[start])![1]!;
  final pad = ' ' * prefix.length;
  String row(List<String> cells, bool bold) => [
    for (var c = 0; c < columns; c++)
      switch (c < cells.length ? cells[c] : '') {
        '' => '[]',
        final cell when bold => '[*$cell*]',
        final cell => '[$cell]',
      },
  ].join(', ');
  return [
    '$prefix#table(',
    '$pad  columns: $columns,',
    '$pad  ${row(body.first, rule)},',
    for (final cells in body.skip(1)) '$pad  ${row(cells, false)},',
    '$pad)',
  ].join('\n');
}

/// One line's inline edits as (code, fixed line), or null.
(String, String)? _inlineFix(
  String raw,
  String masked,
  bool Function(int column) insideStrong,
  bool Function(String name) labelUsed,
  bool Function(String)? linkResolves,
  String? Function(String)? suggestTarget,
  Set<int> links,
) {
  final edits = <(int, int, String, String)>[];
  void edit(int start, int end, String text, String code) {
    if (edits.any((e) => start < e.$2 && e.$1 < end)) return;
    edits.add((start, end, text, code));
  }

  final urls = [
    for (final match in _url.allMatches(masked)) (match.start, match.end),
  ];
  bool inUrl(int column) =>
      urls.any((url) => url.$1 <= column && column < url.$2);

  for (final match in RegExp(
    r'(?<!!)\[([^\[\]\n]+)\]\((https?://[^()\s]+)\)',
  ).allMatches(masked)) {
    // `#text(red)[a](https://...)`: the brackets belong to the call.
    if (match.start > 0 &&
        (masked[match.start - 1] == ']' ||
            masked[match.start - 1] == ' ' && raw[match.start - 1] != ' ')) {
      continue;
    }
    // Group positions follow from the pattern: `[` text `](` url `)`.
    final textStart = match.start + 1;
    final textEnd = textStart + match[1]!.length;
    final text = raw.substring(textStart, textEnd);
    final url = raw.substring(textEnd + 2, match.end - 1);
    edit(
      match.start,
      match.end,
      '#link(${typstString(url)})[$text]',
      'markdown-inline',
    );
  }
  // Hidden code, math, escapes and calls are text here, only not stars: bold
  // may start or end with them.
  final solid = [
    for (var k = 0; k < masked.length; k++)
      masked[k] == ' ' && raw[k].trim().isNotEmpty ? '\u0001' : masked[k],
  ].join();
  for (final match in _markdownBold.allMatches(solid)) {
    // A star that Typst reads as part of an address, or that would end the
    // bold text around it, is not Markdown to repair.
    if (inUrl(match.start) ||
        inUrl(match.end - 2) ||
        insideStrong(match.start)) {
      continue;
    }
    edit(
      match.start,
      match.end,
      '*${raw.substring(match.start + 2, match.end - 2)}*',
      'markdown-inline',
    );
  }
  for (final match in RegExp(
    r'<br\s*/?>',
    caseSensitive: false,
  ).allMatches(masked)) {
    // `<br>` is also how Typst writes a label named br.
    final name = RegExp(r'^<(\w+)>$').firstMatch(match[0]!)?[1];
    if (name != null && labelUsed(name)) continue;
    edit(match.start, match.end, r'\ ', 'markdown-inline');
  }
  if (suggestTarget != null) {
    for (final match in RegExp(r'\[\[([^\[\]\n]+)\]\]').allMatches(masked)) {
      final name = raw.substring(match.start + 2, match.end - 2);
      final id = suggestTarget(name);
      if (id == null) continue;
      edit(
        match.start,
        match.end,
        '#$helperName.ref-note(${typstString(id)})[$name]',
        'markdown-inline',
      );
    }
  }
  for (final match in RegExp(
    r'https?://[^\s#]+(?=#[A-Za-z_][\w.\-]*\()',
  ).allMatches(raw)) {
    if (masked[match.start] == ' ') continue;
    edit(match.end, match.end, ' ', 'glued-link');
  }
  if (linkResolves != null && suggestTarget != null) {
    for (final match in RegExp(
      r'#(?:tylog|anthorum)\.ref-note\(\s*"((?:\\.|[^"\\])*)"',
    ).allMatches(raw)) {
      if (!links.contains(match.start)) continue;
      final target = unescapeTypstString(match[1]!);
      if (linkResolves(target)) continue;
      final id = suggestTarget(target);
      if (id == null || id == target) continue;
      // The quoted target ends one character before the match does.
      final quoteEnd = match.end;
      final quoteStart = quoteEnd - match[1]!.length - 2;
      edit(quoteStart, quoteEnd, typstString(id), 'dangling');
    }
  }
  if (edits.isEmpty) return null;
  edits.sort((a, b) => b.$1.compareTo(a.$1));
  var fixed = raw;
  for (final (start, end, text, _) in edits) {
    fixed = fixed.replaceRange(start, end, text);
  }
  final codes = edits.map((e) => e.$4).toSet();
  final code = codes.length > 1
      ? 'markdown-inline'
      : switch (codes.single) {
          'dangling' => 'dangling-link',
          final single => single,
        };
  return (code, fixed);
}

/// [source] with code (`#call(...)`, `#let ...` statements), strings inside
/// code, raw text, math, comments and escapes replaced by spaces; newlines are
/// kept so lines still line up with the source.
String _maskCode(String source) {
  final out = StringBuffer();
  final n = source.length;
  void mask(int from, int to) {
    for (var k = from; k < to && k < n; k++) {
      out.write(source[k] == '\n' ? '\n' : ' ');
    }
  }

  final ident = RegExp(r'[A-Za-z_]');
  final identPart = RegExp(r'[\w.\-]');
  final call = RegExp(r'#[A-Za-z_][\w.\-]*\(');
  var i = 0;
  while (i < n) {
    final c = source[i];
    final skipped = _skipEnd(source, i);
    if (skipped != null) {
      mask(i, skipped);
      i = skipped;
    } else if (c == r'\' && i + 1 < n) {
      mask(i, i + 2);
      i += 2;
    } else if (_url.matchAsPrefix(source, i) case final url?) {
      // `//` and `/*` in an address are no comment; a call glued to it is code.
      final glued = source.substring(i, url.end + 1 < n ? url.end + 1 : n);
      final end = i + (call.firstMatch(glued)?.start ?? url.end - i);
      out.write(source.substring(i, end));
      i = end;
    } else if (c == r'$' && _mathEnd(source, i) != null) {
      final end = _mathEnd(source, i)!;
      mask(i, end);
      i = end;
    } else if (c == '#' && i + 1 < n && '({'.contains(source[i + 1])) {
      final end = _codeEnd(source, i + 1, stopAtNewline: false);
      mask(i, end);
      i = end;
    } else if (c == '#' && i + 1 < n && ident.hasMatch(source[i + 1])) {
      var j = i + 1;
      while (j < n && identPart.hasMatch(source[j])) {
        j++;
      }
      final name = source.substring(i + 1, j).split('.').first;
      if (j < n && source[j] == '(') {
        j = _codeEnd(source, j, stopAtNewline: false);
      } else if (const {
        'show',
        'let',
        'set',
        'import',
        'include',
        'if',
        'for',
        'while',
      }.contains(name)) {
        j = _codeEnd(source, j, stopAtNewline: true);
      }
      mask(i, j);
      i = j;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

/// End of the raw text or comment that starts at [i], or null.
int? _skipEnd(String source, int i) =>
    source[i] == '`' ? typstRawEnd(source, i) : typstCommentEnd(source, i);

/// End of the `$math$` that starts at [start], or null when nothing closes it.
int? _mathEnd(String source, int start) {
  for (var k = start + 1; k < source.length; k++) {
    final c = source[k];
    if (c == r'\') {
      k++;
    } else if (c == '"') {
      final close = RegExp(r'"(?:\\.|[^"\\])*"').matchAsPrefix(source, k);
      if (close == null) return null;
      k = close.end - 1;
    } else if (c == r'$') {
      return k + 1;
    }
  }
  return null;
}

/// End of code starting at [start]: the group that opens there, or (with
/// [stopAtNewline]) the rest of the line plus any group it opens.
int _codeEnd(String source, int start, {required bool stopAtNewline}) {
  var depth = 0;
  var inString = false;
  for (var k = start; k < source.length; k++) {
    final c = source[k];
    if (inString) {
      if (c == r'\') {
        k++;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (_skipEnd(source, k) case final end?) {
      k = end - 1;
    } else if (c == '"') {
      inString = true;
    } else if (c == '(' || c == '{') {
      depth++;
    } else if (c == ')' || c == '}') {
      depth--;
      if (!stopAtNewline && depth == 0) return k + 1;
    } else if (c == '\n' && stopAtNewline && depth <= 0) {
      return k;
    }
  }
  return source.length;
}
