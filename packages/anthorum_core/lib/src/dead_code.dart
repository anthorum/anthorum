// Dead code (RC.89): declarations and files of one repository that nothing
// reaches from its entry points, or that only tests reach. Reachability like
// Go's `deadcode`, confidence like vulture. It matches names, not types, so an
// unsure name counts as used.

import 'dart:convert';

import 'repo_map.dart';

/// A declaration that is `unused` or `testOnly`.
class DeadDecl {
  const DeadDecl(
    this.status,
    this.path,
    this.line,
    this.kind,
    this.name,
    this.lines,
    this.why,
  );
  final String status, path, kind, name;
  final int line, lines;

  /// Reasons it may still be needed.
  final List<String> why;
  bool get sure => why.isEmpty;

  Map<String, Object> toJson() => {
    'status': status,
    'path': path,
    'line': line,
    'kind': kind,
    'name': name,
    'lines': lines,
    'sure': sure,
    'why': why,
  };
}

/// A code file that nothing imports (`unused`) or only tests do (`testOnly`).
class DeadFile {
  const DeadFile(this.status, this.path, this.lines, this.why);
  final String status, path;
  final int lines;
  final List<String> why;
  bool get sure => why.isEmpty;

  Map<String, Object> toJson() => {
    'status': status,
    'path': path,
    'lines': lines,
    'sure': sure,
    'why': why,
  };
}

/// Both lists are sure ones first, then largest first.
class DeadCodeReport {
  const DeadCodeReport(this.declarations, this.files);
  final List<DeadDecl> declarations;
  final List<DeadFile> files;

  /// Only what is at or below [path].
  DeadCodeReport under(String path) {
    final clean = _cleanPath(path);
    bool inside(String p) =>
        clean.isEmpty || p == clean || p.startsWith('$clean/');
    return DeadCodeReport(
      [
        for (final d in declarations)
          if (inside(d.path)) d,
      ],
      [
        for (final f in files)
          if (inside(f.path)) f,
      ],
    );
  }

  /// [limit] caps each list; the counts stay exact.
  Map<String, Object> toJson({int? limit}) => {
    'declarationCount': declarations.length,
    'fileCount': files.length,
    'declarations': [
      for (final d in declarations.take(limit ?? declarations.length))
        d.toJson(),
    ],
    'files': [for (final f in files.take(limit ?? files.length)) f.toJson()],
  };

  /// At most [lines] lines; files get up to a quarter of them when both lists
  /// are long.
  String toText({int lines = 60}) {
    String tail(List<String> why) =>
        why.isEmpty ? '' : ' (unsure: ${why.join('; ')})';
    final decls = [
      for (final d in declarations)
        '${d.status} ${d.path}:${d.line} ${d.kind} ${d.name}, '
            '${d.lines} lines${tail(d.why)}',
    ];
    final dead = [
      for (final f in files)
        '${f.status} file ${f.path}, ${f.lines} lines${tail(f.why)}',
    ];
    final out = [
      '${declarations.length} declarations, ${files.length} files: '
          'unused or used only by tests',
    ];
    final room = lines - 1;
    if (decls.length + dead.length <= room) {
      out.addAll([...decls, ...dead]);
    } else if (room > 0) {
      // One line is kept for what was left out.
      final left = room - 1;
      final quarter = dead.length < left ~/ 4 ? dead.length : left ~/ 4;
      final first = decls.take(left - quarter).toList();
      final then = dead.take(left - first.length).toList();
      out.addAll([
        ...first,
        ...then,
        '… ${decls.length + dead.length - first.length - then.length} more',
      ]);
    }
    return out.join('\n');
  }
}

/// A declaration, or what a file holds outside its declarations.
class _Unit {
  _Unit(this.file, this.def);
  final _File file;
  final RepoDef? def;
  final words = <String>{};
  int lines = 0;
  bool productRoot = false, testRoot = false, annotated = false;
}

class _File {
  _File(this.map, this.lang, this.test);
  final RepoFile map;
  final String lang;
  final bool test;
  bool entry = false;
}

const _family = {'typescript': 'javascript', 'cpp': 'c', 'kotlin': 'java'};

/// Languages whose imports the repo map resolves to files.
const _resolved = {
  'dart',
  'python',
  'rust',
  'javascript',
  'typescript',
  'go',
  'c',
  'cpp',
  'java',
  'kotlin',
  'gdscript',
};

/// Files other than code that can name a declaration.
final _namingFile = RegExp(
  r'\.(yaml|yml|xml|plist|json|md|html|toml|arb|gradle)$',
  caseSensitive: false,
);

/// The repo map keeps this many declarations of a file.
const _mapDefCap = 200;

