// What a file runs or names without importing it: scripts (the repo map's
// `runs`, and `--dead` in dead_code.dart), Python modules found by name and
// Rust paths written at a call. Read from the text alone. It must not import
// repo_map.dart or dead_code.dart, which both use it.

import 'call_sites.dart';

/// The files the file [from] runs or names: build files and settings, shell
/// and PowerShell, and the strings of Python and Dart that start processes.
/// Documents run nothing. [dartCode] masks Dart and writes out its strings.
List<String> scriptRuns(
  ScriptPaths paths,
  String from,
  String lang,
  String text, {
  required String Function(String text, StringSink strings) dartCode,
}) {
  final strings = StringBuffer();
  final String says;
  switch (lang) {
    case 'shell' || 'powershell':
      final code = maskCode(lang, text, strings);
      says = '$strings\n$code';
    // Most files start nothing: masking them is the slow part.
    case 'python' when !_pythonRuns.hasMatch(text):
    case 'dart' when !_dartRuns.hasMatch(text):
      return [];
    case 'python':
      final code = maskCode(lang, text, strings);
      says = _pythonRuns.hasMatch(code) ? '$strings' : '';
    case 'dart':
      final code = dartCode(text.replaceAll(dartDirective, ''), strings);
      says = _dartRuns.hasMatch(code) ? '$strings' : '';
    default:
      says = callsScripts(from, lang) ? uncommented(text) : '';
  }
  return (paths.namedIn(says, from)..remove(from)).toList()..sort();
}

final _pythonRuns = RegExp(
  r'\b(?:subprocess|Popen|runpy|os\.(?:system|popen|exec\w+|spawn\w+))\b',
);
final _dartRuns = RegExp(r'\bProcess\.(?:run|runSync|start)\b');

final _sysPath = RegExp(
  r'^[ \t]*sys\.path\.(?:insert|append)\(',
  multiLine: true,
);

/// The file of the Python module [dotted] found by its name, for the file
/// [from] with the source [text]: the only one in its folder or above, or,
/// when it changes `sys.path`, the only one anywhere. [byName] is file name to
/// paths.
String? pythonModuleByName(
  Map<String, List<String>> byName,
  String from,
  String text,
  String dotted,
) {
  final rel = dotted.replaceAll('.', '/');
  final found = <(String, String)>[]; // the folder it is imported from, path
  for (final tail in ['$rel.py', '$rel/__init__.py']) {
    for (final p in byName[tail.split('/').last] ?? const <String>[]) {
      if (p != tail && !p.endsWith('/$tail')) continue;
      found.add((p.substring(0, p.length - tail.length), p));
    }
  }
  final near = [
    for (final (root, p) in found)
      if (from.startsWith(root)) p,
  ];
  if (near.length == 1) return near.single;
  return found.length == 1 && _sysPath.hasMatch(text) ? found.single.$2 : null;
}

final _rustPathMod = RegExp(
  r'^[ \t]*#\[\s*path\s*=\s*"([^"]+)"\s*\]\s*(?:#\[[^\]]*\]\s*)*'
  r'(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;',
  multiLine: true,
);

/// `#[path = "../x.rs"] mod x;`: the module name to the path as written.
Map<String, String> rustPathModules(String text) => {
  for (final m in _rustPathMod.allMatches(text)) m[2]!: m[1]!,
};

final _rustPubUse = RegExp(
  r'^[ \t]*pub(?:\([^)]*\))?\s+use\s+([^;]+);',
  multiLine: true,
);
final _rustInlineMod = RegExp(r'\bmod\s+\w+\s*\{|[{}]');

/// Which file a Rust path such as `super::f` or `other_crate::f` means.
class RustPaths {
  RustPaths({
    required this.files,
    required this.crates,
    required this.crateNames,
    required this.texts,
    required this.declares,
    required this.usePaths,
  });
  final Set<String> files;

  /// Folders of crates, and crate names to their folders.
  final List<String> crates;
  final Map<String, String> crateNames;
  final Map<String, String?> texts;
  final bool Function(String path, String name) declares;

  /// The paths of one `use` tree.
  final List<List<String>> Function(String tree) usePaths;
  final _inline = <String, List<int>>{};

