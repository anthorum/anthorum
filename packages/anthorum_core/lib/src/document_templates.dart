import 'dart:convert';

import 'typst_projects.dart';
import 'settings_file.dart';
import 'storage.dart';
import 'values.dart' show slugify;
import 'write_turns.dart';

/// Folder of document templates in a vault (DV.2): `templates/<name>/`, one
/// folder per institution or kind (IADE dissertation in `templates/iade/`).
/// An extension pack ships its own the same way, as `templates/<pack id>/`,
/// installed and removed with the pack. Outside the note roots: a template's
/// `.typ` files are never notes.
const templatesDir = 'templates';

/// `templates/<name>/template.json`: what a New document copies.
class DocumentTemplate {
  const DocumentTemplate({
    required this.folder,
    required this.name,
    required this.main,
    this.description = '',
    this.style,
    this.bibliography,
  });

  /// Vault path of the template folder, e.g. `templates/iade`.
  final String folder;
  final String name, description;

  /// Main file relative to the folder, e.g. `main.typ`.
  final String main;
  final String? style, bibliography;

  static DocumentTemplate? fromJson(String folder, Object? json) {
    if (json is! Map) return null;
    final name = json['name'], main = json['main'];
    if (name is! String || name.trim().isEmpty) return null;
    if (main is! String || !main.endsWith('.typ') || !_safeRelative(main)) {
      return null;
    }
    String? text(String key) {
      final value = json[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    final bibliography = text('bibliography');
    return DocumentTemplate(
      folder: folder,
      name: name.trim(),
      main: main,
      description: text('description') ?? '',
      style: text('style'),
      bibliography: bibliography != null && _safeRelative(bibliography)
          ? bibliography
          : null,
    );
  }
}

bool _safeRelative(String path) {
  final segments = path.split('/');
  return path.isNotEmpty &&
      !path.startsWith('/') &&
      segments.every((s) => s.isNotEmpty && s != '.' && s != '..');
}

/// Every readable template under [templatesDir], by name. [onUnread] is told of
/// the others.
Future<List<DocumentTemplate>> listDocumentTemplates(
  VaultStorage storage, {
  void Function()? onUnread,
}) async {
  if (!await storage.exists(templatesDir)) return const [];
  final result = <DocumentTemplate>[];
  for (final entry in await storage.list(path: templatesDir)) {
    if (!entry.isDirectory) continue;
    final path = '${entry.path}/template.json';
    if (!await storage.exists(path)) continue;
    try {
      final template = DocumentTemplate.fromJson(
        entry.path,
        jsonDecode(await storage.readText(path)),
      );
      if (template == null) {
        onUnread?.call();
      } else {
        result.add(template);
      }
    } catch (_) {
      onUnread?.call();
      // A broken template is left out; the others still show.
    }
  }
  result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return result;
}

/// The main file of the template that [addStarterTemplate] writes.
const starterTemplateMain = '''
#set document(title: "Title of the document")
#set page(numbering: "1")
#set par(justify: true)
#set heading(numbering: "1.1")

#align(center)[
  #text(20pt, weight: "bold")[Title of the document]

  Your name
]

#outline()

= Introduction

What this document is about.

= Main part

Your work, in as many headings as it needs.

= Conclusion

What you found.
''';

/// Writes a first template, "Simple report", into a folder of its own under
/// [templatesDir]. What is there stays as it is.
Future<DocumentTemplate> addStarterTemplate(VaultStorage storage) =>
    inWriteTurn(storage, templatesDir, () async {
      var folder = '$templatesDir/simple-report';
      for (var n = 2; await storage.exists(folder); n++) {
        folder = '$templatesDir/simple-report-$n';
      }
      await storage.createDirectory(templatesDir);
      await storage.createDirectory(folder);
      // The list reads template.json: it comes last, when the rest is there.
      await storage.writeText('$folder/main.typ', starterTemplateMain);
      const json = {
        'name': 'Simple report',
        'main': 'main.typ',
        'description': 'Title, contents and three parts',
      };
      await storage.writeText(
        '$folder/template.json',
        '${const JsonEncoder.withIndent('  ').convert(json)}\n',
      );
      return DocumentTemplate.fromJson(folder, json)!;
    });

/// Files of [folder] (recursive), as paths relative to it.
Future<List<String>> _filesUnder(VaultStorage storage, String folder) async {
  final out = <String>[];
  Future<void> walk(String dir) async {
    for (final entry in await storage.list(path: dir)) {
      if (entry.isDirectory) {
        await walk(entry.path);
      } else {
        out.add(entry.path.substring(folder.length + 1));
      }
    }
  }

  await walk(folder);
  out.sort();
  return out;
}

/// A folder-safe slug for a document name: `Final report` -> `final-report`.
/// Letters of every script stay: `Мой отчёт` -> `мой-отчёт`.
String documentSlug(String name) =>
    slugify(name, anyScript: true, fallback: 'document');

/// New document from [template]: copies the template folder (without
/// `template.json`) into `projects/<slug>/` and adds a Document entry to the
/// projects manifest. Throws [StateError] when that folder already exists.
Future<TypstProject> createDocumentFromTemplate(
  VaultStorage storage,
  DocumentTemplate template, {
  required String name,
  String? deadline,
}) =>
    // One at a time: the list of documents gets each of them, and a failed one
    // takes only its own files away again.
    inWriteTurn(
      storage,
      kTypstProjectsPath,
      () => _createDocument(storage, template, name, deadline),
    );

Future<TypstProject> _createDocument(
  VaultStorage storage,
  DocumentTemplate template,
  String name,
  String? deadline,
) async {
  final root = 'projects/${documentSlug(name)}';
  if (!isSafeVaultPath(root)) throw StateError('Not a usable name: $name');
  if (await storage.exists(root)) {
    throw StateError('$root already exists');
  }
  // Read before anything is copied. The other entries go back as they are,
  // also the ones this version can't use.
  final listed = await readSettingsJson(storage, kTypstProjectsPath);
  if (listed is! List?) throw UnreadableSettings(storage, kTypstProjectsPath);
  final files = await _filesUnder(storage, template.folder);
  final made = <String>[];
  try {
    for (final rel in files) {
      if (rel == 'template.json') continue;
      final target = '$root/$rel';
      await storage.createDirectory(
        target.substring(0, target.lastIndexOf('/')),
      );
      made.add(target);
      await storage.writeBytes(
        target,
        await storage.readBytes('${template.folder}/$rel'),
      );
    }
    return await _listDocument(storage, template, root, name, deadline, listed);
  } catch (_) {
    // Half a document would refuse the next try with this name.
    try {
      for (final path in made) {
        if (await storage.exists(path)) await storage.delete(path);
      }
      final folders = {
        for (final path in [...made, '$root/'])
          for (
            var at = path.lastIndexOf('/');
            at >= root.length;
            at = path.lastIndexOf('/', at - 1)
          )
            path.substring(0, at),
      }.toList()..sort((a, b) => b.length.compareTo(a.length));
      for (final folder in folders) {
        await storage.deleteEmptyDirectory(folder);
      }
    } on Object {
      // What stays is a copy of the template; the first failure is told.
    }
    rethrow;
  }
}

Future<TypstProject> _listDocument(
  VaultStorage storage,
  DocumentTemplate template,
  String root,
  String name,
  String? deadline,
  List? listed,
) async {
  final project = TypstProject(
    root: root,
    main: template.main,
    name: name.trim(),
    style: template.style,
    bibliography: template.bibliography,
    template: template.folder,
    deadline: deadline,
  );
  await storage.createDirectory('_system/settings');
  await storage.writeText(
    kTypstProjectsPath,
    const JsonEncoder.withIndent('  ').convert([...?listed, project.toJson()]),
  );
  return project;
}

/// What a Final build checks about citations (DV.3): keys cited in the text
/// with no bibliography entry, and entries never cited.
class CiteCheck {
  const CiteCheck({required this.missing, required this.unused});

  final List<String> missing, unused;

  bool get ok => missing.isEmpty;
}

final _labelDef = RegExp(r'<([A-Za-z0-9_:.\-]+)>');
final _atRef = RegExp(
  r'(?<![\w.@/])@([A-Za-z0-9_][A-Za-z0-9_:.\-]*[A-Za-z0-9_]|[A-Za-z0-9_])',
);
final _citeCall = RegExp(r'#cite\(\s*<([A-Za-z0-9_:.\-]+)>');
final _lineComment = RegExp(r'(?<!:)//[^\n]*');
final _blockComment = RegExp(r'/\*.*?\*/', dotAll: true);
final _rawBlock = RegExp(r'```.*?```', dotAll: true);
final _inlineRaw = RegExp(r'`[^`\n]*`');

/// [source] without comments and raw blocks. The `//` of a web address is no
/// comment. Inline raw text stays unless [inlineRaw] is false.
String typstProse(String source, {bool inlineRaw = true}) {
  var text = source.replaceAll(_blockComment, ' ').replaceAll(_rawBlock, ' ');
  if (!inlineRaw) text = text.replaceAll(_inlineRaw, ' ');
  return text.replaceAll(_lineComment, ' ');
}

/// The citation keys [sources] (Typst files) refer to with `@key` or
/// `#cite(<key>)`, leaving out references to labels the sources define
/// (`@fig:map` for `<fig:map>`).
Set<String> citedKeys(Iterable<String> sources) {
  final labels = <String>{}, refs = <String>{};
  for (final raw in sources) {
    final source = typstProse(raw, inlineRaw: false);
    for (final m in _citeCall.allMatches(source)) {
      refs.add(m[1]!);
    }
    final withoutCites = source.replaceAll(_citeCall, ' ');
    for (final m in _labelDef.allMatches(withoutCites)) {
      labels.add(m[1]!);
    }
    for (final m in _atRef.allMatches(withoutCites)) {
      refs.add(m[1]!);
    }
  }
  return refs.difference(labels);
}

/// Compares the keys [sources] cite with [bibKeys].
CiteCheck checkCitations(Iterable<String> sources, Set<String> bibKeys) {
  final cited = citedKeys(sources);
  return CiteCheck(
    missing: (cited.difference(bibKeys).toList()..sort()),
    unused: (bibKeys.difference(cited).toList()..sort()),
  );
}
