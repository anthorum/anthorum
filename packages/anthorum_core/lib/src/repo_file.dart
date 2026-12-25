// What the repo map keeps of one file.

class RepoDef {
  const RepoDef(this.kind, this.name, this.line);
  final String kind, name;
  final int line;
  List<Object> toJson() => [kind, name, line];
  factory RepoDef.fromJson(List<dynamic> json) =>
      RepoDef(json[0] as String, json[1] as String, json[2] as int);
}

/// A call from top-level declaration [from] to the name [name], first seen at
/// [line]. An empty [from] is a file's top level (Python scripts).
class RepoCall {
  const RepoCall(this.from, this.name, this.line, [this.to]);
  final String from, name;
  final int line;

  /// The file a written path names (`super::f`), when it says which.
  final String? to;
  List<Object> toJson() => [from, name, line, ?to];
  factory RepoCall.fromJson(List<dynamic> json) => RepoCall(
    json[0] as String,
    json[1] as String,
    json[2] as int,
    json.length > 3 ? json[3] as String : null,
  );
}

class RepoFile {
  RepoFile({
    required this.path,
    required this.lang,
    required this.lines,
    required this.area,
    this.defs = const [],
    this.imports = const [],
    this.runs = const [],
    this.external = const [],
    this.calls = const [],
    this.uses = const [],
    this.channels = const [],
    this.names = const [],
    this.exports = const [],
    this.parts = const [],
    this.members = const [],
    this.reads = const [],
    this.importedBy = 0,
    this.sha,
  });
  final String path, lang, area;
  final int lines;

  /// First 16 hex digits of the sha1 of the file's bytes; null in maps built
  /// before rules 3.
  final String? sha;
  final List<RepoDef> defs;

  /// Repository paths this file imports; a path ending in `/` is a folder
  /// (a Go package).
  final List<String> imports;

  /// Repository paths this file runs or names (rules 8).
  List<String> runs;

  /// Packages from outside the repository.
  final List<String> external;
  List<RepoCall> calls;

  /// Types of this repository each top-level declaration names outside a
  /// call (parameter, field, return, generic, `extends`/`implements`/`with`,
  /// `is`/`as`), one per (declaration, type) at its first line (rules 5).
  List<RepoCall> uses;

  /// Platform channel sends (rules 8): `from` is the handling file, `name` why.
  List<RepoCall> channels;

  /// The files a document names, `name` each, at its first line (rules 8).
  List<RepoCall> names;
  final List<String> exports, parts;

  /// Members of the Dart types in [defs], named `Type.member` (rules 8).
  List<RepoDef> members;

  /// Uses that are neither in [calls] nor in [uses] (rules 8), see
  /// [dartReads]; a member of an object is named `.member`.
  List<RepoCall> reads;
  int importedBy;

  /// Declarations worth naming first: public names (no leading `_`) before
  /// private ones, headings left out, each group in line order.
  List<RepoDef> get mainDefs {
    final named = defs.where((d) => d.kind != 'heading');
    return [
      ...named.where((d) => !d.name.startsWith('_')),
      ...named.where((d) => d.name.startsWith('_')),
    ];
  }

  Map<String, Object> toJson() => {
    'path': path,
    'lang': lang,
    'lines': lines,
    'area': area,
    if (defs.isNotEmpty) 'defs': [for (final d in defs) d.toJson()],
    if (imports.isNotEmpty) 'imports': imports,
    if (runs.isNotEmpty) 'runs': runs,
    if (external.isNotEmpty) 'external': external,
    if (calls.isNotEmpty) 'calls': [for (final c in calls) c.toJson()],
    if (uses.isNotEmpty) 'uses': [for (final c in uses) c.toJson()],
    if (channels.isNotEmpty) 'channels': [for (final c in channels) c.toJson()],
    if (names.isNotEmpty) 'names': [for (final c in names) c.toJson()],
    if (exports.isNotEmpty) 'exports': exports,
    if (parts.isNotEmpty) 'parts': parts,
    if (members.isNotEmpty) 'members': [for (final d in members) d.toJson()],
    if (reads.isNotEmpty) 'reads': [for (final c in reads) c.toJson()],
    if (importedBy > 0) 'importedBy': importedBy,
    'sha': ?sha,
  };

  factory RepoFile.fromJson(Map<String, dynamic> json) => RepoFile(
    path: json['path'] as String,
    lang: json['lang'] as String,
    lines: json['lines'] as int,
    area: json['area'] as String,
    defs: [
      for (final d in (json['defs'] as List? ?? const []))
        RepoDef.fromJson(d as List),
    ],
    imports: [...(json['imports'] as List? ?? const []).cast<String>()],
    runs: [...(json['runs'] as List? ?? const []).cast<String>()],
    external: [...(json['external'] as List? ?? const []).cast<String>()],
    calls: [
      for (final c in (json['calls'] as List? ?? const []))
        RepoCall.fromJson(c as List),
    ],
    uses: [
      for (final c in (json['uses'] as List? ?? const []))
        RepoCall.fromJson(c as List),
    ],
    channels: [
      for (final c in (json['channels'] as List? ?? const []))
        RepoCall.fromJson(c as List),
    ],
    names: [
      for (final c in (json['names'] as List? ?? const []))
        RepoCall.fromJson(c as List),
    ],
    exports: [...(json['exports'] as List? ?? const []).cast<String>()],
    parts: [...(json['parts'] as List? ?? const []).cast<String>()],
    members: [
      for (final d in (json['members'] as List? ?? const []))
        RepoDef.fromJson(d as List),
    ],
    reads: [
      for (final c in (json['reads'] as List? ?? const []))
        RepoCall.fromJson(c as List),
    ],
    importedBy: json['importedBy'] as int? ?? 0,
    sha: json['sha'] as String?,
  );
}