  /// The file that declares [name], written as `path::name` at [line] of
  /// [from]; null when [path] does not start at `crate`, `self`, `super` or a
  /// crate of the repository, or nothing there declares it.
  String? target(String from, int line, List<String> path, String name) {
    if (path.isEmpty) return null;
    if (!const {'crate', 'self', 'super'}.contains(path.first) &&
        !crateNames.containsKey(path.first)) {
      return null;
    }
    // Inside `mod tests {`, the first `super` is still this file.
    final depth = (_inline[from] ??= _depths(texts[from]!))[line - 1];
    return _find(from, path, name, depth, {});
  }

  /// How many inline modules are open on each line.
  List<int> _depths(String text) {
    final open = <bool>[], out = <int>[];
    var now = 0;
    for (final line in maskCode('rust', text, StringBuffer()).split('\n')) {
      var most = now;
      for (final m in _rustInlineMod.allMatches(line)) {
        if (m[0] == '}') {
          if (open.isNotEmpty && open.removeLast()) now--;
        } else {
          open.add(m[0]!.length > 1);
          if (open.last && ++now > most) most = now;
        }
      }
      out.add(most);
    }
    return out;
  }

  String? _find(
    String from,
    List<String> path,
    String name,
    int depth,
    Set<String> seen,
  ) {
    final file = _module(from, path, depth);
    if (file == null || !seen.add(file)) return null;
    if (declares(file, name)) return file;
    // Or one it hands on: `pub use a::name;`, `pub use a::*;`.
    for (final m in _rustPubUse.allMatches(texts[file] ?? '')) {
      for (final used in usePaths(m[1]!)) {
        final glob = m[1]!.contains('*');
        if (used.last != name && !glob) continue;
        final module = used.last == name
            ? used.sublist(0, used.length - 1)
            : used;
        final hit = _find(file, module, name, 0, seen);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  /// The file of the module [path], as written in [from].
  String? _module(String from, List<String> path, int depth) {
    if (path.isEmpty) return from;
    String join(String dir, String rel) => dir.isEmpty ? rel : '$dir/$rel';
    String parent(String p) =>
        p.contains('/') ? p.substring(0, p.lastIndexOf('/')) : '';
    final stem = from.split('/').last.replaceFirst(RegExp(r'\.rs$'), '');
    var base = const {'mod', 'lib', 'main'}.contains(stem)
        ? parent(from)
        : join(parent(from), stem);
    var rest = path;
    var here = false, root = false;
    if (path.first == 'crate') {
      final home = crates
          .where((c) => c.isEmpty || from.startsWith('$c/'))
          .fold<String?>(
            null,
            (best, c) => best == null || c.length > best.length ? c : best,
          );
      if (home == null) return null;
      base = join(home, 'src');
      rest = path.sublist(1);
      root = true;
    } else if (crateNames[path.first] case final folder?) {
      base = join(folder, 'src');
      rest = path.sublist(1);
      root = true;
    } else {
      here = true;
      while (rest.isNotEmpty &&
          (rest.first == 'super' || rest.first == 'self')) {
        if (rest.first == 'super') {
          if (depth > 0) {
            depth--;
          } else {
            base = parent(base);
            here = false;
          }
        }
        rest = rest.sublist(1);
      }
    }
    if (here && rest.isEmpty) return from;
    final at = join(base, rest.join('/'));
    return [
      if (rest.isNotEmpty) ...['$at.rs', '$at/mod.rs'],
      if (rest.isEmpty && !root) ...['$base.rs', '$base/mod.rs'],
      if (rest.isEmpty && stem == 'main') '$base/main.rs',
      if (rest.isEmpty) ...['$base/lib.rs', '$base/main.rs'],
    ].where(files.contains).firstOrNull;
  }
}

/// Files other than code that can run a script: settings, workflows, build
/// files. JSON is mostly data, so only manifests and settings in dot folders.
bool callsScripts(String path, String lang) {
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
class ScriptPaths {
  ScriptPaths(Iterable<String> paths) {
    for (final p in paths) {
      (_byName[p.split('/').last] ??= []).add(p);
    }
  }
  final _byName = <String, List<String>>{};

  /// Whether no other file has the name of [path].
  bool single(String path) => _byName[path.split('/').last]?.length == 1;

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
String uncommented(String text) =>
    text.replaceAll(RegExp(r'^\s*(?:#(?!!)|//|<!--).*$', multiLine: true), '');

/// Dart import, export and part lines.
final dartDirective = RegExp(
  r'''^(?:import|export|part)\s+(?:of\s+)?[^;]*;''',
  multiLine: true,
);
