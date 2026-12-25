// Call sites of Python and Rust read from the text alone, and the masker that
// blanks comments and strings (used by dead_code.dart too). Dart has its own
// reader in repo_map.dart.

/// The masker for languages other than Dart. Interpolation stays code. Shell
/// keeps its strings: `"$(f)"` calls f. A Python docstring is a comment.
String maskCode(String lang, String text, StringSink strings) {
  final out = text.codeUnits.toList();
  final n = text.length;
  final hash = const {
    'python',
    'shell',
    'ruby',
    'php',
    'powershell',
    'gdscript',
  }.contains(lang);
  final slashes = !const {
    'python',
    'shell',
    'ruby',
    'powershell',
    'gdscript',
    'lua',
  }.contains(lang);
  var i = 0;
  void blank(int to) {
    for (; i < to && i < n; i++) {
      if (out[i] != 0x0A) out[i] = 0x20;
    }
  }

  void skipTo(String end, {bool keepEnd = false}) {
    final at = text.indexOf(end, i);
    blank(at < 0 ? n : at + (keepEnd ? 0 : end.length));
  }

  final rawString = RegExp(r'(?<!\w)b?r(#*)"');

  // The first thing in a file or after a `:` that ends a line.
  bool docstring() {
    var j = i - 1, newline = false;
    while (j >= 0 && (out[j] == 0x20 || out[j] == 0x09 || out[j] == 0x0A)) {
      if (out[j--] == 0x0A) newline = true;
    }
    return j < 0 || (newline && out[j] == 0x3A);
  }

  late void Function(String? close) code;
  void string(String quote) {
    final formatted =
        lang == 'python' &&
        RegExp(
          r'(?<!\w)([rR]?[fF]|[fF][rR])$',
        ).hasMatch(text.substring(i < 3 ? 0 : i - 3, i));
    final (open, close) = switch (lang) {
      'javascript' || 'typescript' when quote == '`' => (r'${', '}'),
      'kotlin' => (r'${', '}'),
      'ruby' when quote != "'" => ('#{', '}'),
      'swift' => (r'\(', ')'),
      _ when formatted => ('{', '}'),
      _ => (null, null),
    };
    final multiline = quote.length == 3 || quote == '`';
    blank(i + quote.length);
    while (i < n) {
      if (text.startsWith(quote, i)) {
        blank(i + quote.length);
        break;
      }
      if (!multiline && text[i] == '\n') break;
      if (open != null && text.startsWith(open, i)) {
        blank(i + open.length);
        strings.write(' ');
        code(close);
      } else if (text[i] == r'\') {
        strings.write(' ');
        blank(i + 2);
      } else {
        strings.write(text[i]);
        blank(i + 1);
      }
    }
    strings.write('\n');
  }

  code = (String? close) {
    var depth = 0;
    final open = close == ')' ? '(' : '{';
    while (i < n) {
      final c = text[i];
      if (slashes && text.startsWith('//', i)) {
        skipTo('\n', keepEnd: true);
      } else if (slashes && text.startsWith('/*', i)) {
        skipTo('*/');
      } else if (lang == 'lua' && text.startsWith('--', i)) {
        final block = text.startsWith('--[[', i);
        skipTo(block ? ']]' : '\n', keepEnd: !block);
      } else if (hash &&
          c == '#' &&
          (lang != 'shell' || i == 0 || ' \t\n;'.contains(text[i - 1]))) {
        skipTo('\n', keepEnd: true);
      } else if (lang == 'rust' &&
          (c == 'r' || c == 'b') &&
          rawString.matchAsPrefix(text, i) != null) {
        final raw = rawString.matchAsPrefix(text, i)!;
        final from = raw.end, end = '"${raw[1]}';
        final at = text.indexOf(end, from);
        strings.writeln(text.substring(from, at < 0 ? n : at));
        blank(at < 0 ? n : at + end.length);
      } else if (lang != 'shell' && (c == '"' || c == "'" || c == '`')) {
        // A Rust `'a` is a lifetime, not the start of a string.
        if (lang == 'rust' &&
            c == "'" &&
            !(i + 2 < n && (text[i + 1] == r'\' || text[i + 2] == "'"))) {
          i++;
          continue;
        }
        final triple = text.startsWith(c * 3, i);
        if (triple && lang == 'python' && docstring()) {
          blank(i + 3);
          skipTo(c * 3);
          continue;
        }
        string(triple ? c * 3 : c);
      } else {
        if (close != null) {
          if (c == open) depth++;
          if (c == close) {
            if (depth == 0) {
              blank(i + 1);
              return;
            }
            depth--;
          }
        }
        i++;
      }
    }
  };
  code(null);
  return String.fromCharCodes(out);
}

/// A call from the declaration [from] (empty: the file's top level) to [name].
typedef CallSite = ({String from, String name, int line, List<String> path});

final _call = RegExp(r'(?<!\w)([A-Za-z_]\w*)(!?)\s*\(');
final _pathBefore = RegExp(r'(?<!\w)(?:[A-Za-z_]\w*\s*(?:\.|::)\s*)+$');
final _declares = RegExp(r'(?<!\w)(?:def|class|fn|struct|enum)$');
final _separator = RegExp(r'\s*(?:\.|::)\s*');
final _turbofish = RegExp(r'::<[^<>()]*(?:<[^<>()]*>[^<>()]*)*>(?=\s*\()');
final _pyImported = RegExp(
  r'^[ \t]*(from[ \t]+[\w.]+[ \t]+)?import[ \t]*(\([^)]*\)|[^\n]*)',
  multiLine: true,
);

/// The names a Python source brings in, as written there, to their own names.
Map<String, String> _pythonImports(String code) {
  final out = <String, String>{};
  for (final m in _pyImported.allMatches(code)) {
    for (final part in m[2]!.replaceAll(RegExp(r'[()\\]'), ' ').split(',')) {
      final words = part.trim().split(RegExp(r'\s+'));
      if (words.first.isEmpty) continue;
      final renamed = words.length == 3 && words[1] == 'as';
      out[renamed ? words[2] : words.first] = words.first;
    }
  }
  return out;
}

/// Calls in the Python or Rust source [text] to names in [names], one per
/// (from, name) at its first line. [starts] gives the declaration that begins
/// at a line (from 1).
///
/// `self.f(` is a call to the method `Class.f`, `module.f(` to `f` when the
/// file imports `module`. A method of any other object is left out: its type is
/// not known. In Rust `Type::new(` is a call to `Type`, as in Dart.
List<CallSite> codeCallSites(
  String lang,
  String text,
  Map<int, String> starts, {
  required Set<String> names,
}) {
  final python = lang == 'python';
  final code = maskCode(lang, text, StringBuffer());
  final imported = python ? _pythonImports(code) : const <String, String>{};
  final out = <CallSite>[], seen = <String>{};
  var from = '', inImport = false;
  final lines = code.split('\n');
  final top = RegExp(r'^[A-Za-z_@#]'), import = RegExp(r'^\s*(from|import)\s');
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    final start = starts[i + 1];
    if (start != null) {
      from = start;
    } else if (top.hasMatch(line)) {
      from = '';
    }
    if (!python) line = line.replaceAll(_turbofish, '');
    if (python && import.hasMatch(line)) {
      inImport = line.contains('(') && !line.contains(')');
      continue;
    }
    if (inImport) {
      inImport = !line.contains(')');
      continue;
    }
    for (final m in _call.allMatches(line)) {
      // A path longer than this is not a plain call.
      final window = line.substring(m.start < 160 ? 0 : m.start - 160, m.start);
      final written = _pathBefore.firstMatch(window)?[0] ?? '';
      final before = window
          .substring(0, window.length - written.length)
          .trimRight();
      if (before.endsWith('.') ||
          before.endsWith('::') ||
          _declares.hasMatch(before)) {
        continue;
      }
      final path = written
          .split(_separator)
          .where((p) => p.isNotEmpty)
          .toList();
      final last = m[1]!;
      String? name;
      var module = const <String>[]; // Rust: the path before the name
      if (python) {
        if (path.isEmpty) {
          name = imported[last] ?? last;
        } else if (path.length == 1 && {'self', 'cls'}.contains(path.first)) {
          if (from.isNotEmpty) name = '${from.split('.').first}.$last';
        } else {
          final owner = imported[path.last] ?? path.last;
          name = names.contains('$owner.$last')
              ? '$owner.$last'
              : imported.containsKey(path.join('.'))
              ? last
              : null;
        }
      } else if (written.contains('.')) {
        continue; // a method of an object
      } else if (m[2] == '!') {
        name = '$last!';
      } else {
        // `Type::new(`, against `module::f(`.
        final type = path.isNotEmpty && RegExp('^[A-Z]').hasMatch(path.last);
        name = type ? path.last : last;
        module = type ? path.sublist(0, path.length - 1) : path;
      }
      if (name == null || !names.contains(name)) continue;
      if (seen.add('$from\u0000$name\u0000${module.join('::')}')) {
        out.add((from: from, name: name, line: i + 1, path: module));
      }
    }
  }
  return out;
}
