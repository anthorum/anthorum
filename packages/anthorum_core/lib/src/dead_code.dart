// Dead code (RC.89): declarations and files of one repository that nothing
// reaches from its entry points, or that only tests reach. Reachability like
// Go's `deadcode`, confidence like vulture. It matches names, not types, so an
// unsure name counts as used. A Python or Rust name must also be in reach: in a
// module the file imports, or in its crate. A script needs a caller, like an
// entry file in knip: a manifest, a workflow, a Makefile or code that runs.

import 'dart:convert';

import 'call_sites.dart';
import 'dead_members.dart';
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
    this.why, {
    this.group = 'code',
  });
  final String status, path, kind, name;
  final int line, lines;

  /// `code`, `data` (a table: values, no logic) or `fixture` (made for tests).
  final String group;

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
    if (group != 'code') 'group': group,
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
    group: json['group'] as String? ?? 'code',
  );
}

/// A code file that nothing imports (`unused`) or only tests do (`testOnly`).
class DeadFile {
  const DeadFile(
    this.status,
    this.path,
    this.lines,
    this.why, {
    this.group = 'code',
  });
  final String status, path;

  /// As [DeadDecl.group], or `script`: a file run by itself that nothing calls.
  final String group;
  final int lines;
  final List<String> why;
  bool get sure => why.isEmpty;

  Map<String, Object> toJson() => {
    'status': status,
    'path': path,
    'lines': lines,
    if (group != 'code') 'group': group,
    'sure': sure,
    'why': why,
  };

  factory DeadFile.fromJson(Map<String, dynamic> json) => DeadFile(
    json['status'] as String,
    json['path'] as String,
    json['lines'] as int,
    (json['why'] as List? ?? const []).cast<String>(),
    group: json['group'] as String? ?? 'code',
  );
}

/// Each list is sure ones first, then largest first.
class DeadCodeReport {
  const DeadCodeReport(
    this.declarations,
    this.files, {
    this.dataDeclarations = const [],
    this.dataFiles = const [],
    this.members = const [],
  });
  final List<DeadDecl> declarations;
  final List<DeadFile> files;

  /// Data tables and test fixtures: unused or used only by tests too, but not
  /// code to remove without a look, so they are not counted as dead code.
  final List<DeadDecl> dataDeclarations;
  final List<DeadFile> dataFiles;

  /// Members of Dart types, by the words alone: not part of [certain].
  final List<DeadDecl> members;

  /// Only what is at or below one of [paths].
  DeadCodeReport under(Iterable<String> paths) {
    final clean = {for (final p in paths) _cleanPath(p)};
    bool inside(String p) =>
        clean.any((c) => c.isEmpty || p == c || p.startsWith('$c/'));
    return DeadCodeReport(
      [
        for (final d in declarations)
          if (inside(d.path)) d,
      ],
      [
        for (final f in files)
          if (inside(f.path)) f,
      ],
      dataDeclarations: [
        for (final d in dataDeclarations)
          if (inside(d.path)) d,
      ],
      dataFiles: [
        for (final f in dataFiles)
          if (inside(f.path)) f,
      ],
      members: [
        for (final d in members)
          if (inside(d.path)) d,
      ],
    );
  }

