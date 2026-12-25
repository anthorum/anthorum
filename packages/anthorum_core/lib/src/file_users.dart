// Which files really use a file (FAST.49): through `part` files and through
// libraries that only export it, where the plain import list stops one step
// too early. Works on names, not types.

import 'call_sites.dart';
import 'dead_code.dart' show isTestPath;
import 'dart_members.dart';
import 'repo_map.dart';

final _word = RegExp(r'[A-Za-z_$][\w$]*');

/// Where a user of a file counts: `tests`, `tools` or `app`.
String userKind(String path) => isTestPath(path)
    ? 'tests'
    : RegExp(r'^(packages/[^/]+/)?(tool|scripts)/').hasMatch(path)
    ? 'tools'
    : 'app';

/// Answers [of] for the files of one map; [text] gives a file's source. Without
/// it, the names the map keeps of each file decide.
class FileUsers {
  FileUsers(RepoMap map, [this.text])
    : _files = {for (final f in map.files) f.path: f} {
    for (final f in map.files) {
      for (final target in f.imports) {
        (_importers[target] ??= []).add(f.path);
      }
      for (final part in f.parts) {
        _library[part] = f.path;
      }
    }
  }
  final String? Function(String path)? text;
  final Map<String, RepoFile> _files;
  final _importers = <String, List<String>>{};
  final _library = <String, String>{};
  final _words = <String, Set<String>>{};

  /// The files that use [path], sorted. An importer of the file itself counts;
  /// one that only gets it through a library or an export counts when its code
  /// names something the file declares.
  List<String> of(String path) {
    final file = _files[path];
    if (file == null) return const [];
    final library = _libraryOf(path);
    final names = _names(file);
    final out = <String>{};
    bool uses(String p) => _wordsOf(p).any(names.contains);
    List<String> whole(String p) => [p, ...?_files[p]?.parts];

    final barrels = <String>{};
    void through(String target, {required bool direct}) {
      for (final user in _importers[target] ?? const <String>[]) {
        final from = _files[user]!;
        if (from.parts.contains(target)) continue; // its own library
        if (from.exports.contains(target) && barrels.add(user)) {
          through(_libraryOf(user), direct: false);
        }
        final naming = whole(user).where(uses).toList();
        if (naming.isNotEmpty) {
          out.addAll(naming);
        } else if (direct && !from.exports.contains(target)) {
          out.add(user);
        }
      }
    }

    if (library != path || file.parts.isNotEmpty) {
      out.addAll(whole(library).where(uses));
    }
    through(library, direct: library == path);
    if (path.contains('/')) {
      // A Go package or another import of a whole folder.
      final folder = path.substring(0, path.lastIndexOf('/') + 1);
      out.addAll((_importers[folder] ?? const []).where(uses));
    }
    return (out..remove(path)).toList()..sort();
  }

  String _libraryOf(String path) {
    final seen = {path};
    var at = path;
    while (_library[at] != null && seen.add(_library[at]!)) {
      at = _library[at]!;
    }
    return at;
  }

  Set<String> _names(RepoFile file) => {
    for (final d in file.defs)
      if (d.kind != 'heading') d.name.split(RegExp(r'\.|::')).last,
    // A member of an extension is used without naming the extension.
    ...extensionMembers(file),
  };

  Set<String> _wordsOf(String path) => _words[path] ??= () {
    final file = _files[path];
    if (text == null) {
      return {
        for (final c in [...?file?.calls, ...?file?.uses, ...?file?.reads])
          ...c.name.split('.'),
      };
    }
    final lang = file?.lang ?? '';
    final source = text!(path) ?? '';
    final strings = StringBuffer();
    final code = switch (lang) {
      'dart' => dartCodeAndStrings(source, strings),
      _ when isCodeLang(lang) => maskCode(lang, source, strings),
      _ => source,
    };
    return {for (final m in _word.allMatches(code)) m[0]!};
  }();
}
