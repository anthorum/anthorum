// Members of Dart types that no code names or only tests do, fields that are
// only written, and parameters their function never reads (FAST.51, FAST.58).
// It counts words: a name that something else shares counts as used, so what is
// listed is rarely wrong and never complete.

import 'dart_members.dart';
import 'repo_file.dart';

/// `unused` or `testOnly`, where, and what makes it less than sure.
typedef DeadMember = ({
  String status,
  String path,
  RepoDef def,
  int lines,
  String name,
  List<String> why,
});

final _word = RegExp(r'[A-Za-z_$][\w$]*');

class _Counts {
  /// Uses of a name on any object, and of `Type.name`.
  final plain = <String>{}, typed = <String>{};

  /// Names that are given a value (`x = 1`).
  final written = <String>{};
}

/// [code] is the source of each Dart file of [files] without comments and
/// strings; [isTest] and [skip] (generated files) take a path. [dead] are the
/// ids `path#Type` already reported as a whole.
List<DeadMember> deadDartMembers(
  List<RepoFile> files,
  Map<String, String> code, {
  required bool Function(String path) isTest,
  required bool Function(String path) skip,
  required Set<String> dead,
}) {
  final library = {
    for (final f in files)
      for (final part in f.parts) part: f.path,
  };
  // A `_name` lives in its own library.
  String key(String path, String name) =>
      name.startsWith('_') ? '${library[path] ?? path} $name' : name;
  final product = _Counts(), tests = _Counts();
  final members = <String, List<DartMember>>{};
  // Names written without a call: such a function is handed on, and whoever
  // takes it decides on its parameters.
  final handed = <String>{}, overridden = <String>{};
  for (final f in files) {
    final text = code[f.path];
    if (text == null) continue;
    final counts = isTest(f.path) ? tests : product;
    final own = members[f.path] = dartMembers(text, f.defs);
    final starts = _lineStarts(text);
    // Where the declarations write their own names.
    final declared = {
      for (final d in [
        ...f.defs.where((d) => d.kind != 'heading'),
        for (final m in own) m.def,
      ])
        ?_nameAt(text, starts, d),
    };
    for (final m in own) {
      if (m.isOverride) overridden.add(m.def.name.split('.').last);
    }
    for (final m in _word.allMatches(text)) {
      if (declared.contains(m.start)) continue;
      final name = m[0]!;
      final before = m.start == 0 ? '' : text[m.start - 1];
      final after = m.end < text.length ? text[m.end] : '';
      if (after != '(' && after != '<' && after != ':') handed.add(name);
      if (before == '.') {
        var start = m.start - 1;
        while (start > 0 && _isWord(text.codeUnitAt(start - 1))) {
          start--;
        }
        final left = text.substring(start, m.start - 1);
        // `this.name` among parameters sets the field, it does not read it.
        if ((left == 'this' || left == 'super') &&
            (after == ',' || after == ')' || after == '}' || after == ' ') &&
            _inFormals.hasMatch(
              text.substring(start < 40 ? 0 : start - 40, start),
            )) {
          continue;
        }
        // `Type.name`, and `.name` where the type is left out.
        counts.typed.add('$left.$name');
      } else if (after == ':' && !_isPattern(text, m.start, m.end)) {
        continue; // a named argument
      }
      (_assigned.matchAsPrefix(text, m.end) != null
              ? counts.written
              : counts.plain)
          .add(key(f.path, name));
    }
  }

  final defs = {for (final f in files) f.path: f.defs};
  final out = <DeadMember>[];
  members.forEach((path, own) {
    if (isTest(path) || skip(path)) return;
    for (final m in own) {
      final [type, name] = m.def.name.split('.');
      if (m.isOverride || name == '_' || dead.contains('$path#$type')) continue;
      bool used(_Counts counts) {
        if (m.def.kind != 'constructor' && !m.isStatic) {
          final k = key(path, name);
          return counts.plain.contains(k) ||
              m.def.kind == 'setter' && counts.written.contains(k);
        }
        return const [
          '',
          'this',
        ].followedBy([type]).any((t) => counts.typed.contains('$t.$name'));
      }

      // A static member is written bare inside its own type.
      bool bare() =>
          m.isStatic &&
          m.def.kind != 'constructor' &&
          _bareUses(code[path]!, name) > 1;
      if (commonMembers.contains(name) && !m.isStatic) continue;
      if (used(product) || bare()) continue;
      out.add((
        status: used(tests) ? 'testOnly' : 'unused',
        path: path,
        def: m.def,
        lines: m.lines,
        name: name,
        why: [if (_forTests.hasMatch(name) || m.forTests) 'made for tests'],
      ));
    }
    final text = code[path]!;
    final starts = _lineStarts(text);
    for (final d in [
      for (final d in defs[path]!)
        if (d.kind == 'function' && !dead.contains('$path#${d.name}')) d,
      for (final m in own)
        if (m.def.kind == 'method' && !m.isOverride) m.def,
    ]) {
      final name = d.name.split('.').last;
      if (handed.contains(name) || overridden.contains(name)) continue;
      for (final parameter in _unreadParameters(text, d, starts)) {
        out.add((
          status: 'unused',
          path: path,
          def: RepoDef('parameter', '${d.name}($parameter)', d.line),
          lines: 1,
          name: parameter,
          why: const [],
        ));
      }
    }
  });
  return out;
}