  /// Without the ones that may still be needed, and without data tables and
  /// fixtures: what a repo map keeps.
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
    dataDeclarations: [
      for (final d in json['dataDeclarations'] as List? ?? const [])
        DeadDecl.fromJson(d as Map<String, dynamic>),
    ],
    dataFiles: [
      for (final f in json['dataFiles'] as List? ?? const [])
        DeadFile.fromJson(f as Map<String, dynamic>),
    ],
    members: [
      for (final d in json['members'] as List? ?? const [])
        DeadDecl.fromJson(d as Map<String, dynamic>),
    ],
  );

  /// [limit] caps each list; the counts stay exact.
  Map<String, Object> toJson({int? limit}) {
    List<Object> capped(List<Object> all) =>
        all.take(limit ?? all.length).toList();
    return {
      'declarationCount': declarations.length,
      'fileCount': files.length,
      if (dataDeclarations.isNotEmpty || dataFiles.isNotEmpty) ...{
        'dataDeclarationCount': dataDeclarations.length,
        'dataFileCount': dataFiles.length,
      },
      'declarations': capped([for (final d in declarations) d.toJson()]),
      'files': capped([for (final f in files) f.toJson()]),
      if (dataDeclarations.isNotEmpty)
        'dataDeclarations': capped([
          for (final d in dataDeclarations) d.toJson(),
        ]),
      if (dataFiles.isNotEmpty)
        'dataFiles': capped([for (final f in dataFiles) f.toJson()]),
      if (members.isNotEmpty) ...{
        'memberCount': members.length,
        'members': capped([for (final d in members) d.toJson()]),
      },
    };
  }

  /// At most [lines] lines. When not all fit, files, scripts and data get up to
  /// a quarter of them each.
  String toText({int lines = 60}) {
    String tail(List<String> why) =>
        why.isEmpty ? '' : ' (unsure: ${why.join('; ')})';
    String decl(DeadDecl d, [String group = '']) =>
        '$group${d.status} ${d.path}:${d.line} ${d.kind} ${d.name}, '
        '${d.lines} lines${tail(d.why)}';
    String file(DeadFile f, [String group = '']) =>
        '$group${f.status} ${f.group == 'script' ? 'script' : 'file'} '
        '${f.path}, ${f.lines} lines${tail(f.why)}';
    final scripts = files.where((f) => f.group == 'script').length;
    final data = dataDeclarations.length + dataFiles.length;
    // Declarations first: they take what the other sections leave.
    final sections = [
      [for (final d in declarations) decl(d)],
      [
        for (final f in files)
          if (f.group != 'script') file(f),
      ],
      [
        for (final f in files)
          if (f.group == 'script') file(f),
      ],
      [for (final d in members) decl(d)],
      [
        for (final f in dataFiles) file(f, '${f.group}: '),
        for (final d in dataDeclarations) decl(d, '${d.group}: '),
      ],
    ];
    final out = [
      '${declarations.length} declarations, ${files.length - scripts} files: '
          'unused or used only by tests'
          '${scripts == 0 ? '' : '; $scripts scripts that nothing, or only a test, calls'}'
          '${members.isEmpty ? '' : '; ${members.length} members of classes'}'
          '${data == 0 ? '' : '; apart from those, $data data tables and test fixtures'}',
    ];
    final all = sections.fold(0, (sum, s) => sum + s.length);
    final room = lines - 1;
    if (all <= room) {
      out.addAll(sections.expand((s) => s));
    } else if (room > 0) {
      // One line is kept for what was left out.
      final left = room - 1;
      final share = [
        0,
        for (final s in sections.skip(1))
          s.length < left ~/ 4 ? s.length : left ~/ 4,
      ];
      int free = left - share.fold<int>(0, (sum, n) => sum + n);
      for (final (i, s) in sections.indexed) {
        final more = s.length - share[i] < free ? s.length - share[i] : free;
        share[i] += more;
        free -= more;
      }
      for (final (i, s) in sections.indexed) {
        out.addAll(s.take(share[i]));
      }
      out.add('… ${all - left} more');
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

  /// A Rust `pub` item, and one without any `pub`.
  bool public = false, private = false;

  /// A Python method in a class with a base class.
  bool inherits = false;

  /// Only values: a list, a map, or a class of constants. A short one is no
  /// table.
  late final bool table =
      def != null &&
      lines > 3 &&
      !annotated &&
      !hasMethods &&
      _isTable(file.lang, def!, code.toString());

  /// What it holds, without comments and strings.
  final code = StringBuffer();

  /// A Python class whose methods are units of their own.
  bool hasMethods = false;
}

class _File {
  _File(this.map, this.lang, this.test, {required this.generated});
  final RepoFile map;
  final String lang;
  final bool test, generated;

  /// Runs by itself, or the build names it; [named]: the caller said so.
  bool entry = false, named = false;

  /// A script, which needs a caller.
  bool script = false;

  /// What its strings say; in a shell script, its code too.
  String says = '';

  /// Strings that are one name or path (`job`, `pkg.mod`, `mod:run`).
  late final Set<String> names = {
    for (final line in const LineSplitter().convert(says))
      if (_oneName.hasMatch(line.trim())) line.trim(),
  };
}

final _rustInline = RegExp(r'\{([A-Za-z_]\w*)(?::[^{}]*)?\}');
final _oneName = RegExp(r'^[A-Za-z_][\w.:-]*$');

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
/// Whether [text] says that a program wrote it.
bool saysGenerated(String text) => text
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

/// Whether [path] is a test or made for tests, by its folder or name.
bool isTestPath(String path) {
  final parts = path.split('/');
  final name = parts.removeLast();
  return parts.any(
        const {'test', 'tests', 'integration_test', 'test_driver'}.contains,
      ) ||
      RegExp(r'_test\.[^.]+$|^test_.*\.|(^|_)tests\.rs$').hasMatch(name);
}

/// Whether [path] is started by itself: `main`, a script, a command.
bool isEntryFile(String path, String text) {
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

/// Languages people write scripts in.
const _scriptLangs = {
  'python',
  'shell',
  'dart',
  'powershell',
  'ruby',
  'javascript',
  'typescript',
  'swift',
};

/// Whether an entry file is a script. Files in `bin` and `web`, `lib/main.dart`
/// and `__main__.py` have a caller by convention.
bool _isScript(String path, String lang) {
  final parts = path.split('/');
  final name = parts.removeLast();
  return _scriptLangs.contains(lang) &&
      !parts.any(const {'bin', 'web', 'lib'}.contains) &&
      !const {
        '__main__.py',
        '__init__.py',
        'conftest.py',
        'setup.py',
      }.contains(name);
}

/// Files made for tests: in a folder that says so, or Dart code of a package
/// outside `lib` that only tests use (it is not part of what ships).
bool _isFixture(String path, String lang, String status, Set<String> packages) {
  final parts = path.split('/')..removeLast();
  if (parts.any(
    const {
      'fixture',
      'fixtures',
      'testdata',
      'test_data',
      'golden',
      'goldens',
      'mocks',
      '__mocks__',
    }.contains,
  )) {
    return true;
  }
  if (lang != 'dart' || status != 'testOnly') return false;
  for (var n = parts.length; n >= 0; n--) {
    if (packages.contains(parts.take(n).join('/'))) {
      return n < parts.length &&
          !const {'lib', 'bin', 'tool', 'web'}.contains(parts[n]);
    }
  }
  return false;
}

/// Files other than code that can run a script: settings, workflows, build
/// files. JSON is mostly data, so only manifests and settings in dot folders.
bool _callsScripts(String path, String lang) {
  final parts = path.split('/');
  final name = parts.removeLast();
  if (lang == 'json') {
    return parts.any((p) => p.startsWith('.')) ||
        name.startsWith('.') ||
        const {
          'package.json',
          'manifest.json',
          'deno.json',
          'composer.json',
        }.contains(name);
  }
  return const {
        'build',
        'yaml',
        'toml',
        'xml',
        'gradle',
        'cmake',
        'html',
      }.contains(lang) ||
      !name.contains('.') ||
      RegExp(
        r'^(?:justfile|Rakefile|Gemfile|Procfile)|'
        r'\.(?:plist|template|service|timer|cfg|ini|pbxproj|xcscheme|podspec|mk|bat|cmd|iss)$',
      ).hasMatch(name);
}

/// Files that name the entry points of what they describe: a browser
/// extension, a package, a crate, a page, a workflow.
bool _isManifest(String path) =>
    path.startsWith('.github/') ||
    RegExp(
      r'(^|/)(manifest\.json|package\.json|deno\.json|pyproject\.toml|'
      r'Cargo\.toml|Makefile|[^/]+\.html)$',
    ).hasMatch(path);

/// A record of what was done, not a guide to what to run.
final _history = RegExp(
  r'(^|/)(changelog|history|news)\b|\d{4}-\d\d-\d\d|(^|/)(plans|archive)/',
  caseSensitive: false,
);

final _scriptEnd = RegExp(
  r'\.(?:py|sh|bash|zsh|dart|ps1|rb|js|mjs|cjs|ts|swift)\b',
);
final _pathChar = RegExp(r'[\w.${}~/-]');

/// The paths of scripts in [text], read backwards from the ending.
Set<String> _scriptPaths(String text) {
  final out = <String>{};
  for (final m in _scriptEnd.allMatches(text)) {
    var i = m.start;
    while (i > 0 &&
        m.start - i < 200 &&
        _pathChar.matchAsPrefix(text, i - 1) != null) {
      i--;
    }
    if (i < m.start) out.add(text.substring(i, m.end));
  }
  return out;
}

final _shellValue = RegExp(r'\$\{\w+\}|\$\w+');

/// Which files a text names as something to run or load.
class _Paths {
  _Paths(Iterable<String> paths) {
    for (final p in paths) {
      (_byName[p.split('/').last] ??= []).add(p);
    }
  }
  final _byName = <String, List<String>>{};

  /// The files [text] (of the file [from]) names. A bare name means the file
  /// beside [from] when there is one, else every file called so. A name a shell
  /// script puts together (`w${n}_gate.sh`) means all that fit.
  Set<String> namedIn(String text, String from) {
    final out = <String>{};
    final dir = from.contains('/')
        ? from.substring(0, from.lastIndexOf('/') + 1)
        : '';
    for (final token in _scriptPaths(text)) {
      final parts = token.split('/');
      final name = parts.last;
      if (name.contains(r'$')) {
        final fixed = name.replaceAll(_shellValue, '');
        if (fixed.lastIndexOf('.') < 4) continue;
        final pattern = RegExp(
          '^${name.splitMapJoin(_shellValue, onMatch: (_) => r'[\w-]+', onNonMatch: RegExp.escape)}\$',
        );
        for (final e in _byName.entries) {
          if (pattern.hasMatch(e.key)) out.addAll(e.value);
        }
        continue;
      }
      final all = _byName[name];
      if (all == null) continue;
      // The folders written before the name, as far as they are plain.
      final folders = parts
          .take(parts.length - 1)
          .toList()
          .reversed
          .takeWhile(
            (p) => p.isNotEmpty && !p.contains(r'$') && !p.startsWith('.'),
          )
          .toList()
          .reversed;
      final path = [...folders, name].join('/');
      var fit = all.where((p) => p == '$dir$path').toList();
      if (fit.isEmpty) {
        fit = all.where((p) => p == path || p.endsWith('/$path')).toList();
      }
      out.addAll(fit.isEmpty ? all : fit);
    }
    // `python3 -m pkg.mod`
    for (final m in RegExp(r'-m\s+([A-Za-z_][\w.]*)').allMatches(text)) {
      out.addAll(module(m[1]!));
    }
    return out;
  }

  /// The Python files of a dotted module name.
  Iterable<String> module(String dotted) {
    final path = '${dotted.replaceAll('.', '/')}.py';
    return (_byName[path.split('/').last] ?? const []).where(
      (p) => p == path || p.endsWith('/$path'),
    );
  }
}

/// Settings and shell without their comment lines.
String _uncommented(String text) =>
    text.replaceAll(RegExp(r'^\s*(?:#(?!!)|//|<!--).*$', multiLine: true), '');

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
      : maskCode(lang, text, strings);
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

/// Methods that Python's own base classes call: `HTMLParser`, the servers of
/// `http.server` and `socketserver`, `ast.NodeVisitor`, `Thread`, `Handler`,
/// `Formatter`, `JSONEncoder`, `ArgumentParser`, `Action`.
final _pythonCallback = RegExp(
  r'^(?:handle(?:_\w+)?|do_[A-Z]+|log_(?:message|request|error)|visit(?:_\w+)?|'
  r'generic_visit|unknown_\w+|run|emit|format|filter|default|error)$',
);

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

final _tableValue = RegExp(
  r'=\s*(?:const\s*)?(?:<[^=]*?>\s*)?&?(?:\w+!)?\s*[\[{]',
);

/// Whether the declaration written in [code] (masked) holds values only.
bool _isTable(String lang, RepoDef def, String code) {
  switch ((lang, def.kind)) {
    case ('dart', 'constant' || 'variable') || ('rust', 'constant'):
      final equals = code.indexOf('=');
      return equals >= 0 &&
          _tableValue.matchAsPrefix(code, equals) != null &&
          !code.contains('=>') &&
          !RegExp(r'\)\s*(?:async\s*)?\{|\|\s*\w*\s*\|').hasMatch(code);
    case ('dart', 'class'):
      final open = code.indexOf('{');
      if (open < 0) return false;
      // The members, each up to its `;` or closing brace.
      var depth = 0, start = open + 1, constants = 0;
      for (var i = open + 1; i < code.length; i++) {
        final c = code[i];
        if ('([{'.contains(c)) depth++;
        if (')]}'.contains(c)) depth--;
        if (depth < 0) break;
        if (depth > 0 || (c != ';' && c != '}')) continue;
        if (c == '}' && RegExp(r'^\s*[;,)]').hasMatch(code.substring(i + 1))) {
          continue; // the end of a map
        }
        final member = code.substring(start, i + 1).trim();
        start = i + 1;
        if (RegExp(r'^static\s+(?:const|final)\s').hasMatch(member) &&
            !member.contains('=>')) {
          constants++;
        } else if (!RegExp(r'^(?:const\s+)?\w+\._\(\);$').hasMatch(member)) {
          return false;
        }
      }
      return constants > 0;
    case ('python', 'class'):
      final body = [
        for (final line in code.split('\n').skip(1))
          if (RegExp(r'^ {4}\S').hasMatch(line) &&
              !RegExp(r'^\s*(?:[)\]}]|pass\b)').hasMatch(line))
            line,
      ];
      return RegExp(r'^class\s+\w+\s*(?:\(\s*\))?\s*:').hasMatch(code) &&
          body.isNotEmpty &&
          body.every(RegExp(r'^ {4}\w+\s*(?::[^=]+)?=(?!=)').hasMatch);
    default:
      return false;
  }
}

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
      final owner = u.def!.name.split('.').first;
      u.inherits = based.contains(owner);
      if (u.def!.kind == 'method') types[owner]?.hasMethods = true;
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
      entry.value.private = !RegExp(r'^pub\b').hasMatch(def);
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
    if (unit.def != null) unit.code.writeln(lines[i]);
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
  final dart = <String, String>{};
  final nonCodeText = StringBuffer();
  final word = RegExp(r'[A-Za-z_$][\w$-]*');
  // Settings and documents: path to text.
  final settings = <String, String>{}, documents = <String, String>{};
  for (final f in map.files) {
    final bytes = files[f.path];
    if (bytes == null || f.lang == 'binary') continue;
    final lang = f.lang == 'generated' ? repoLangOf(f.path) : f.lang;
    if (!isCodeLang(lang)) {
      if (_namingFile.hasMatch(f.path)) {
        nonCodeText.writeln(utf8.decode(bytes, allowMalformed: true));
      }
      if (_callsScripts(f.path, lang)) {
        settings[f.path] = _uncommented(
          utf8.decode(bytes, allowMalformed: true),
        );
      } else if (const {'markdown', 'typst', 'rst'}.contains(lang) &&
          !_history.hasMatch(f.path)) {
        documents[f.path] = utf8.decode(bytes, allowMalformed: true);
      }
      continue;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    final file = _File(
      f,
      lang,
      isTestPath(f.path),
      generated: f.lang == 'generated' || saysGenerated(text),
    );
    final renamed = <String>{};
    final own = StringBuffer();
    final masked = _code(lang, text, own, renamed);
    strings.write(own);
    if (lang == 'dart') dart[f.path] = masked;
    file.says = const {'shell', 'powershell'}.contains(lang)
        ? '$own\n$masked'
        : own.toString();
    if (lang == 'rust') {
      // `format!("{NAME}")` uses NAME.
      renamed.addAll(_rustInline.allMatches('$own').map((m) => m[1]!));
    }
    final split = _split(file, text, masked);
    split.first.words.addAll(renamed);
    file.named = named.any((e) => f.path == e || f.path.startsWith('$e/'));
    file.entry =
        file.named ||
        isEntryFile(f.path, text) ||
        f.defs.any((d) => d.name == 'main');
    file.script =
        !file.named &&
        !file.test &&
        !file.generated &&
        isEntryFile(f.path, text) &&
        _isScript(f.path, lang);
    code.add(file);
    units.addAll(split);
  }

  final paths = _Paths([for (final f in code) f.map.path]);
  final calledBy = <String, Set<String>>{
    for (final e in settings.entries) e.key: paths.namedIn(e.value, e.key),
  };
  // Entry points a manifest names, such as the script of a browser extension.
  final manifest = {
    for (final e in calledBy.entries)
      if (_isManifest(e.key)) ...e.value,
  };
  for (final f in code) {
    if (manifest.contains(f.map.path)) f.entry = true;
  }

  final reach = _Reach(files, code, paths);
  // `module.name` and `module:name` in settings and shell scripts, and Python
  // written inside them.
  final outside = <String>{};
  for (final text in [
    ...settings.values,
    for (final f in code)
      if (const {'shell', 'powershell'}.contains(f.lang)) f.says,
  ]) {
    for (final m in RegExp(r'\b(\w+)[.:](\w+)').allMatches(text)) {
      outside.add('${m[1]}.${m[2]}');
    }
    final modules = <String>{};
    for (final m in RegExp(
      r'\b(?:from|import)\s+(?:\w+\.)*(\w+)',
    ).allMatches(text)) {
      if (paths.module(m[1]!).isNotEmpty) modules.add(m[1]!);
    }
    if (modules.isEmpty) continue;
    for (final w in word.allMatches(text)) {
      for (final module in modules) {
        outside.add('$module.${w[0]}');
      }
    }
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
          (file.lang == 'python' &&
              def.kind == 'method' &&
              u.inherits &&
              _pythonCallback.hasMatch(name)) ||
          name == 'main' ||
          named.contains(def.name) ||
          def.kind == 'export' ||
          // Its members are called without naming it.
          (file.lang == 'dart' && def.kind == 'extension') ||
          (file.lang == 'go' && name == 'init') ||
          (file.lang == 'python' &&
              (u.annotated || outside.contains('${_stem(file)}.$name')));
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
        for (final name in from.words)
          for (final u in byName[key(from.file, name)] ?? const <_Unit>[])
            if (reach.sees(from.file, u)) u,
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
  // Strings that are a name and nothing more; `cmd_` stands for all it starts.
  final oneNames = {
    for (final f in code)
      for (final n in f.names) ...n.split(RegExp('[.:]+')),
  };
  final starts = oneNames
      .where((n) => n.length > 2 && n.endsWith('_'))
      .toList();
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

  final packages = {
    for (final path in files.keys)
      if (path == 'pubspec.yaml')
        ''
      else if (path.endsWith('/pubspec.yaml'))
        path.substring(0, path.length - '/pubspec.yaml'.length),
  };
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
    final status = tested.contains(u) ? 'testOnly' : 'unused';
    declarations.add(
      DeadDecl(
        status,
        file.map.path,
        def.line,
        def.kind,
        def.name,
        u.lines,
        [
          // Python and Rust names are looked up in reach, so only a string that
          // is the name can stand for a use.
          if (_reached.contains(file.lang)
              ? oneNames.contains(name) || starts.any(name.startsWith)
              : stringWords.contains(name))
            'named in a string',
          if (!_reached.contains(file.lang) && nonCodeWords.contains(name))
            'named in a non-code file',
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
        group: _isFixture(file.map.path, file.lang, status, packages)
            ? 'fixture'
            : u.table
            ? 'data'
            : 'code',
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
  final dead = _uncalledScripts(code, calledBy, paths, importers, documents);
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
    final status = users.isEmpty ? 'unused' : 'testOnly';
    dead.add(
      DeadFile(
        status,
        path,
        f.map.lines,
        [
          if (stringText.contains(name)) 'named in a string',
          if (nonCode.contains(name)) 'named in a non-code file',
          if (RegExp(r'(^|/)lib/[^/]+\.dart$').hasMatch(path))
            'a public library file',
          if (!_checked.contains(f.lang)) '${f.lang} is only compared by name',
        ],
        group: _isFixture(path, f.lang, status, packages)
            ? 'fixture'
            : f.map.defs.isNotEmpty &&
                  units.every((u) => u.file != f || u.def == null || u.table)
            ? 'data'
            : 'code',
      ),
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
  final generated = {
    for (final f in code)
      if (f.generated || f.named) f.map.path,
  };
  final members = [
    for (final m in deadDartMembers(
      map.files,
      dart,
      isTest: isTestPath,
      skip: generated.contains,
      dead: {for (final d in declarations) '${d.path}#${d.name}'},
    ))
      DeadDecl(m.status, m.path, m.def.line, m.def.kind, m.def.name, m.lines, [
        ...m.why,
        if (m.def.kind != 'parameter' && stringWords.contains(m.name))
          'named in a string',
      ]),
  ]..sort((a, b) => order(a.sure, a.lines, b.sure, b.lines));
  bool isData(String group) => group == 'data' || group == 'fixture';
  return DeadCodeReport(
    [
      for (final d in declarations)
        if (!isData(d.group)) d,
    ],
    [
      for (final f in dead)
        if (!isData(f.group)) f,
    ],
    dataDeclarations: [
      for (final d in declarations)
        if (isData(d.group)) d,
    ],
    dataFiles: [
      for (final f in dead)
        if (isData(f.group)) f,
    ],
    members: members,
  );
}

/// `job` of `tool/job.py`.
String _stem(_File f) => f.map.path.split('/').last.split('.').first;

/// The scripts that neither settings nor code that runs calls. One that only
/// such a script calls is among them; one that a test calls is `testOnly`.
List<DeadFile> _uncalledScripts(
  List<_File> code,
  Map<String, Set<String>> settings,
  _Paths paths,
  Map<String, List<_File>> importers,
  Map<String, String> documents,
) {
  final calls = <_File, Set<String>>{
    for (final f in code)
      f: {
        ...paths.namedIn(f.says, f.map.path),
        ...f.map.imports,
        for (final n in f.names)
          if (n.contains('.')) ...paths.module(n),
      }..remove(f.map.path),
  };
  final byPath = {for (final f in code) f.map.path: f};
  Set<String> walk(Iterable<String> roots) {
    final seen = {...roots};
    final queue = [...seen];
    for (var i = 0; i < queue.length; i++) {
      final f = byPath[queue[i]];
      for (final next in f == null ? const <String>{} : calls[f]!) {
        if (seen.add(next)) queue.add(next);
      }
    }
    return seen;
  }

  final called = walk({
    for (final named in settings.values) ...named,
    for (final f in code)
      if (!f.test && !f.script) ...calls[f]!,
  });
  final tests = code.where((f) => f.test);
  final tested = walk({for (final f in tests) ...calls[f]!});
  // A check such as a lint: its test is how CI runs it. A name that several
  // files have (`run.sh`) does not tell which one the test means.
  String? runner(_File f) =>
      paths._byName[f.map.path.split('/').last]!.length > 1
      ? null
      : tests
            .where((t) => calls[t]!.contains(f.map.path))
            .firstOrNull
            ?.map
            .path;
  final guides = <String, String>{};
  for (final e in documents.entries) {
    for (final path in paths.namedIn(e.value, e.key)) {
      guides[path] ??= e.key;
    }
  }
  final names = {for (final f in code) ...f.names};
  return [
    for (final f in code)
      if (f.script && !called.contains(f.map.path))
        DeadFile(
          tested.contains(f.map.path) ? 'testOnly' : 'unused',
          f.map.path,
          f.map.lines,
          [
            if (guides[f.map.path] case final guide?) ...[
              'named in $guide',
              if (runner(f) case final test?) 'run in CI by $test',
            ],
            if (names.contains(_stem(f))) 'named in a string',
          ],
          group: 'script',
        ),
  ];
}

/// Languages whose names are looked up in reach, not in the whole repository.
const _reached = {'python', 'rust'};

/// Which declarations of the same name a file can mean.
class _Reach {
  _Reach(Map<String, List<int>> files, this.code, _Paths paths) {
    final byPath = {for (final f in code) f.map.path: f};
    for (final f in code.where((f) => f.lang == 'python')) {
      // A module that was not found by its path (a changed `sys.path`), or that
      // a string names (importlib), counts as imported.
      _imports[f.map.path] = {
        ...f.map.imports,
        for (final name in f.map.external) ...paths.module(name),
        for (final name in f.names) ...paths.module(name),
        ...paths.namedIn(f.says, f.map.path),
      }.where((p) => byPath[p]?.lang == 'python').toSet();
    }
    for (final e in files.entries) {
      if (e.key != 'Cargo.toml' && !e.key.endsWith('/Cargo.toml')) continue;
      _crates[e.key.substring(0, e.key.length - 'Cargo.toml'.length)] = utf8
          .decode(e.value, allowMalformed: true);
    }
  }
  final List<_File> code;
  final _imports = <String, Set<String>>{};

  /// Folder of a crate (with its `/`) to its Cargo.toml.
  final _crates = <String, String>{};
  final _closures = <String, Set<String>>{};
  final _crateOf = <String, String?>{};
  final _links = <String, bool>{};

  /// Everything [path] imports, through other files too.
  Set<String> _closure(String path) => _closures[path] ??= () {
    final seen = {path};
    final queue = [path];
    for (var i = 0; i < queue.length; i++) {
      for (final next in _imports[queue[i]] ?? const <String>{}) {
        if (seen.add(next)) queue.add(next);
      }
    }
    return seen;
  }();

  String? _crate(String path) => _crateOf.putIfAbsent(path, () {
    String? best;
    for (final c in _crates.keys) {
      if (path.startsWith(c) && c.length >= (best?.length ?? 0)) best = c;
    }
    return best;
  });

  /// Whether crate [from] names crate [to] in its Cargo.toml.
  bool _depends(String from, String to) =>
      _links.putIfAbsent('$from\u0000$to', () {
        final name = RegExp(
          r'^\[package\][^\[]*?^name\s*=\s*"([^"]+)"',
          multiLine: true,
        ).firstMatch(_crates[to]!)?[1];
        // Without a name of its own it can't be told.
        return name == null ||
            RegExp(
              '(?<![\\w-])${RegExp.escape(name)}(?![\\w-])',
            ).hasMatch(_crates[from]!);
      });

  /// Whether a name in [from] can mean the declaration [to].
  bool sees(_File from, _Unit to) {
    final a = from.map.path, b = to.file.map.path;
    if (a == b || to.def == null) return true;
    if (to.file.lang == 'python') {
      return to.def!.kind == 'method' || _closure(a).contains(b);
    }
    if (to.file.lang != 'rust' || to.def!.kind == 'macro') return true;
    final home = _crate(b), other = _crate(a);
    if (home == null || other == null) return true;
    if (home != other) return to.public && _depends(other, home);
    if (!to.private) return true;
    // A private item is seen in its module and the modules below it.
    final dir = b.substring(0, b.lastIndexOf('/') + 1);
    final stem = b.substring(dir.length, b.length - '.rs'.length);
    final below = const {'mod', 'lib', 'main'}.contains(stem)
        ? dir
        : '$dir$stem/';
    return a.startsWith(below);
  }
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
          'unused' when deadFiles[f.path]?.group == 'script' =>
            'nothing calls it',
          'testOnly' when deadFiles[f.path]?.group == 'script' =>
            'only tests call it',
          'unused' => 'no file imports it',
          'testOnly' => 'only tests import it',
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
              why: decls.containsKey('${f.path}#${d.line}')
                  ? '${d.kind}, line ${d.line}'
                  : null,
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
