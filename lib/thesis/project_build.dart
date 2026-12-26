import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show
        CiteCheck,
        TypstProject,
        VaultStorage,
        checkCitations,
        withMermaidDrawings;

import '../bibliography.dart' show bibtexKeys;

import '../report.dart';

/// The directory holding the project's main file: the compiler root, so
/// `template.typ`, `chapters/…` and `references.bib` resolve as on the CLI.
String projectDir(TypstProject project) {
  final main = '${project.root}/${project.main}';
  return main.substring(0, main.lastIndexOf('/'));
}

final _sharedFile = RegExp(r'^_system/(?:packages/|[^/]+\.typ$)');

/// The vault path of a file the compiler [requested] under [dir], or null
/// when it is empty or would leave the project. A Typst package and the page
/// helper that every page imports (`_system/anthorum.typ`) are read from the
/// vault's own `_system`, which all projects share.
String? projectFilePath(String dir, String requested) {
  final rel = requested.replaceFirst(RegExp(r'^/+'), '');
  final segments = rel.split('/');
  if (rel.isEmpty || segments.any((s) => s.isEmpty || s == '.' || s == '..')) {
    return null;
  }
  return _sharedFile.hasMatch(rel) ? rel : '$dir/$rel';
}

/// Compiles [project]'s main file (draft, or final with `final=true`), with
/// the Mermaid diagrams of every chapter drawn, and
/// writes `outputs/<name>/<name>-draft.pdf` / `-final.pdf`.
Future<({String path, Uint8List bytes, int pages})> buildTypstProject(
  VaultStorage storage,
  TypstProject project, {
  required bool finalBuild,
}) async {
  final dir = projectDir(project);
  final compiled = await compilePdfLoadingRequested(
    storage,
    withMermaidDrawings(
      await storage.readText('${project.root}/${project.main}'),
    ),
    prepare: withMermaidDrawings,
    inputs: {
      'final': '$finalBuild',
      // DV.3: the Document's style and bibliography, for templates that read
      // `sys.inputs.at("style", default: "apa")`.
      'style': ?project.style,
      'bibliography': ?project.bibliography,
    },
    resolve: (requested) =>
        projectFilePath(dir, requested) ??
        (throw StateError('outside the project')),
  );
  final name = project.root.split('/').last;
  final outDir = 'outputs/$name';
  if (!await storage.exists(outDir)) await storage.createDirectory(outDir);
  final path = '$outDir/$name-${finalBuild ? 'final' : 'draft'}.pdf';
  await storage.writeBytes(path, compiled.bytes);
  return (path: path, bytes: compiled.bytes, pages: compiled.pages);
}

/// Citation check of [project], shown once a Final build is open (DV.3): its `.typ`
/// files under the main file's folder against its bibliography. Null when
/// there is no bibliography to check against.
Future<CiteCheck?> checkProjectCitations(
  VaultStorage storage,
  TypstProject project,
) async {
  final dir = projectDir(project);
  final bib = '$dir/${project.bibliography ?? 'references.bib'}';
  if (!bib.endsWith('.bib') || !await storage.exists(bib)) return null;
  final sources = <String>[];
  Future<void> walk(String path) async {
    for (final entry in await storage.list(path: path)) {
      if (entry.isDirectory) {
        await walk(entry.path);
      } else if (entry.path.endsWith('.typ')) {
        sources.add(await storage.readText(entry.path));
      }
    }
  }

  await walk(dir);
  return checkCitations(sources, bibtexKeys(await storage.readText(bib)));
}

/// "2 citations have no entry: @a, @b" or null when every key is found.
String? citeCheckMessage(CiteCheck? check) {
  if (check == null || check.ok) return null;
  final n = check.missing.length;
  final shown = check.missing.take(3).map((k) => '@$k').join(', ');
  return '$n ${n == 1 ? 'citation has' : 'citations have'} no entry: '
      '$shown${n > 3 ? '…' : ''}';
}