/// The parameters of the function or method [def] that its body never names;
/// none when it has no body, or an empty one. [code] is masked.
List<String> _unreadParameters(String code, RepoDef def, List<int> starts) {
  final at = _nameAt(code, starts, def);
  if (at == null) return const [];
  final open = code.indexOf('(', at);
  if (open < 0) return const [];
  final close = _closing(code, open);
  final body = _bodyStart.matchAsPrefix(code, close);
  if (body == null) return const [];
  final String inside;
  if (body[1] == '{') {
    inside = code.substring(body.end, _closing(code, body.end - 1) - 1);
  } else {
    var end = body.end, depth = 0;
    while (end < code.length && (depth > 0 || code[end] != ';')) {
      if ('([{'.contains(code[end])) depth++;
      if (')]}'.contains(code[end])) depth--;
      end++;
    }
    inside = code.substring(body.end, end);
  }
  if (inside.trim().isEmpty) return const [];
  final read = {for (final m in _word.allMatches(inside)) m[0]};
  return [
    for (final name in _parameters(code.substring(open + 1, close - 1)))
      if (!name.startsWith('_') && !read.contains(name)) name,
  ];
}

final _bodyStart = RegExp(r'\s*(?:async\*?|sync\*)?\s*(\{|=>)');

/// Just past the bracket that closes the one at [open].
int _closing(String code, int open) {
  var depth = 0;
  for (var i = open; i < code.length; i++) {
    if ('([{'.contains(code[i])) depth++;
    if (')]}'.contains(code[i]) && --depth == 0) return i + 1;
  }
  return code.length;
}

/// The names in a parameter list.
Iterable<String> _parameters(String list) sync* {
  var depth = 0, start = 0;
  final parts = <String>[];
  for (var i = 0; i < list.length; i++) {
    final c = list[i];
    // The braces of named parameters are no level of their own.
    final outer = depth == 0 && (c == '{' || c == '[');
    if (outer ||
        (depth == 0 && (c == '}' || c == ']')) ||
        c == ',' && depth == 0) {
      parts.add(list.substring(start, i));
      start = i + 1;
    } else if ('([{<'.contains(c)) {
      depth++;
    } else if (')]}'.contains(c) || c == '>' && list[i - 1] != '=') {
      depth--;
    }
  }
  parts.add(list.substring(start));
  for (final part in parts) {
    var text = part.split('=').first.trim();
    // `void done(int x)` is a parameter called `done`.
    if (text.endsWith(')') && !text.contains('Function(')) {
      text = text.substring(0, text.indexOf('('));
    }
    final words = _word.allMatches(text).toList();
    if (words.length < 2 || words.last.end != text.length) continue;
    yield words.last[0]!;
  }
}

final _forTests = RegExp(r'For(?:Test|Testing|Tests)$');
final _assigned = RegExp(r'\s*=(?![=>])');

/// Whether `name:` at [start] reads the member: in a pattern, or `a ? b : c`.
bool _isPattern(String text, int start, int end) {
  if (RegExp(r':\s*(?:final|var)\s').matchAsPrefix(text, end) != null) {
    return true;
  }
  final line = text.substring(
    start == 0 ? 0 : text.lastIndexOf('\n', start - 1) + 1,
    start,
  );
  return RegExp(r'\bcase\s|\?\s*$|^\s*\w+\(').hasMatch(line) &&
      !RegExp(r'^\s*(?:return|await)\b').hasMatch(line);
}

List<int> _lineStarts(String text) => [
  0,
  for (final m in '\n'.allMatches(text)) m.end,
];

/// Where [def] writes its own name.
int? _nameAt(String text, List<int> starts, RepoDef def) {
  if (def.line < 1 || def.line > starts.length) return null;
  final name = def.name.split('.').last;
  final from = starts[def.line - 1];
  // On its line, or below a long return type.
  final to = def.line + 5 < starts.length ? starts[def.line + 5] : text.length;
  final m = RegExp(
    '(?<![\\w\$])${RegExp.escape(name)}(?![\\w\$])',
  ).firstMatch(text.substring(from, to));
  return m == null ? null : from + m.start;
}

final _inFormals = RegExp(r'(?:[({,]|required|\n)\s*$');

int _bareUses(String text, String name) => RegExp(
  '(?<![\\w\$.])${RegExp.escape(name)}(?![\\w\$])',
).allMatches(text).length;

bool _isWord(int c) =>
    c >= 0x30 && c <= 0x39 ||
    c >= 0x41 && c <= 0x5A ||
    c >= 0x61 && c <= 0x7A ||
    c == 0x5F ||
    c == 0x24;
