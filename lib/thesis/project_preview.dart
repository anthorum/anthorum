import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show TypstProject, VaultStorage, withMermaidDrawings;

import 'project_build.dart';

final _include = RegExp(
  r'^[ \t]*#include\s+"([^"]+)"[ \t]*\r?\n?',
  multiLine: true,
);

/// The project's [mainSource] narrowed to the file at [rel] (relative to the
/// main file's directory): every other `#include` line is dropped, so the
/// preview keeps the template, styles and bibliography but shows one
/// chapter. A chapter `main.typ` does not include yet is added before the
/// bibliography; any other file (the template, `main.typ`) previews the
/// whole project.
String projectPreviewSource(String mainSource, String rel) {
  final included = _include
      .allMatches(mainSource)
      .any((match) => match.group(1) == rel);
  if (!included && !rel.split('/').contains('chapters')) return mainSource;
  var source = mainSource.replaceAllMapped(
    _include,
    (match) => match.group(1) == rel ? match.group(0)! : '',
  );
  if (!included) {
    final at = source.indexOf(
      RegExp(r'^[ \t]*#bibliography\(', multiLine: true),
    );
    final line = '#include "$rel"\n\n';
    source = at < 0 ? '$source\n$line' : source.replaceRange(at, at, line);
  }
  return source;
}

/// Every file under [project]'s main directory, keyed by its path relative
/// to that directory (bare and with a leading `/`), for a synchronous
/// preview compile, with Mermaid diagrams drawn. Skips `build/`, `.git/` and files over 4 MB.
Future<Map<String, Uint8List>> loadProjectFiles(
  VaultStorage storage,
  TypstProject project,
) async {
  final dir = projectDir(project);
  final files = <String, Uint8List>{};
  for (final entry in await storage.list(path: dir, recursive: true)) {
    if (entry.isDirectory || (entry.size ?? 0) > 4 * 1024 * 1024) continue;
    final rel = entry.path.substring(dir.length + 1);
    if (rel.split('/').any((s) => s == 'build' || s == '.git')) continue;
    try {
      final read = await storage.readBytes(entry.path);
      final bytes = rel.endsWith('.typ')
          ? utf8.encode(withMermaidDrawings(utf8.decode(read)))
          : read;
      files[rel] = bytes;
      files['/$rel'] = bytes;
    } catch (_) {
      // An unreadable file only costs what the preview needed from it.
    }
  }
  return files;
}
