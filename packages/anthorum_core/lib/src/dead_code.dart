// Dead code (RC.89): declarations and files of one repository that nothing
// reaches from its entry points, or that only tests reach. Reachability like
// Go's `deadcode`, confidence like vulture. It matches names, not types, so an
// unsure name counts as used.

import 'dart:convert';

import 'repo_map.dart';
import 'size_tree.dart';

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

  factory DeadDecl.fromJson(Map<String, dynamic> json) => DeadDecl(
    json['status'] as String,
    json['path'] as String,
    json['line'] as int,
    json['kind'] as String,
    json['name'] as String,
    json['lines'] as int,
    (json['why'] as List? ?? const []).cast<String>(),
  );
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

  factory DeadFile.fromJson(Map<String, dynamic> json) => DeadFile(
    json['status'] as String,
    json['path'] as String,
    json['lines'] as int,
    (json['why'] as List? ?? const []).cast<String>(),
  );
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

  /// Without the ones that may still be needed: what a repo map keeps.
  DeadCodeReport get certain => DeadCodeReport(
    [
      for (final d in declarations)
        if (d.sure) d,
    ],
    [
      for (final f in files)
        if (f.sure) f,
    ],
  );

  factory DeadCodeReport.fromJson(Map<String, dynamic> json) => DeadCodeReport(
    [
      for (final d in json['declarations'] as List? ?? const [])
        DeadDecl.fromJson(d as Map<String, dynamic>),
    ],
    [
      for (final f in json['files'] as List? ?? const [])
        DeadFile.fromJson(f as Map<String, dynamic>),
    ],
  );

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
  _Unit(this.file, this.def, {bool test = false}) : test = test || file.test;
  final _File file;

  /// In a test file, or a Rust `#[cfg(test)] mod`.
  final bool test;
  final RepoDef? def;
  final words = <String>{};
  int lines = 0;
  bool productRoot = false, testRoot = false, annotated = false;

  /// A Rust `pub` item.
  bool public = false;

  /// A Python method in a class with a base class.
  bool inherits = false;
}

class _File {
  _File(this.map, this.lang, this.test, {required this.generated});
  final RepoFile map;
  final String lang;
  final bool test, generated;

  /// Runs by itself, or the build names it; [named]: the caller said so.
  bool entry = false, named = false;
}

const _family = {'typescript': 'javascript', 'cpp': 'c', 'kotlin': 'java'};

/// Languages checked against real projects; a finding in another one is never
/// sure (native callbacks, macros and manifests name code out of sight).
const _checked = {'dart', 'python', 'rust'};

/// Languages whose imports the repo map resolves to files, so that a file
/// nothing imports says something.
const _resolved = {..._checked, 'javascript', 'typescript', 'gdscript'};

final _generatedNote = RegExp(
  r'generated code|@generated|automatically generated|autogenerated|'
  r'generated file|generated by',
  caseSensitive: false,
);

/// A generated file says so in a comment at its top.
bool _saysGenerated(String text) => text
    .split('\n')
    .take(6)
    .any(
      (l) =>
          RegExp(r'^\s*(//|#|/?\*|--)').hasMatch(l) &&
          _generatedNote.hasMatch(l),
    );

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
      RegExp(r'_test\.[^.]+$|^test_.*\.|(^|_)tests\.rs$').hasMatch(name);
}

