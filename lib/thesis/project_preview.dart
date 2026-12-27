import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show TypstProject, VaultStorage, withMermaidDrawings;
import 'package:anthorum_core/values.dart'
    show typstString, unescapeTypstString;

import 'project_build.dart';

final _include = RegExp(
  r'^[ \t]*#include\s+"((?:\\.|[^"\\])+)"[ \t]*\r?\n?',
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
      .any((match) => unescapeTypstString(match.group(1)!) == rel);
  if (!included && !rel.split('/').contains('chapters')) return mainSource;
  var source = mainSource.replaceAllMapped(
    _include,
    (match) =>
        unescapeTypstString(match.group(1)!) == rel ? match.group(0)! : '',
  );
  if (!included) {
    final at = source.indexOf(
      RegExp(r'^[ \t]*#bibliography\(', multiLine: true),
    );
    final line = '#include ${typstString(rel)}\n\n';
    source = at < 0 ? '$source\n$line' : source.replaceRange(at, at, line);
  }
  return source;
}

/// Every file under [project]'s main directory that its sources can use,
/// keyed by its path relative to that directory (bare and with a leading `/`),
/// for a synchronous preview compile, with Mermaid diagrams drawn. Skips
/// `build/`, `.git/` and files over 4 MB.
Future<Map<String, Uint8List>> loadProjectFiles(
  VaultStorage storage,
  TypstProject project,
) async {
  final dir = projectDir(project);
  final files = <String, Uint8List>{};
  final sources = StringBuffer();
  Future<void> read(String rel) async {
    try {
      var bytes = await storage.readBytes('$dir/$rel');
      if (rel.endsWith('.typ')) {
        final source = utf8.decode(bytes);
        sources.write(source);
        bytes = utf8.encode(withMermaidDrawings(source));
      }
      files[rel] = bytes;
      files['/$rel'] = bytes;
    } catch (_) {
      // An unreadable file only costs what the preview needed from it.
    }
  }

  final others = <String>[];
  for (final entry in await storage.list(path: dir, recursive: true)) {
    if (entry.isDirectory || (entry.size ?? 0) > 4 * 1024 * 1024) continue;
    final rel = entry.path.substring(dir.length + 1);
    if (rel.split('/').any((s) => s == 'build' || s == '.git')) continue;
    rel.endsWith('.typ') ? await read(rel) : others.add(rel);
  }
  // Of the rest only what a source can mean: by its name, or by its folder
  // when the name is put together in the source.
  final text = '$sources';
  for (final rel in others) {
    final parts = rel.split('/');
    if (parts.length < 2 ||
        text.contains(parts.last) ||
        text.contains(parts[parts.length - 2])) {
      await read(rel);
    }
  }
  return files;
}
