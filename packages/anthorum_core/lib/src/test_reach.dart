// Which tests a change reaches (FAST.10): reverse reachability over the repo
// map's file imports, so a session runs only those before pushing. CI still
// runs everything. When unsure the answer is "all".

import 'repo_map.dart';

/// Either [all] (the reason to run every test) or [tests] (repository paths).
typedef TestReach = ({String? all, List<String> tests});

final _dartPath = RegExp(r'^(packages/[^/]+/)?(lib|test)/.+\.dart$');
final _testFile = RegExp(r'^(packages/[^/]+/)?test/.+_test\.dart$');
final _generated = RegExp(
  r'(\.g|\.freezed)\.dart$|frb_generated|_config\.dart$',
);

// A string in a test that names a source file or folder: the test reads it
// from disk or starts it (`dart run bin/anthorum.dart`), with no import.
final _sourceString = RegExp(
  r'''['"](?:\$\{[^}'"\n]*\}/|\$\w+/)?((?:\.\./)*(?:packages/\w+/)?'''
  r'''(?:lib|bin|test|tool)(?:/[\w.-]+)*)/?['"]''',
);

// What stands before a folder that a test lists: `Directory(` or a `for` list.
final _lists = RegExp(r'(?:Directory\(|\bin \[[^\]\n]*)\s*$');

/// The paths that need no tests: `TEXT` in `tool/ci_scope.py`, the one list CI
/// uses. Empty when [python] has no such tuple.
List<String> ciTextPaths(String python) {
  final block = RegExp(
    r'^TEXT = \(([\s\S]*?)^\)',
    multiLine: true,
  ).firstMatch(python)?.group(1);
  return [
    for (final m in RegExp('"([^"]+)"').allMatches(block ?? '')) m.group(1)!,
  ];
}

/// The test files that [changed] (repository paths) reach in [map].
/// [testSources] is the text of the Dart files under the `test/` folders, for
/// what they read by path. A path starting with one of [textOnly] is skipped.
TestReach testsReaching(
  RepoMap map,
  Iterable<String> changed, {
  required Map<String, String> testSources,
  List<String> textOnly = const [],
}) {
  final files = {for (final f in map.files) f.path: f};
  // file -> the files that import, export, `part` or name it.
  final users = <String, Set<String>>{};
  for (final f in map.files) {
    for (final target in f.imports) {
      (users[target] ??= {}).add(f.path);
    }
  }
  final folderReaders = <String, Set<String>>{};
  testSources.forEach((path, text) {
    final package = RegExp(r'^packages/[^/]+/').stringMatch(path) ?? '';
    for (final m in _sourceString.allMatches(text)) {
      for (final base in [package, '']) {
        final named = _normalize('$base${m.group(1)}');
        if (files.containsKey(named)) {
          (users[named] ??= {}).add(path);
          break;
        }
        // A folder counts only where the test lists it: 'test' and 'lib' are
        // also ordinary words.
        if (_lists.hasMatch(text.substring(0, m.start)) &&
            files.keys.any((p) => p.startsWith('$named/'))) {
          (folderReaders['$named/'] ??= {}).add(path);
          break;
        }
      }
    }
  });

  TestReach all(String why) => (all: why, tests: const []);
  final queue = <String>[];
  for (final path in changed) {
    if (textOnly.any(path.startsWith)) continue;
    if (!_dartPath.hasMatch(path)) {
      return all('$path is not Dart in lib/ or test/');
    }
    final file = files[path];
    if (file == null) return all('$path is not in the map (deleted?)');
    if (file.lang != 'dart' || _generated.hasMatch(path)) {
      return all('$path is generated or test configuration');
    }
    if (!_testFile.hasMatch(path) && (users[path] ?? const {}).isEmpty) {
      return all('nothing in the map imports $path');
    }
    queue.add(path);
    for (final e in folderReaders.entries) {
      if (path.startsWith(e.key)) queue.addAll(e.value);
    }
  }
  final seen = queue.toSet();
  for (var i = 0; i < queue.length; i++) {
    for (final user in users[queue[i]] ?? const <String>{}) {
      if (seen.add(user)) queue.add(user);
    }
  }
  return (
    all: null,
    tests: [
      for (final p in seen)
        if (_testFile.hasMatch(p)) p,
    ]..sort(),
  );
}

String _normalize(String path) {
  final out = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..' && out.isNotEmpty) {
      out.removeLast();
    } else {
      out.add(part);
    }
  }
  return out.join('/');
}
