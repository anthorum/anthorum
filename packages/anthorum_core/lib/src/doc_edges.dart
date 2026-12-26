// What a Markdown or Typst file says of other files (FAST.56): the paths it
// names, and those that lead nowhere. From the text alone.

/// A path in a document as it is [written] there, at [line], and the files it
/// means: none when it leads nowhere.
typedef DocPath = ({String written, int line, List<String> files});

const docLangs = {'markdown', 'typst', 'rst'};

/// A record of what was done: the paths in it were right on their day.
final historyFile = RegExp(
  r'(^|/)(changelog|history|news)\b|\d{4}-\d\d-\d\d|(^|/)(plans|archive)/',
  caseSensitive: false,
);

final _span = RegExp(
  r'`([^`\n]+)`' // code
  r'''|\]\(\s*<?([^()\s>"']+)''' // [text](target)
  r'|#(?:link|image|read|include|import|bibliography)\s*\(?\s*"([^"\n]+)"',
);
final _path = RegExp(
  r'(?<![\w@:/.$~{<*%-])(?:\.{1,2}/)*[\w.@+-]+(?:/[\w.@+-]+)*/?',
);
final _ending = RegExp(r'\.[A-Za-z]\w{0,11}$');
final _scheme = RegExp(r'^(?:[a-z][a-z0-9+.-]*:|#|//)', caseSensitive: false);

/// The files of one checkout, for [DocPaths.of].
class DocPaths {
  DocPaths(Iterable<String> paths) {
    for (final p in paths) {
      _files.add(p);
      (_byName[p.split('/').last] ??= []).add(p);
      for (var i = p.indexOf('/'); i >= 0; i = p.indexOf('/', i + 1)) {
        _folders.add(p.substring(0, i));
      }
    }
  }
  final _files = <String>{}, _folders = <String>{};
  final _byName = <String, List<String>>{};