bool _isEntry(String path, String text) {
  final parts = path.split('/');
  final name = parts.removeLast();
  // `lib/src/tool/x.dart` is library code, not a tool.
  final top = parts.takeWhile((p) => p != 'lib' && p != 'src');
  if (name.endsWith('.rs') &&
      (name == 'build.rs' ||
          path.endsWith('src/lib.rs') ||
          path.endsWith('src/main.rs') ||
          path.contains('src/bin/') ||
          top.any(const {'examples', 'benches'}.contains))) {
    return true;
  }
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
final _rustDirective = RegExp(r'^[ \t]*use\s[^;]*;', multiLine: true);
final _renamed = RegExp(r'([A-Za-z_$][\w$]*)\s+as\s+[A-Za-z_$]');

/// [text] with comments and strings blanked (lines kept); string contents go to
/// [strings]. Import lines go first: naming what is imported is not using it.
/// A renamed import (`a as b`) puts `a` in [used].
String _code(String lang, String text, StringSink strings, Set<String> used) {
  final directive = switch (lang) {
    'dart' => _dartDirective,
    'python' => _pyDirective,
    'javascript' || 'typescript' => _jsDirective,
    'rust' => _rustDirective,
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

final _rustImpl = RegExp(r'^(?:unsafe\s+)?impl\b');

/// The type a Rust `impl` line is for: `T` in `impl<A> Trait<A> for T<A>`.
String? _rustImplType(String line) {
  var rest = line.replaceFirst(_rustImpl, '').trimLeft();
  if (rest.startsWith('<')) {
    var depth = 0;
    for (var i = 0; i < rest.length; i++) {
      if (rest[i] == '<') depth++;
      if (rest[i] == '>' && rest[i - 1] != '-' && --depth == 0) {
        rest = rest.substring(i + 1);
        break;
      }
    }
  }
  final target = rest.split(RegExp(r'\sfor\s')).last;
  return RegExp(r'^[\s&]*(?:\w+::)*(\w+)').firstMatch(target)?[1];
}

/// Attributes that make something outside the code call an item.
final _rustCalled = RegExp(
  r'^#\[(?:unsafe\()?(?:no_mangle|export_name|frb|test|bench|panic_handler|'
  r'global_allocator|proc_macro\w*|wasm_bindgen|pyfunction|pymodule|pyclass|'
  r'\w+::(?:main|test|command))\b',
);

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
  final rust = file.lang == 'rust';
  final extra = <_Unit>[];
  final types = {
    for (final u in units)
      if (u.def!.kind != 'function') u.def!.name: u,
  };
  for (var i = 0; i < lines.length; i++) {
    final start = starts[i];
    if (rust && _rustImpl.hasMatch(lines[i])) {
      // Methods belong to their type; naming it here is not using it.
      current = types[_rustImplType(lines[i])] ?? own;
    } else if (rust &&
        i > 0 &&
        lines[i - 1].startsWith('#[cfg(test)]') &&
        lines[i].contains('{')) {
      extra.add(current = _Unit(file, null, test: true));
      starts.remove(i);
    } else if (start != null) {
      current = start;
    } else if (_topLine.hasMatch(lines[i])) {
      current = own;
    }
    owner[i] = current;
  }
  if (python) {
    final based = {
      for (final m in RegExp(
        r'^class\s+(\w+)\s*\(\s*(?!\)|object\s*\))',
        multiLine: true,
      ).allMatches(code))
        m[1]!,
    };
    for (final u in units) {
      u.inherits = based.contains(u.def!.name.split('.').first);
    }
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
  if (rust) {
    for (final entry in starts.entries) {
      final def = lines[entry.key];
      entry.value.public = RegExp(r'^pub\s').hasMatch(def);
      if (RegExp(r'\bextern\b').hasMatch(def)) entry.value.productRoot = true;
      for (var j = entry.key - 1; j >= 0; j--) {
        final line = lines[j];
        if (line.trim().isEmpty) continue;
        if (!line.startsWith('#[') && !RegExp(r'^[ \t)\]]').hasMatch(line)) {
          break;
        }
        owner[j] = entry.value;
        if (_rustCalled.hasMatch(line)) entry.value.productRoot = true;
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
  return [
    own,
    ...extra,
    for (final u in units)
      if (starts[u.def!.line - 1] == u) u,
  ];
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
    final file = _File(
      f,
      lang,
      _isTest(f.path),
      generated: f.lang == 'generated' || _saysGenerated(text),
    );
    final renamed = <String>{};
    final split = _split(file, text, _code(lang, text, strings, renamed));
    split.first.words.addAll(renamed);
    file.named = named.any((e) => f.path == e || f.path.startsWith('$e/'));
    file.entry =
        file.named ||
        _isEntry(f.path, text) ||
        f.defs.any((d) => d.name == 'main');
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
    var root = def == null || file.generated || file.named || file.test;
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
    if (u.test) {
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
        if ((tests || !u.test) && seen.add(u)) queue.add(u);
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

  // A crate somebody can depend on: its `pub` items may be used elsewhere.
  final openCrates = [
    for (final e in files.entries)
      if (e.key == 'Cargo.toml' || e.key.endsWith('/Cargo.toml'))
        if (utf8.decode(e.value, allowMalformed: true) case final toml
            when toml.contains('[package]') &&
                !RegExp(
                  r'^publish\s*=\s*false',
                  multiLine: true,
                ).hasMatch(toml) &&
                RegExp(r'^description\s*=', multiLine: true).hasMatch(toml) &&
                RegExp(r'^license', multiLine: true).hasMatch(toml))
          e.key.substring(0, e.key.length - 'Cargo.toml'.length),
  ];

  final declarations = <DeadDecl>[];
  for (final u in units) {
    final def = u.def;
    final file = u.file;
    if (def == null ||
        file.test ||
        file.generated ||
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
          if (def.kind == 'method' && u.inherits)
            'may replace a method of its base class',
          if (u.public && openCrates.any(file.map.path.startsWith))
            'public in a crate others can use',
          if (!_checked.contains(file.lang))
            '${file.lang} is only compared by name',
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
        f.generated ||
        !_resolved.contains(f.lang) ||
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
        if (!_checked.contains(f.lang)) '${f.lang} is only compared by name',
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

/// The code of [map] as a tree of lines: folders, files and declarations, with
/// what [RepoMap.dead] lists flagged.
SizeTree codeSizeTree(RepoMap map) {
  final decls = {
    for (final d in map.dead?.declarations ?? const <DeadDecl>[])
      '${d.path}#${d.line}': d,
  };
  final deadFiles = {
    for (final f in map.dead?.files ?? const <DeadFile>[]) f.path: f,
  };
  final root = _Folder();
  for (final f in map.files) {
    if (!isCodeLang(f.lang) && f.lang != 'generated') continue;
    final parts = f.path.split('/');
    var folder = root;
    for (final part in parts.take(parts.length - 1)) {
      folder = folder.folders[part] ??= _Folder();
    }
    final defs = [...f.defs]..sort((a, b) => a.line.compareTo(b.line));
    folder.files.add(
      SizeNode(
        parts.last,
        'file',
        f.lines,
        flag: deadFiles[f.path]?.status,
        why: switch (deadFiles[f.path]?.status) {
          'unused' => 'No file imports it',
          'testOnly' => 'Only tests import it',
          _ => null,
        },
        children: [
          for (final (i, d) in defs.indexed)
            SizeNode(
              d.name,
              'code',
              decls['${f.path}#${d.line}']?.lines ??
                  (i + 1 < defs.length ? defs[i + 1].line : f.lines + 1) -
                      d.line,
              flag: decls['${f.path}#${d.line}']?.status,
              why: switch (decls['${f.path}#${d.line}']?.status) {
                'unused' => 'Nothing uses this ${d.kind}, line ${d.line}',
                'testOnly' => 'Only tests use this ${d.kind}, line ${d.line}',
                _ => null,
              },
            ),
        ],
      ),
    );
  }
  return SizeTree(map.repo, 'lines', root.node(map.repo));
}

class _Folder {
  final folders = <String, _Folder>{};
  final files = <SizeNode>[];

  SizeNode node(String name) {
    final children = [
      for (final e in folders.entries) e.value.node(e.key),
      ...files,
    ];
    return SizeNode(
      name,
      'folder',
      children.fold(0, (sum, c) => sum + c.size),
      children: children,
    );
  }
}