String _cleanPath(String path) {
  var p = path.replaceAll(r'\', '/');
  while (p.startsWith('./')) {
    p = p.substring(2);
  }
  while (p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p == '.' ? '' : p;
}

bool _isTest(String path) {
  final parts = path.split('/');
  final name = parts.removeLast();
  return parts.any(
        const {'test', 'tests', 'integration_test', 'test_driver'}.contains,
      ) ||
      RegExp(r'_test\.[^.]+$|^test_.*\.').hasMatch(name);
}

bool _isEntry(String path, String text) {
  final parts = path.split('/');
  final name = parts.removeLast();
  // `lib/src/tool/x.dart` is library code, not a tool.
  final top = parts.takeWhile((p) => p != 'lib' && p != 'src');
  return path == 'lib/main.dart' ||
      path.endsWith('/lib/main.dart') ||
      top.any(const {'bin', 'tool', 'scripts', 'web'}.contains) ||
      name.endsWith('.sh') ||
      text.startsWith('#!') ||
      (name.endsWith('.py') &&
          (name == '__main__.py' ||
              RegExp(
                r'''^if\s+__name__\s*==\s*['"]__main__['"]''',
                multiLine: true,
              ).hasMatch(text)));
}

final _dartDirective = RegExp(
  r'''^(?:import|export|part)\s+(?:of\s+)?[^;]*;''',
  multiLine: true,
);
final _pyDirective = RegExp(
  r'^[ \t]*(?:from[ \t]+[\w.]+[ \t]+import[ \t]*(?:\([^)]*\)|[^\n]*)|import[ \t][^\n]*)',
  multiLine: true,
);
final _jsDirective = RegExp(
  r'''^[ \t]*(?:import\b[^'"();=]*?|export\s*(?:\*|\{[^}]*\})\s*from\s*)['"][^'"\n]*['"]''',
  multiLine: true,
);
final _renamed = RegExp(r'([A-Za-z_$][\w$]*)\s+as\s+[A-Za-z_$]');

/// [text] with comments and strings blanked (lines kept); string contents go to
/// [strings]. Import lines go first: naming what is imported is not using it.
/// A renamed import (`a as b`) puts `a` in [used].
String _code(String lang, String text, StringSink strings, Set<String> used) {
  final directive = switch (lang) {
    'dart' => _dartDirective,
    'python' => _pyDirective,
    'javascript' || 'typescript' => _jsDirective,
    _ => null,
  };
  if (directive != null) {
    text = text.replaceAllMapped(directive, (m) {
      final line = m[0]!;
      if (lang != 'dart') {
        used.addAll(_renamed.allMatches(line).map((r) => r[1]!));
      } else if (line.contains(' if (')) {
        strings.writeln(line); // the other file of a conditional import
      }
      return line.replaceAll(RegExp(r'[^\n]'), ' ');
    });
  }
  return lang == 'dart'
      ? dartCodeAndStrings(text, strings)
      : _mask(lang, text, strings);
}

/// The masker for languages other than Dart. Interpolation stays code. Shell
/// keeps its strings: `"$(f)"` calls f.
String _mask(String lang, String text, StringSink strings) {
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
      } else if (lang != 'shell' && (c == '"' || c == "'" || c == '`')) {
        // A Rust `'a` is a lifetime, not the start of a string.
        if (lang == 'rust' &&
            c == "'" &&
            !(i + 2 < n && (text[i + 1] == r'\' || text[i + 2] == "'"))) {
          i++;
          continue;
        }
        final triple = c * 3;
        string(text.startsWith(triple, i) ? triple : c);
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

RegExp _words(String lang) => switch (lang) {
  'dart' || 'javascript' || 'typescript' => RegExp(r'[A-Za-z_$][\w$]*'),
  'shell' || 'powershell' => RegExp(r'[A-Za-z_][\w-]*'),
  'ruby' => RegExp(r'[A-Za-z_]\w*(?:[?!](?!=))?'),
  _ => RegExp(r'[A-Za-z_]\w*'),
};

/// The word that uses [def]: `method` of `Class.method`, `b` of `A::b`.
String _nameOf(RepoDef def) {
  final last = def.name.split(RegExp(r'\.|::|:')).last;
  return def.kind == 'macro' && last.endsWith('!')
      ? last.substring(0, last.length - 1)
      : last;
}

bool _isDunder(String name) => name.startsWith('__') && name.endsWith('__');

/// A top-level line that is not the end of a block.
final _topLine = RegExp(r'^(?!end\b)[A-Za-z_$]');

/// Splits one file into its own unit and one unit per declaration.
List<_Unit> _split(_File file, String text, String code) {
  final original = text.split('\n');
  final lines = code.split('\n');
  final own = _Unit(file, null);
  final defs = [...file.map.defs]..sort((a, b) => a.line.compareTo(b.line));
  final units = [for (final d in defs) _Unit(file, d)];
  final owner = List<_Unit>.filled(lines.length, own);
  final python = file.lang == 'python';
  final starts = {
    for (final u in units)
      if (u.def!.line <= lines.length) u.def!.line - 1: u,
  };
  var current = own;
  for (var i = 0; i < lines.length; i++) {
    final start = starts[i];
    if (start != null) {
      current = start;
    } else if (_topLine.hasMatch(lines[i])) {
      current = own;
    }
    owner[i] = current;
  }
  // The annotations and decorators above a declaration are part of it.
  for (final entry in starts.entries) {
    var open = 0;
    for (var j = entry.key - 1; j >= 0; j--) {
      final line = python ? lines[j].trim() : lines[j].trimRight();
      if (line.isEmpty) continue;
      open += ')'.allMatches(line).length - '('.allMatches(line).length;
      if (line.startsWith('@')) {
        entry.value.annotated = true;
        for (var k = j; k < entry.key; k++) {
          owner[k] = entry.value;
        }
        open = 0;
      } else if (open <= 0) {
        break;
      }
    }
  }
  final words = _words(file.lang);
  for (var i = 0; i < lines.length; i++) {
    final unit = owner[i];
    unit.words.addAll(words.allMatches(lines[i]).map((m) => m[0]!));
    if (i < original.length && original[i].trim().isNotEmpty) unit.lines++;
    // Called from native code: no code here names it.
    if (lines[i].contains('@pragma') &&
        original[i].contains('vm:entry-point')) {
      unit.productRoot = true;
    }
  }
  // Declarations past the cap were not split off: keep what they use.
  if (units.length >= _mapDefCap) own.words.addAll(units.last.words);
  return [own, ...units];
}

/// Finds dead code in [files] (repository path to bytes), of which [map] is the
/// repo map. [entries] are further entry points: files, folders or names of
/// declarations.
DeadCodeReport findDeadCode(
  Map<String, List<int>> files,
  RepoMap map, {
  List<String> entries = const [],
}) {
  final named = {for (final e in entries) _cleanPath(e)};
  final units = <_Unit>[];
  final code = <_File>[];
  final strings = StringBuffer();
  final nonCodeText = StringBuffer();
  final word = RegExp(r'[A-Za-z_$][\w$-]*');
  for (final f in map.files) {
    final bytes = files[f.path];
    if (bytes == null || f.lang == 'binary') continue;
    final lang = f.lang == 'generated' ? repoLangOf(f.path) : f.lang;
    if (!isCodeLang(lang)) {
      if (_namingFile.hasMatch(f.path)) {
        nonCodeText.writeln(utf8.decode(bytes, allowMalformed: true));
      }
      continue;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    final file = _File(f, lang, _isTest(f.path));
    final renamed = <String>{};
    final split = _split(file, text, _code(lang, text, strings, renamed));
    split.first.words.addAll(renamed);
    file.entry =
        _isEntry(f.path, text) ||
        f.defs.any((d) => d.name == 'main') ||
        named.any((e) => f.path == e || f.path.startsWith('$e/'));
    code.add(file);
    units.addAll(split);
  }

  // Which library a Dart file belongs to: itself, or the one it is a part of.
  final library = {
    for (final f in map.files)
      for (final part in f.parts) part: f.path,
  };
  String key(_File f, String name) {
    final scope = f.lang == 'dart' && name.startsWith('_')
        ? library[f.map.path] ?? f.map.path
        : '';
    return '${_family[f.lang] ?? f.lang}\u0000$scope\u0000$name';
  }

  final byName = <String, List<_Unit>>{};
  final dunders = <String, List<_Unit>>{};
  for (final u in units) {
    final def = u.def;
    final file = u.file;
    var root =
        def == null || file.map.lang == 'generated' || file.entry || file.test;
    if (def != null) {
      final name = _nameOf(def);
      root =
          root ||
          name == 'main' ||
          named.contains(def.name) ||
          def.kind == 'export' ||
          // Its members are called without naming it.
          (file.lang == 'dart' && def.kind == 'extension') ||
          (file.lang == 'go' && name == 'init') ||
          (file.lang == 'python' && u.annotated);
      // Python calls `__init__` and its kind itself: the class uses them.
      if (file.lang == 'python' && def.kind == 'method' && _isDunder(name)) {
        final owner = def.name.substring(0, def.name.indexOf('.'));
        (dunders['${file.map.path}\u0000$owner'] ??= []).add(u);
      }
      (byName[key(file, name)] ??= []).add(u);
    }
    if (file.test) {
      u.testRoot = root || u.productRoot;
      u.productRoot = false;
    } else {
      u.productRoot = u.productRoot || root;
    }
  }

  // Product code cannot use test code: without [tests], a shared name such as
  // `main` does not lead the walk into a test file.
  Set<_Unit> walk(Iterable<_Unit> roots, {required bool tests}) {
    final seen = {...roots};
    final queue = [...seen];
    for (var i = 0; i < queue.length; i++) {
      final from = queue[i];
      final next = [
        for (final name in from.words) ...?byName[key(from.file, name)],
        if (from.def case final def? when def.kind == 'class')
          ...?dunders['${from.file.map.path}\u0000${def.name}'],
      ];
      for (final u in next) {
        if ((tests || !u.file.test) && seen.add(u)) queue.add(u);
      }
    }
    return seen;
  }

  final product = walk(units.where((u) => u.productRoot), tests: false);
  final tested = walk(units.where((u) => u.testRoot), tests: true);

  final stringText = strings.toString();
  final stringWords = {for (final m in word.allMatches(stringText)) m[0]!};
  final nonCode = nonCodeText.toString();
  final nonCodeWords = {for (final m in word.allMatches(nonCode)) m[0]!};

  // Files that a package's public libraries export, and those libraries.
  final byPath = {for (final f in map.files) f.path: f};
  final public = <String>{};
  final queue = [
    for (final f in map.files)
      if (f.exports.isNotEmpty && RegExp(r'(^|/)lib/(?!src/)').hasMatch(f.path))
        f.path,
  ];
  for (var i = 0; i < queue.length; i++) {
    if (!public.add(queue[i])) continue;
    queue.addAll(byPath[queue[i]]?.exports ?? const []);
  }

  String noImports(String lang) => 'imports of $lang are not resolved';

  final declarations = <DeadDecl>[];
  for (final u in units) {
    final def = u.def;
    final file = u.file;
    if (def == null ||
        file.test ||
        file.map.lang == 'generated' ||
        product.contains(u) ||
        (file.lang == 'dart' && def.kind == 'extension')) {
      continue;
    }
    final name = _nameOf(def);
    if (file.lang == 'python' && _isDunder(name)) continue;
    declarations.add(
      DeadDecl(
        tested.contains(u) ? 'testOnly' : 'unused',
        file.map.path,
        def.line,
        def.kind,
        def.name,
        u.lines,
        [
          if (stringWords.contains(name)) 'named in a string',
          if (nonCodeWords.contains(name)) 'named in a non-code file',
          if (public.contains(library[file.map.path] ?? file.map.path) &&
              !name.startsWith('_'))
            'exported by a public library',
          if (u.annotated) 'has an annotation',
          if (!_resolved.contains(file.lang)) noImports(file.lang),
        ],
      ),
    );
  }

  final importers = <String, List<_File>>{};
  final folders = <String, List<_File>>{};
  for (final f in code) {
    for (final target in f.map.imports) {
      ((target.endsWith('/') ? folders : importers)[target] ??= []).add(f);
    }
  }
  final dead = <DeadFile>[];
  for (final f in code) {
    final path = f.map.path;
    final name = path.split('/').last;
    if (f.test ||
        f.entry ||
        f.map.lang == 'generated' ||
        const {'__init__.py', 'conftest.py', 'setup.py'}.contains(name)) {
      continue;
    }
    final users = [
      ...?importers[path],
      for (final e in folders.entries)
        if (path.startsWith(e.key)) ...e.value,
    ];
    if (users.any((u) => !u.test)) continue;
    dead.add(
      DeadFile(users.isEmpty ? 'unused' : 'testOnly', path, f.map.lines, [
        if (stringText.contains(name)) 'named in a string',
        if (nonCode.contains(name)) 'named in a non-code file',
        if (RegExp(r'(^|/)lib/[^/]+\.dart$').hasMatch(path))
          'a public library file',
        if (!_resolved.contains(f.lang)) noImports(f.lang),
        if (const {'go', 'java', 'kotlin'}.contains(f.lang))
          'code of one package needs no import',
        if (RegExp(r'\.(c|cc|cpp|cxx|ino)$').hasMatch(path))
          'the build may compile it',
      ]),
    );
  }

  int order(bool aSure, int aLines, bool bSure, int bLines) =>
      aSure != bSure ? (aSure ? -1 : 1) : bLines.compareTo(aLines);
  declarations.sort((a, b) {
    final first = order(a.sure, a.lines, b.sure, b.lines);
    if (first != 0) return first;
    final path = a.path.compareTo(b.path);
    return path != 0 ? path : a.line.compareTo(b.line);
  });
  dead.sort((a, b) {
    final first = order(a.sure, a.lines, b.sure, b.lines);
    return first != 0 ? first : a.path.compareTo(b.path);
  });
  return DeadCodeReport(declarations, dead);
}