  /// The paths the document [from] names in code, links and Typst calls. A bare
  /// name counts when one file has it. A path counts as broken when it is the
  /// target of a link, or has a file ending and starts in a folder of the
  /// repository; what git ignores looks the same here.
  List<DocPath> of(String from, String text) {
    final out = <DocPath>[];
    final seen = <String>{};
    final dir = from.contains('/')
        ? from.substring(0, from.lastIndexOf('/'))
        : '';
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      void take(String written, {required bool link}) {
        var path = written.split('#').first.split('?').first;
        path = path.replaceFirst(RegExp(r':\d+(?:-\d+)?$'), '');
        path = path.replaceFirst(RegExp(r'[.,;:]+$'), '');
        if (link) path = _percent.hasMatch(path) ? Uri.decodeFull(path) : path;
        if (path.endsWith('/')) path = path.substring(0, path.length - 1);
        if (path.isEmpty || path == '.' || path == '..') return;
        if (!seen.add('$link $path')) return;
        final beside = _join(dir, path);
        final root = path.startsWith('/') ? path.substring(1) : _join('', path);
        for (final p in [
          if (link) ...[beside, root] else ...[root, beside],
        ]) {
          if (p == null) continue;
          if (_files.contains(p)) {
            if (p != from) out.add((written: path, line: i + 1, files: [p]));
            return;
          }
          if (_folders.contains(p)) return;
        }
        if (link) {
          final page = _page(from, path);
          if (page != null) {
            if (page.isNotEmpty && page != from) {
              out.add((written: path, line: i + 1, files: [page]));
            }
            return;
          }
        }
        if (!link && !path.contains('/')) {
          final named = _byName[path];
          if (named?.length == 1 && named!.single != from) {
            out.add((written: path, line: i + 1, files: named));
          }
          return;
        }
        // `src/x.dart` of a package: the end of one path.
        final ends = [
          for (final p in _byName[path.split('/').last] ?? const <String>[])
            if (p.endsWith('/$path')) p,
        ];
        if (ends.length == 1) {
          out.add((written: path, line: i + 1, files: ends));
          return;
        }
        if (ends.isNotEmpty) return;
        // Typst's `/` is the root of its project, such as a vault.
        if (path.startsWith('/')) return;
        // `a.mp3` stands for any file; a vault brings its own packages.
        if (_example.hasMatch(path)) return;
        if (from.endsWith('.typ') && _vaultPackage.hasMatch(path)) return;
        final sure =
            link ||
            _ending.hasMatch(path) && _folders.contains(path.split('/').first);
        if (sure) {
          out.add((written: path, line: i + 1, files: const []));
        }
      }

      for (final m in _span.allMatches(lines[i])) {
        if (m[1] case final code?) {
          // A pattern or a placeholder is no path.
          for (final word in code.split(RegExp(r'\s+'))) {
            if (RegExp(r'[<>*{}$…|\\]|NNNN|YYYY|XXX|\.\.\.').hasMatch(word)) {
              continue;
            }
            if (_scheme.hasMatch(word)) continue;
            for (final p in _path.allMatches(word)) {
              take(p[0]!, link: false);
            }
          }
        } else {
          final target = m[2] ?? m[3]!;
          if (_scheme.hasMatch(target) || target.startsWith('@')) continue;
          if (m[2] != null && !target.contains(RegExp(r'[./]'))) continue;
          if (RegExp(r'[<>*{}$…]').hasMatch(target)) continue;
          take(target, link: true);
        }
      }
    }
    return out;
  }

  /// The page a link on the Hugo page [from] means: links there go from the
  /// page's own address (`make.md` is `make/`). Empty for a feed Hugo writes,
  /// null when there is no such page.
  String? _page(String from, String link) {
    final at = from.indexOf('content/');
    if (at < 0 || !from.endsWith('.md')) return null;
    final site = from.substring(0, at);
    if (!_files.contains('${site}hugo.toml')) return null;
    final address = from.replaceFirst(RegExp(r'(?:/_?index)?\.md$'), '');
    final to = _join(address, link);
    if (to == null || !'$to/'.startsWith('${site}content/')) return null;
    if (to.endsWith('/index.xml')) {
      return _folders.contains(to.substring(0, to.length - 10)) ? '' : null;
    }
    for (final p in ['$to.md', '$to/_index.md', '$to/index.md']) {
      if (_files.contains(p)) return p;
    }
    // A page mounted from another folder keeps its name.
    final named = _byName['${to.split('/').last}.md'];
    return named?.length == 1 ? named!.single : null;
  }
}

final _example = RegExp(r'(?:^|/)[a-z]\.\w+(?:\.\w+)?$');
final _vaultPackage = RegExp(r'^packages/[\w-]+/\d+\.\d+\.\d+/');
final _percent = RegExp(r'^(?:[^%]|%[0-9A-Fa-f]{2})*$');

/// [path] seen from the folder [dir], or null when it leaves the repository.
String? _join(String dir, String path) {
  if (path.startsWith('/')) return path.substring(1);
  final out = dir.isEmpty ? <String>[] : dir.split('/');
  for (final part in path.split('/')) {
    if (part == '..') {
      if (out.isEmpty) return null;
      out.removeLast();
    } else if (part != '.' && part.isNotEmpty) {
      out.add(part);
    }
  }
  return out.join('/');
}

final _typstImport = RegExp(
  r'^[ \t]*#(?:import|include)[ \t]*\(?[ \t]*"([^"\n]+)"',
  multiLine: true,
);

/// The `#import` and `#include` targets of the Typst file [from]: repository
/// paths, and packages (`@preview/name`).
({List<String> files, List<String> packages}) typstImports(
  String from,
  String text,
) {
  final dir = from.contains('/')
      ? from.substring(0, from.lastIndexOf('/'))
      : '';
  final files = <String>[], packages = <String>[];
  for (final m in _typstImport.allMatches(text)) {
    if (m[1]!.startsWith('@')) {
      packages.add(m[1]!.split(':').first);
    } else if (_join(dir, m[1]!) case final path?) {
      files.add(path);
    }
  }
  return (files: files, packages: packages);
}
