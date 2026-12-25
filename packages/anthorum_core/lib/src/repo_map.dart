// Repo map: a deterministic, structure-level map of one pinned repository.
//
// The first slice of the code atlas (docs/adr/0004-repo-map-first-slice.md):
// files, top-level declarations and resolved imports, grouped into areas by
// folder. No LLM, no clustering: the same files give the same map.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'call_sites.dart';
import 'dead_code.dart';
import 'native_edges.dart';
import 'script_edges.dart';

const repoMapExtractor = 'repo-map';
const repoMapVersion = 1;
const repoMapDir = '_system/derived/$repoMapExtractor@$repoMapVersion';

/// Revision of the extraction rules. A saved map with older rules is rebuilt
/// on "Update" even when the commit did not change. 2: graphify parity fixes
/// (Rust `use` groups and crate names, TS path aliases, multi-line C/C++
/// signatures, header prototypes, constants and macros). 3: a content hash
/// per file, so "unchanged" means byte-identical (agent memory citations,
/// ADR 0009). 4: Dart call sites per top-level declaration (calls), exports and parts per Dart file.
/// 5: Dart top-level constants and variables, record return types, type uses (GF.7b).
/// 6: unused code ([RepoMap.dead]). 7: call sites in Python and Rust, and
/// unused code with scripts nobody calls, without data tables and fixtures.
/// 8: Kotlin, Java and Swift type uses, platform channel calls, [RepoFile.runs],
/// Python modules by name and Rust paths ([RepoCall.to]).
const repoMapRules = 8;

/// A GitHub repository named by a note: `owner/name`.
class GitHubRepoRef {
  const GitHubRepoRef(this.owner, this.name);
  final String owner, name;
  String get slug => '$owner/$name';
  String get url => 'https://github.com/$owner/$name';
  @override
  bool operator ==(Object other) =>
      other is GitHubRepoRef &&
      other.owner.toLowerCase() == owner.toLowerCase() &&
      other.name.toLowerCase() == name.toLowerCase();
  @override
  int get hashCode => Object.hash(owner.toLowerCase(), name.toLowerCase());
  @override
  String toString() => slug;
}

final _repoPart = RegExp(r'^[A-Za-z0-9_.-]{1,100}$');

// First path segments of github.com pages that are not owners.
const _notOwners = {
  'about',
  'apps',
  'collections',
  'contact',
  'customer-stories',
  'enterprise',
  'events',
  'explore',
  'features',
  'join',
  'login',
  'marketplace',
  'new',
  'notifications',
  'orgs',
  'organizations',
  'pricing',
  'pulls',
  'issues',
  'search',
  'security',
  'settings',
  'site',
  'sponsors',
  'topics',
  'trending',
  'users',
  'codespaces',
  'readme',
  'resources',
  'solutions',
  'team',
};

/// Reads `owner/name` from a GitHub URL (any page inside the repository) or
/// from a bare `owner/name`. Returns null for anything else.
GitHubRepoRef? parseGitHubRepo(String? text) {
  final value = text?.trim();
  if (value == null || value.isEmpty) return null;
  List<String> parts;
  if (RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(value)) {
    parts = value.split('/');
  } else {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !(uri.scheme == 'https' || uri.scheme == 'http') ||
        !{'github.com', 'www.github.com'}.contains(uri.host.toLowerCase())) {
      return null;
    }
    parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parts.length < 2) return null;
  }
  final owner = parts[0];
  var name = parts[1];
  if (name.toLowerCase().endsWith('.git')) {
    name = name.substring(0, name.length - 4);
  }
  if (_notOwners.contains(owner.toLowerCase()) ||
      !_repoPart.hasMatch(owner) ||
      !_repoPart.hasMatch(name) ||
      name == '.' ||
      name == '..') {
    return null;
  }
  return GitHubRepoRef(owner, name);
}

/// The repository a note is about: a project's `github` property, or the
/// `url` property of a clipped GitHub page.
GitHubRepoRef? repoOfProperties(Map<String, Object?> properties) =>
    parseGitHubRepo(_text(properties['github'])) ??
    parseGitHubRepo(_text(properties['url']));

String? _text(Object? value) => value is String ? value : null;

/// Vault path of the derived map for [repo].
String repoMapPath(GitHubRepoRef repo) =>
    '$repoMapDir/${repo.owner}__${repo.name}.json';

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
    this.exports = const [],
    this.parts = const [],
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

  /// Repository paths this file runs or names ([scriptRuns]).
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
  final List<String> exports, parts;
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
    if (exports.isNotEmpty) 'exports': exports,
    if (parts.isNotEmpty) 'parts': parts,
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
    exports: [...(json['exports'] as List? ?? const []).cast<String>()],
    parts: [...(json['parts'] as List? ?? const []).cast<String>()],
    importedBy: json['importedBy'] as int? ?? 0,
    sha: json['sha'] as String?,
  );
}

class RepoArea {
  RepoArea({
    required this.id,
    required this.files,
    required this.lines,
    required this.langs,
  });
  final String id;
  final int files, lines;

  /// Code files per language, most first.
  final Map<String, int> langs;
  String? get mainLang => langs.keys.firstOrNull;

  Map<String, Object> toJson() => {
    'id': id,
    'files': files,
    'lines': lines,
    'langs': langs,
  };
  factory RepoArea.fromJson(Map<String, dynamic> json) => RepoArea(
    id: json['id'] as String,
    files: json['files'] as int,
    lines: json['lines'] as int,
    langs: (json['langs'] as Map).cast<String, int>(),
  );
}

class RepoAreaEdge {
  const RepoAreaEdge(this.from, this.to, this.count);
  final String from, to;
  final int count;
  Map<String, Object> toJson() => {'from': from, 'to': to, 'count': count};
  factory RepoAreaEdge.fromJson(Map<String, dynamic> json) => RepoAreaEdge(
    json['from'] as String,
    json['to'] as String,
    json['count'] as int,
  );
}

class RepoMap {
  RepoMap({
    required this.repo,
    required this.commit,
    required this.inputSha,
    required this.files,
    required this.areas,
    required this.areaEdges,
    required this.external,
    this.readme,
    this.skipped = 0,
    this.rules = repoMapRules,
    this.change,
    this.dead,
    this.at,
  });
  final String repo;

  /// Date the map was made (`YYYY-MM-DD`); null in maps saved before GF.2a.
  String? at;

  /// [repoMapRules] when the map was built; 1 for maps saved before it.
  final int rules;

  /// What changed since the previous pinned commit, when there was one.
  RepoMapChange? change;

  /// Code that nothing, or only tests, use ([findDeadCode]), the sure ones;
  /// null when nobody looked (it needs the files' text, not the map alone).
  DeadCodeReport? dead;
  final String? commit;

  /// sha1 over every input path and its content hash: the derivation key.
  final String inputSha;
  final List<RepoFile> files;
  final List<RepoArea> areas;
  final List<RepoAreaEdge> areaEdges;

  /// Outside packages by number of importing files, most first.
  final Map<String, int> external;
  final String? readme;

  /// Files left out (generated folders, binaries).
  final int skipped;

  int get lines => files.fold(0, (sum, f) => sum + f.lines);

  /// Code files per language over the whole repository, most first.
  Map<String, int> get langs => _countLangs(files);

  Map<String, Object> toJson() => {
    'format': 'tylog-repo-map',
    'extractor': repoMapExtractor,
    'version': repoMapVersion,
    'rules': rules,
    'repo': repo,
    'commit': ?commit,
    'at': ?at,
    'inputSha': inputSha,
    'readme': ?readme,
    'skipped': skipped,
    'areas': [for (final a in areas) a.toJson()],
    'areaEdges': [for (final e in areaEdges) e.toJson()],
    'external': external,
    'change': ?change?.toJson(),
    'dead': ?dead?.toJson(),
    'files': [for (final f in files) f.toJson()],
  };

  String encode() => jsonEncode(toJson());

  factory RepoMap.fromJson(Map<String, dynamic> json) {
    if (json['format'] != 'tylog-repo-map') {
      throw const FormatException('Not a repo map');
    }
    return RepoMap(
      repo: json['repo'] as String,
      commit: json['commit'] as String?,
      at: json['at'] as String?,
      inputSha: json['inputSha'] as String,
      readme: json['readme'] as String?,
      skipped: json['skipped'] as int? ?? 0,
      rules: json['rules'] as int? ?? 1,
      change: json['change'] is Map
          ? RepoMapChange.fromJson(json['change'] as Map<String, dynamic>)
          : null,
      dead: json['dead'] is Map
          ? DeadCodeReport.fromJson(json['dead'] as Map<String, dynamic>)
          : null,
      areas: [
        for (final a in json['areas'] as List)
          RepoArea.fromJson(a as Map<String, dynamic>),
      ],
      areaEdges: [
        for (final e in json['areaEdges'] as List)
          RepoAreaEdge.fromJson(e as Map<String, dynamic>),
      ],
      external: (json['external'] as Map).cast<String, int>(),
      files: [
        for (final f in json['files'] as List)
          RepoFile.fromJson(f as Map<String, dynamic>),
      ],
    );
  }

  static RepoMap decode(String text) =>
      RepoMap.fromJson(jsonDecode(text) as Map<String, dynamic>);
}

/// Largest number of paths a [RepoMapChange] keeps per list; the counts stay
/// exact.
const repoMapChangeListCap = 300;

/// What changed between two pinned commits of one repository: files added,
/// removed and changed (in size, names or imports), and areas added or
/// removed.
class RepoMapChange {
  RepoMapChange({
    required this.from,
    required this.added,
    required this.removed,
    required this.changed,
    required this.addedCount,
    required this.removedCount,
    required this.changedCount,
    this.areasAdded = const [],
    this.areasRemoved = const [],
  });

  /// The previous commit.
  final String? from;
  final List<String> added, removed, changed, areasAdded, areasRemoved;
  final int addedCount, removedCount, changedCount;

  bool get isEmpty =>
      addedCount == 0 &&
      removedCount == 0 &&
      changedCount == 0 &&
      areasAdded.isEmpty &&
      areasRemoved.isEmpty;

  /// One line: `+3 files, -1, 12 changed; new area lib/audio`.
  String get summary {
    final parts = <String>[
      '+$addedCount ${addedCount == 1 ? 'file' : 'files'}',
      '-$removedCount',
      '$changedCount changed',
    ];
    final areas = [
      if (areasAdded.isNotEmpty)
        '${areasAdded.length == 1 ? 'new area' : 'new areas'} ${areasAdded.join(', ')}',
      if (areasRemoved.isNotEmpty)
        '${areasRemoved.length == 1 ? 'area gone' : 'areas gone'} ${areasRemoved.join(', ')}',
    ];
    return '${parts.join(', ')}${areas.isEmpty ? '' : '; ${areas.join('; ')}'}';
  }

  Map<String, Object> toJson() => {
    'from': ?from,
    'addedCount': addedCount,
    'removedCount': removedCount,
    'changedCount': changedCount,
    'added': added,
    'removed': removed,
    'changed': changed,
    if (areasAdded.isNotEmpty) 'areasAdded': areasAdded,
    if (areasRemoved.isNotEmpty) 'areasRemoved': areasRemoved,
  };

  factory RepoMapChange.fromJson(Map<String, dynamic> json) {
    List<String> list(String key) => [
      ...(json[key] as List? ?? const []).cast<String>(),
    ];
    return RepoMapChange(
      from: json['from'] as String?,
      added: list('added'),
      removed: list('removed'),
      changed: list('changed'),
      addedCount: json['addedCount'] as int? ?? list('added').length,
      removedCount: json['removedCount'] as int? ?? list('removed').length,
      changedCount: json['changedCount'] as int? ?? list('changed').length,
      areasAdded: list('areasAdded'),
      areasRemoved: list('areasRemoved'),
    );
  }
}

/// What changed from [before] to [after]. A file counts as changed when its
/// content hash differs; in maps without hashes (rules < 3), when its line
/// count, declarations or imports differ.
RepoMapChange diffRepoMaps(RepoMap before, RepoMap after) {
  final old = {for (final f in before.files) f.path: f};
  final now = {for (final f in after.files) f.path: f};
  String sig(RepoFile f, RepoFile other) => f.sha != null && other.sha != null
      ? f.sha!
      : jsonEncode([
          f.lines,
          [for (final d in f.defs) d.toJson()],
          f.imports,
        ]);
  final added = [
    for (final p in now.keys)
      if (!old.containsKey(p)) p,
  ]..sort();
  final removed = [
    for (final p in old.keys)
      if (!now.containsKey(p)) p,
  ]..sort();
  final changed = [
    for (final e in now.entries)
      if (old[e.key] != null &&
          sig(old[e.key]!, e.value) != sig(e.value, old[e.key]!))
        e.key,
  ]..sort();
  final oldAreas = {for (final a in before.areas) a.id};
  final newAreas = {for (final a in after.areas) a.id};
  List<String> cap(List<String> l) =>
      l.length > repoMapChangeListCap ? l.sublist(0, repoMapChangeListCap) : l;
  return RepoMapChange(
    from: before.commit,
    added: cap(added),
    removed: cap(removed),
    changed: cap(changed),
    addedCount: added.length,
    removedCount: removed.length,
    changedCount: changed.length,
    areasAdded: (newAreas.difference(oldAreas).toList()..sort()),
    areasRemoved: (oldAreas.difference(newAreas).toList()..sort()),
  );
}

// ---------------------------------------------------------------- extraction

const _skipDirs = {
  '.git',
  '.hg',
  '.svn',
  'node_modules',
  '.dart_tool',
  '.pub-cache',
  '.anthorum-explore',
  'build',
  'dist',
  'target',
  '__pycache__',
  '.venv',
  'venv',
  '.tox',
  '.mypy_cache',
  '.pytest_cache',
  '.gradle',
  '.idea',
  '.vscode',
  'Pods',
  '.next',
  '.nuxt',
  'coverage',
  '.cache',
  'vendor',
  '.godot',
  '.import',
};

const _langByExt = {
  'dart': 'dart',
  'py': 'python',
  'pyi': 'python',
  'rs': 'rust',
  'js': 'javascript',
  'jsx': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'mts': 'typescript',
  'cts': 'typescript',
  'go': 'go',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'java': 'java',
  'swift': 'swift',
  'c': 'c',
  'h': 'c',
  'cc': 'cpp',
  'cpp': 'cpp',
  'cxx': 'cpp',
  'hpp': 'cpp',
  'hh': 'cpp',
  'hxx': 'cpp',
  'ino': 'cpp',
  'cs': 'csharp',
  'rb': 'ruby',
  'php': 'php',
  'lua': 'lua',
  'gd': 'gdscript',
  'sh': 'shell',
  'bash': 'shell',
  'zsh': 'shell',
  'ps1': 'powershell',
  'md': 'markdown',
  'markdown': 'markdown',
  'rst': 'rst',
  'txt': 'text',
  'typ': 'typst',
  'yaml': 'yaml',
  'yml': 'yaml',
  'toml': 'toml',
  'json': 'json',
  'html': 'html',
  'css': 'css',
  'scss': 'css',
  'sql': 'sql',
  'xml': 'xml',
  'gradle': 'gradle',
  'cmake': 'cmake',
  'svg': 'svg',
};

/// Languages that count as code (docs and data are listed, not ranked).
const _codeLangs = {
  'dart',
  'python',
  'rust',
  'javascript',
  'typescript',
  'go',
  'kotlin',
  'java',
  'swift',
  'c',
  'cpp',
  'csharp',
  'ruby',
  'php',
  'lua',
  'gdscript',
  'shell',
  'powershell',
};

bool isCodeLang(String lang) => _codeLangs.contains(lang);

String repoLangOf(String path) {
  final name = path.split('/').last;
  if (name == 'Makefile' || name == 'Dockerfile' || name == 'CMakeLists.txt') {
    return 'build';
  }
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return 'other';
  return _langByExt[name.substring(dot + 1).toLowerCase()] ?? 'other';
}

/// Whether [path] (repository-relative, `/`-separated) is left out of a map.
bool repoMapSkips(String path) =>
    path.split('/').any((part) => _skipDirs.contains(part)) ||
    path.split('/').last == '.tylog-mount.json';

/// Common Python standard-library modules, left out of the package list.
const _pythonStdlib = {
  'abc',
  'argparse',
  'array',
  'ast',
  'asyncio',
  'base64',
  'bisect',
  'builtins',
  'calendar',
  'collections',
  'concurrent',
  'contextlib',
  'copy',
  'csv',
  'ctypes',
  'dataclasses',
  'datetime',
  'decimal',
  'difflib',
  'email',
  'enum',
  'errno',
  'fnmatch',
  'fractions',
  'functools',
  'gc',
  'getpass',
  'glob',
  'gzip',
  'hashlib',
  'heapq',
  'hmac',
  'html',
  'http',
  'importlib',
  'inspect',
  'io',
  'ipaddress',
  'itertools',
  'json',
  'logging',
  'math',
  'mimetypes',
  'multiprocessing',
  'operator',
  'os',
  'pathlib',
  'pickle',
  'platform',
  'pprint',
  'queue',
  'random',
  're',
  'secrets',
  'select',
  'shlex',
  'shutil',
  'signal',
  'socket',
  'sqlite3',
  'ssl',
  'stat',
  'statistics',
  'string',
  'struct',
  'subprocess',
  'sys',
  'tarfile',
  'tempfile',
  'textwrap',
  'threading',
  'time',
  'timeit',
  'tomllib',
  'traceback',
  'types',
  'typing',
  'unicodedata',
  'unittest',
  'urllib',
  'uuid',
  'warnings',
  'weakref',
  'xml',
  'zipfile',
  'zlib',
  '__future__',
};

/// Largest file read into a map; bigger ones are counted as skipped.
const repoMapMaxFileBytes = 5 * 1024 * 1024;

/// Reads a checked-out repository (or an extension's mount cache) for
/// [buildRepoMap], leaving out generated folders and files over
/// [repoMapMaxFileBytes]. Returns the files and how many were too big.
///
/// A folder inside it with its own `.git` is another checkout (a work tree, a
/// submodule), not part of this repository. Folders left out are not entered:
/// 31 work trees under one checkout made this read run for minutes.
Future<(Map<String, List<int>>, int)> readRepoDirectory(Directory root) async {
  final files = <String, List<int>>{};
  var tooBig = 0;
  final prefix = root.absolute.path.length + 1;
  final folders = [root.absolute];
  while (folders.isNotEmpty) {
    final entries = await folders
        .removeLast()
        .list(followLinks: false)
        .toList();
    for (final entry in entries) {
      final path = entry.path
          .substring(prefix)
          .replaceAll(Platform.pathSeparator, '/');
      if (repoMapSkips(path)) continue;
      if (entry is Directory) {
        final git = '${entry.path}${Platform.pathSeparator}.git';
        if (await FileSystemEntity.type(git) == FileSystemEntityType.notFound) {
          folders.add(entry);
        }
      } else if (entry is File) {
        if (await entry.length() > repoMapMaxFileBytes) {
          tooBig++;
        } else {
          files[path] = await entry.readAsBytes();
        }
      }
    }
  }
  return (files, tooBig);
}

/// Reads a GitHub zipball in memory for [buildRepoMap]: drops the archive's
/// top folder (`owner-name-sha/`), generated folders, links and files over
/// [repoMapMaxFileBytes]. Nothing is written to disk.
(Map<String, List<int>>, int) readRepoZip(List<int> bytes) {
  final files = <String, List<int>>{};
  var tooBig = 0;
  for (final entry in ZipDecoder().decodeBytes(bytes, verify: true)) {
    if (!entry.isFile || entry.isSymbolicLink) continue;
    final parts = entry.name.split('/');
    if (parts.length < 2 || parts.any((p) => p == '..')) continue;
    final path = parts.skip(1).join('/');
    if (path.isEmpty || repoMapSkips(path)) continue;
    if (entry.size > repoMapMaxFileBytes) {
      tooBig++;
      continue;
    }
    files[path] = entry.content;
  }
  return (files, tooBig);
}

const _maxParseBytes = 512 * 1024;
const _maxDefsPerFile = 200;

/// Fills in what [nativeTypeUses] and [channelEdges] find.
void _nativeLinks(Map<String, RepoFile> files, Map<String, String?> texts) {
  final parsed = {
    for (final path in files.keys)
      if (texts[path] case final text? when text.length <= _maxParseBytes)
        path: text,
  };
  List<RepoCall> stored(List<CallSite> calls) => [
    for (final c in calls) RepoCall(c.from, c.name, c.line),
  ];
  final starts = {
    for (final path in parsed.keys)
      path: {for (final d in files[path]!.defs) d.line: d.name},
  };
  for (final e in nativeTypeUses(parsed, starts).entries) {
    files[e.key]!
      ..calls = stored(e.value.calls)
      ..uses = stored(e.value.uses);
  }
  for (final e in channelLinks(channelEdges(parsed)).entries) {
    files[e.key]!.channels = stored(e.value);
  }
}

/// Builds the map from `path → bytes` of one repository snapshot. Pure and
/// deterministic: the same files give a byte-identical [RepoMap.encode].
RepoMap buildRepoMap(
  Map<String, List<int>> input, {
  required String repo,
  String? commit,
  int skipped = 0,
}) {
  final paths = input.keys.where((p) => !repoMapSkips(p)).toList()..sort();
  final left = skipped + input.length - paths.length;
  final key = StringBuffer();
  final texts = <String, String?>{};
  final shas = <String, String>{};
  for (final path in paths) {
    final bytes = input[path]!;
    final hash = sha1.convert(bytes).toString();
    shas[path] = hash.substring(0, 16);
    key
      ..write(path)
      ..write('\u0000')
      ..write(hash)
      ..write('\n');
    final head = bytes.length > 8000 ? bytes.sublist(0, 8000) : bytes;
    texts[path] = head.contains(0)
        ? null
        : utf8.decode(bytes, allowMalformed: true);
  }
  final inputSha = sha1.convert(utf8.encode(key.toString())).toString();
  final pathSet = paths.toSet();
  final ctx = _Resolver(pathSet, texts);
  final langOf = {
    for (final path in paths)
      path: texts[path] == null
          ? 'binary'
          : _isGenerated(path, texts[path]!)
          ? 'generated'
          : repoLangOf(path),
  };
  final areaOf = _areas(paths, langOf);
  final files = <RepoFile>[];
  final externalFiles = <String, int>{};
  for (final path in paths) {
    final text = texts[path];
    final lang = langOf[path]!;
    final lines = text == null || text.isEmpty
        ? 0
        : '\n'.allMatches(text).length + (text.endsWith('\n') ? 0 : 1);
    var defs = const <RepoDef>[];
    var imports = const <String>[];
    var external = const <String>[];
    var exports = const <String>[], parts = const <String>[];
    if (text != null && text.length <= _maxParseBytes) {
      defs = _defs(
        lang,
        text,
        header: RegExp(r'\.(h|hh|hpp|hxx)$').hasMatch(path),
      );
      final found = _imports(lang, path, text, ctx);
      imports = (found.internal.toSet()..remove(path)).toList()..sort();
      external = found.external.toSet().toList()..sort();
      exports = (found.exports.toSet()..remove(path)).toList()..sort();
      parts = (found.parts.toSet()..remove(path)).toList()..sort();
    }
    for (final name in external) {
      // Standard libraries say little about what a repository depends on.
      if (name.startsWith('dart:') || _pythonStdlib.contains(name)) continue;
      externalFiles[name] = (externalFiles[name] ?? 0) + 1;
    }
    files.add(
      RepoFile(
        path: path,
        lang: lang,
        lines: lines,
        area: areaOf[path]!,
        defs: defs.length > _maxDefsPerFile
            ? defs.sublist(0, _maxDefsPerFile)
            : defs,
        imports: imports,
        external: external,
        exports: exports,
        parts: parts,
        sha: shas[path],
      ),
    );
  }
  final dartFiles = files.where((f) => f.lang == 'dart');
  final names = {
    for (final f in dartFiles)
      for (final d in f.defs)
        if (d.kind != 'heading') d.name,
  };
  final types = {
    for (final f in dartFiles)
      for (final d in f.defs)
        if ({'class', 'enum', 'extension', 'type'}.contains(d.kind)) d.name,
  };
  for (final f in dartFiles) {
    final text = texts[f.path];
    if (text != null && text.length <= _maxParseBytes) {
      f.calls = dartCallSites(text, f.defs, names: names, types: types);
      f.uses = dartTypeUses(text, f.defs, types: types);
    }
  }
  final scripts = ScriptPaths([
    for (final f in files)
      if (isCodeLang(f.lang) || f.lang == 'generated') f.path,
  ]);
  for (final f in files) {
    final text = texts[f.path];
    if (text == null || text.length > _maxParseBytes) continue;
    f.runs = scriptRuns(
      scripts,
      f.path,
      f.lang,
      text,
      dartCode: dartCodeAndStrings,
    );
  }
  final rust = RustPaths(
    files: pathSet,
    crates: ctx.rustCrates,
    crateNames: ctx.rustCrateNames,
    texts: texts,
    declares: (path, name) =>
        files.any((f) => f.path == path && f.defs.any((d) => d.name == name)),
    usePaths: _rustUsePaths,
  );
  for (final lang in const ['python', 'rust']) {
    final own = files.where((f) => f.lang == lang).toList();
    final names = {
      for (final f in own)
        for (final d in f.defs) d.name,
    };
    for (final f in own) {
      final text = texts[f.path];
      if (text == null || text.length > _maxParseBytes) continue;
      final starts = {for (final d in f.defs) d.line: d.name};
      f.calls = [
        for (final c in codeCallSites(lang, text, starts, names: names))
          RepoCall(
            c.from,
            c.name,
            c.line,
            rust.target(f.path, c.line, c.path, c.name),
          ),
      ];
    }
  }
  final byPath = {for (final f in files) f.path: f};
  _nativeLinks(byPath, texts);
  final edgeCounts = <String, int>{};
  for (final file in files) {
    final targets = <String>{};
    for (final target in file.imports) {
      if (target.endsWith('/')) {
        // A folder import (Go package) counts for the folder's area.
        final inside = files.where((f) => f.path.startsWith(target));
        if (inside.isNotEmpty) targets.add(inside.first.area);
        continue;
      }
      final hit = byPath[target];
      if (hit == null) continue;
      hit.importedBy++;
      targets.add(hit.area);
    }
    for (final area in targets) {
      if (area == file.area) continue;
      final k = '${file.area}\u0000$area';
      edgeCounts[k] = (edgeCounts[k] ?? 0) + 1;
    }
  }
  final areaFiles = <String, List<RepoFile>>{};
  for (final file in files) {
    (areaFiles[file.area] ??= []).add(file);
  }
  final areas =
      [
        for (final entry in areaFiles.entries)
          RepoArea(
            id: entry.key,
            files: entry.value.length,
            lines: entry.value.fold(0, (sum, f) => sum + f.lines),
            langs: _countLangs(entry.value),
          ),
      ]..sort((a, b) {
        // Areas with code first (screenshots and audits sink), then by size.
        final code =
            (b.langs.isNotEmpty ? 1 : 0) - (a.langs.isNotEmpty ? 1 : 0);
        if (code != 0) return code;
        return b.files != a.files
            ? b.files.compareTo(a.files)
            : a.id.compareTo(b.id);
      });
  final areaEdges =
      [
        for (final entry in edgeCounts.entries)
          RepoAreaEdge(
            entry.key.split('\u0000')[0],
            entry.key.split('\u0000')[1],
            entry.value,
          ),
      ]..sort(
        (a, b) => b.count != a.count
            ? b.count.compareTo(a.count)
            : '${a.from}\u0000${a.to}'.compareTo('${b.from}\u0000${b.to}'),
      );
  final external = Map.fromEntries(
    (externalFiles.entries.toList()..sort(
          (a, b) => b.value != a.value
              ? b.value.compareTo(a.value)
              : a.key.compareTo(b.key),
        ))
        .take(40),
  );
  final readme = paths
      .where((p) => !p.contains('/') && p.toLowerCase().startsWith('readme'))
      .firstOrNull;
  return RepoMap(
    repo: repo,
    commit: commit,
    inputSha: inputSha,
    files: files,
    areas: areas,
    areaEdges: areaEdges,
    external: external,
    readme: readme,
    skipped: left,
  );
}

Map<String, int> _countLangs(Iterable<RepoFile> files) {
  final counts = <String, int>{};
  for (final f in files) {
    if (isCodeLang(f.lang)) counts[f.lang] = (counts[f.lang] ?? 0) + 1;
  }
  return Map.fromEntries(
    counts.entries.toList()..sort(
      (a, b) => b.value != a.value
          ? b.value.compareTo(a.value)
          : a.key.compareTo(b.key),
    ),
  );
}

/// Build output checked into a repository (a Flutter web build in `docs/`,
/// minified bundles): listed as `generated`, not read as code.
bool _isGenerated(String path, String text) {
  final name = path.split('/').last;
  if (!isCodeLang(repoLangOf(path))) return false;
  if (RegExp(r'\.(min|bundle)\.(js|mjs|cjs)$').hasMatch(name) ||
      name.endsWith('.dart.js') ||
      name.endsWith('.g.dart') ||
      name.endsWith('.freezed.dart') ||
      name.endsWith('.pb.dart')) {
    return true;
  }
  if (text.length < 2000) return false;
  final lines = '\n'.allMatches(text).length + 1;
  return text.length / lines > 300;
}

/// Folders that hold one project per subfolder.
const _containerDirs = {
  'packages',
  'apps',
  'crates',
  'libs',
  'services',
  'plugins',
  'modules',
  'components',
  'projects',
  'examples',
};

/// Folders kept whole however big: tests and docs read as one area.
const _flatDirs = {'test', 'tests', 'spec', 'docs', 'doc', 'integration_test'};

/// Area of every path: its top folder. Container folders (`packages`,
/// `crates`, ...) and a top folder holding more than a third of the code
/// files (`lib`, `src`) split into their subfolders.
Map<String, String> _areas(List<String> paths, Map<String, String> langOf) {
  final code = paths.where((p) => isCodeLang(langOf[p]!)).toList();
  final top = <String, int>{};
  for (final path in code) {
    final parts = path.split('/');
    if (parts.length > 1) top[parts[0]] = (top[parts[0]] ?? 0) + 1;
  }
  final split = {
    for (final path in paths)
      if (_containerDirs.contains(path.split('/').first.toLowerCase()))
        path.split('/').first,
    for (final entry in top.entries)
      if (code.length >= 20 &&
          entry.value * 3 > code.length &&
          !_flatDirs.contains(entry.key.toLowerCase()))
        entry.key,
  };
  return {for (final path in paths) path: _areaOf(path.split('/'), split)};
}

String _areaOf(List<String> parts, Set<String> split) {
  if (parts.length == 1) return '(root)';
  if (split.contains(parts[0]) && parts.length > 2) {
    return '${parts[0]}/${parts[1]}';
  }
  return parts[0];
}

// -------------------------------------------------------------- declarations

final _defRules = <String, List<(RegExp, String)>>{
  'dart': [
    (
      RegExp(
        r'^(?:abstract\s+|sealed\s+|base\s+|final\s+|interface\s+|mixin\s+)*(class|mixin|enum|extension\s+type|extension|typedef)\s+(?!on\b)(\w+)',
      ),
      '',
    ),
    (
      RegExp(
        r'^(?!(?:import|export|part|library|return|if|for|while|switch|const|final|var|late|class|enum|mixin|typedef|extension)\b)[A-Za-z_][\w<>?,\[\](){} ]*?\s+(?!Function\b)([a-zA-Z_]\w*)\s*(?:<[^>]*>)?\s*\([^;]*$',
      ),
      'function',
    ),
    // A long return type on the line before (`Future<({...})>`), or a
    // record return type: `(int, int)? f(`.
    (
      RegExp(
        r'^(?!(?:if|for|while|switch|return|assert)\b)([a-zA-Z_]\w*)\s*(?:<[^>]*>)?\s*\(',
      ),
      'function',
    ),
    (
      RegExp(r'^\([^;=]*\)\??\s+([a-zA-Z_]\w*)\s*(?:<[^>]*>)?\s*\('),
      'function',
    ),
    // Top-level constants and variables (rules 5): `const a = 1;`,
    // `final Map<String, int> b = {`, `late var c;`.
    (
      RegExp(
        r'^const\s+(?:[\w<>?,.\[\]() ]+?\s+)?([a-zA-Z_$][\w$]*)\s*(?:=|;)',
      ),
      'constant',
    ),
    (
      RegExp(
        r'^(?:late\s+)?(?:final|var)\s+(?:[\w<>?,.\[\]() ]+?\s+)?([a-zA-Z_$][\w$]*)\s*(?:=|;)',
      ),
      'variable',
    ),
    // One-line arrow functions: `int f(int x) => x;`.
    (
      RegExp(
        r'^(?!(?:return|const|final|var|late)\b)[A-Za-z_][\w<>?,\[\](){} ]*?\s+(?!Function\b)([a-zA-Z_]\w*)\s*(?:<[^>]*>)?\s*\([^)]*\)\s*(?:async\s*)?=>',
      ),
      'function',
    ),
  ],
  'python': [
    (RegExp(r'^class\s+(\w+)'), 'class'),
    (RegExp(r'^(?:async\s+)?def\s+(\w+)'), 'function'),
  ],
  'rust': [
    (
      RegExp(
        r'^(?:pub(?:\([^)]*\))?\s+)?(?:const\s+)?(?:async\s+)?(?:unsafe\s+)?(?:extern\s+"[^"]*"\s+)?fn\s+(\w+)',
      ),
      'function',
    ),
    (
      RegExp(r'^(?:pub(?:\([^)]*\))?\s+)?(struct|enum|trait|union)\s+(\w+)'),
      '',
    ),
    (RegExp(r'^(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*\{'), 'module'),
    (RegExp(r'^(?:pub(?:\([^)]*\))?\s+)?type\s+(\w+)'), 'type'),
    (
      RegExp(
        r'^(?:pub(?:\([^)]*\))?\s+)?(?:const|static(?:\s+mut)?)\s+(\w+)\s*:',
      ),
      'constant',
    ),
    (RegExp(r'^macro_rules!\s*(\w+)'), 'macro'),
  ],
  'javascript': _jsRules,
  'typescript': _jsRules,
  'go': [
    (RegExp(r'^func\s+(?:\([^)]*\)\s*)?(\w+)'), 'function'),
    (RegExp(r'^type\s+(\w+)\s+(?:struct|interface)'), 'class'),
  ],
  'kotlin': [
    (
      RegExp(
        r'^(?:(?:public|private|internal|protected|open|abstract|sealed|data|enum|annotation|inner|value)\s+)*(class|interface|object)\s+(\w+)',
      ),
      '',
    ),
    (
      RegExp(
        r'^(?:(?:public|private|internal|protected|inline|suspend|override|operator)\s+)*fun\s+(?:<[^>]*>\s*)?(?:[\w.]+\.)?(\w+)\s*\(',
      ),
      'function',
    ),
  ],
  'java': [
    (
      RegExp(
        r'^(?:(?:public|private|protected|abstract|final|static|sealed)\s+)*(class|interface|enum|record)\s+(\w+)',
      ),
      '',
    ),
  ],
  'csharp': [
    (
      RegExp(
        r'^\s{0,4}(?:(?:public|private|protected|internal|abstract|sealed|static|partial)\s+)*(class|interface|enum|struct|record)\s+(\w+)',
      ),
      '',
    ),
  ],
  'swift': [
    (
      RegExp(
        r'^(?:(?:public|private|internal|open|fileprivate|final)\s+)*(class|struct|enum|protocol|extension|actor)\s+(\w+)',
      ),
      '',
    ),
    (
      RegExp(
        r'^(?:(?:public|private|internal|open|fileprivate|static)\s+)*func\s+(\w+)',
      ),
      'function',
    ),
  ],
  'c': _cRules,
  'cpp': _cRules,
  'gdscript': [
    (RegExp(r'^class_name\s+(\w+)'), 'class'),
    (RegExp(r'^class\s+(\w+)'), 'class'),
    (RegExp(r'^(?:static\s+)?func\s+(\w+)'), 'function'),
  ],
  'ruby': [
    (RegExp(r'^\s{0,2}(class|module)\s+([\w:]+)'), ''),
    (RegExp(r'^\s{0,2}def\s+(?:self\.)?(\w+[?!]?)'), 'function'),
  ],
  'php': [
    (
      RegExp(
        r'^(?:(?:abstract|final)\s+)?(class|interface|trait|enum)\s+(\w+)',
      ),
      '',
    ),
    (RegExp(r'^function\s+(\w+)'), 'function'),
  ],
  'lua': [(RegExp(r'^(?:local\s+)?function\s+([\w.:]+)'), 'function')],
  'shell': [
    (RegExp(r'^(?:function\s+)?([A-Za-z_][\w-]*)\s*\(\)\s*\{?'), 'function'),
  ],
  'markdown': [(RegExp(r'^#{1,2}\s+(.+?)\s*#*$'), 'heading')],
  'typst': [(RegExp(r'^={1,2}\s+(.+?)\s*$'), 'heading')],
};

final _jsRules = <(RegExp, String)>[
  (
    RegExp(
      r'^(?:export\s+)?(?:default\s+)?(?:async\s+)?function\s*\*?\s*(\w+)',
    ),
    'function',
  ),
  (
    RegExp(r'^(?:export\s+)?(?:default\s+)?(?:abstract\s+)?(class)\s+(\w+)'),
    '',
  ),
  (RegExp(r'^(?:export\s+)?(?:declare\s+)?(interface|enum|type)\s+(\w+)'), ''),
  (
    RegExp(
      r'^(?:export\s+)?(?:const|let|var)\s+(\w+)\s*(?::[^=]+)?=\s*(?:async\s*)?(?:\([^)]*\)|\w+)\s*(?::[^=]+)?=>',
    ),
    'function',
  ),
  (RegExp(r'^export\s+(?:const|let|var)\s+(\w+)\b'), 'constant'),
  // CommonJS: `exports.getEventView = functions.https.onCall(...)`.
  (RegExp(r'^(?:module\.)?exports\.(\w+)\s*='), 'export'),
];

final _cRules = <(RegExp, String)>[
  // A qualified name with no return type: constructors, `A::~A()`.
  (
    RegExp(r'^((?:\w+::)+~?\w+)\s*\([^;]*\)\s*(?::[^;{]*)?\{?\s*(?://.*)?$'),
    'function',
  ),
  (
    RegExp(
      r'^(?:typedef\s+)?(struct|class|enum|union)\s+(\w+)\s*(?::[^{;]*)?\{?\s*$',
    ),
    '',
  ),
  (
    RegExp(
      r'^(?!(?:return|if|for|while|switch|else|do|case|typedef|static_assert)\b)[A-Za-z_][\w\s\*&:<>,]*?(?<![\w:~])((?:\w+::)*~?\w+)\s*\([^;]*\)\s*(?:const\s*)?(?:noexcept\s*)?(?:override\s*)?(?:->\s*[\w:<>]+\s*)?(?::[^;{]*)?\{?\s*(?://.*)?$',
    ),
    'function',
  ),
];

/// Top-level prototypes, read in headers only: `int f(int x);`.
final _cPrototype = RegExp(
  r'^(?!(?:return|if|for|while|switch|else|do|case|typedef|static_assert|using|namespace)\b)[A-Za-z_][\w\s\*&:<>,]*?(?<![\w:~])((?:\w+::)*\w+)\s*\([^;{]*\)\s*(?:const\s*)?(?:noexcept\s*)?;\s*(?://.*)?$',
);

final _cAttribute = RegExp(
  r'__attribute__\s*\(\([^()]*(?:\([^()]*\)[^()]*)*\)\)',
);

/// A C/C++ signature split over lines: the first line opens a parenthesis it
/// does not close. Joins up to 40 lines until it closes, without
/// `__attribute__((...))`.
String? _joinSignature(List<String> lines, int i) {
  final first = lines[i].replaceAll(_cAttribute, '');
  if (first.isEmpty || !RegExp(r'^[A-Za-z_]').hasMatch(first)) return null;
  if (first.contains(';') || first.contains('{')) return null;
  var depth = '('.allMatches(first).length - ')'.allMatches(first).length;
  if (depth <= 0) return null;
  final out = StringBuffer(first.trimRight());
  for (var j = i + 1; j < lines.length && j <= i + 40; j++) {
    final line = lines[j];
    depth += '('.allMatches(line).length - ')'.allMatches(line).length;
    out
      ..write(' ')
      ..write(line.trim());
    if (depth <= 0) {
      // `) {` may sit on the next line.
      if (!line.contains('{') &&
          !line.contains(';') &&
          j + 1 < lines.length &&
          lines[j + 1].trim().startsWith('{')) {
        out.write(' {');
      }
      return out
          .toString()
          .replaceAll(_cAttribute, '')
          .replaceAll(RegExp(r'\s+'), ' ');
    }
  }
  return null;
}

List<RepoDef> _defs(String lang, String text, {bool header = false}) {
  final rules = _defRules[lang];
  if (rules == null) return const [];
  final out = <RepoDef>[];
  final seen = <String>{};
  String? pythonClass;
  final lines = const LineSplitter().convert(text);
  var inBlockComment = false;
  final isC = lang == 'c' || lang == 'cpp';
  for (var i = 0; i < lines.length; i++) {
    final line = isC ? lines[i].replaceAll(_cAttribute, '') : lines[i];
    if (lang == 'python') {
      // Methods: one indent level under a top-level class.
      if (line.startsWith('class ')) {
        pythonClass = RegExp(r'^class\s+(\w+)').firstMatch(line)?.group(1);
      } else if (line.isNotEmpty && !line.startsWith(RegExp(r'[\s#@)]'))) {
        pythonClass = null;
      }
      final method = RegExp(r'^ {4}(?:async\s+)?def\s+(\w+)').firstMatch(line);
      if (method != null && pythonClass != null) {
        _addDef(out, seen, 'method', '$pythonClass.${method.group(1)}', i);
        continue;
      }
    }
    if (lang == 'markdown' && line.startsWith('```')) {
      inBlockComment = !inBlockComment;
      continue;
    }
    if (inBlockComment) continue;
    var matched = false;
    for (final (rule, kind) in rules) {
      final m = rule.firstMatch(line);
      if (m == null) continue;
      if (kind.isEmpty) {
        _addDef(out, seen, _kindWord(m.group(1)!), m.group(2)!, i);
      } else {
        _addDef(
          out,
          seen,
          kind,
          kind == 'macro' ? '${m.group(1)!}!' : m.group(1)!,
          i,
        );
      }
      matched = true;
      break;
    }
    if (matched || !isC) continue;
    final joined = _joinSignature(lines, i);
    final m =
        (joined == null ? null : _cRules.last.$1.firstMatch(joined)) ??
        (header ? _cPrototype.firstMatch(joined ?? line) : null);
    if (m != null) _addDef(out, seen, 'function', m.group(1)!, i);
  }
  return out;
}

String _kindWord(String word) => switch (word) {
  'struct' || 'record' || 'union' || 'object' || 'actor' => 'class',
  'protocol' || 'trait' => 'interface',
  'mixin' => 'class',
  _ when word.startsWith('extension') && word.endsWith('type') => 'class',
  'module' => 'module',
  'extension' => 'extension',
  'typedef' || 'type' => 'type',
  _ => word,
};

void _addDef(
  List<RepoDef> out,
  Set<String> seen,
  String kind,
  String name,
  int index,
) {
  final clean = name.trim();
  if (clean.isEmpty || clean.length > 120) return;
  if (!seen.add('$kind\u0000$clean')) return;
  out.add(RepoDef(kind, clean, index + 1));
}

// ------------------------------------------------------------------- imports

class _Found {
  final internal = <String>[];
  final exports = <String>[], parts = <String>[];
  final external = <String>[];
}

class _Resolver {
  _Resolver(this.paths, Map<String, String?> texts) {
    for (final path in paths) {
      final name = path.split('/').last;
      (byName[name] ??= []).add(path);
      final text = texts[path];
      if (text == null) continue;
      if (name == 'pubspec.yaml') {
        final m = RegExp(r'^name:\s*([\w]+)', multiLine: true).firstMatch(text);
        if (m != null) dartPackages[m.group(1)!] = _dir(path);
      } else if (name == 'go.mod') {
        final m = RegExp(r'^module\s+(\S+)', multiLine: true).firstMatch(text);
        if (m != null) goModules[m.group(1)!] = _dir(path);
      } else if (name == 'project.godot') {
        godotRoots.add(_dir(path));
      } else if (name == 'Cargo.toml') {
        rustCrates.add(_dir(path));
        final m = RegExp(
          r'^\[package\][^\[]*?^name\s*=\s*"([^"]+)"',
          multiLine: true,
        ).firstMatch(text);
        if (m != null) {
          rustCrateNames[m.group(1)!.replaceAll('-', '_')] = _dir(path);
        }
      } else if (name == 'tsconfig.json' ||
          name == 'jsconfig.json' ||
          name == 'package.json') {
        _readJsAliases(_dir(path), name, text);
      }
    }
    for (final path in paths) {
      final dir = _dir(path);
      if (dir.isNotEmpty) dirs.add('$dir/');
      var d = dir;
      while (d.contains('/')) {
        d = d.substring(0, d.lastIndexOf('/'));
        dirs.add('$d/');
      }
    }
  }
  final Set<String> paths;
  final dirs = <String>{};
  final byName = <String, List<String>>{};
  final dartPackages = <String, String>{};
  final goModules = <String, String>{};
  final godotRoots = <String>[];
  final rustCrates = <String>[];

  /// Rust crate names (`godot_ffi`) to their folders.
  final rustCrateNames = <String, String>{};

  /// JS/TS import aliases: tsconfig `paths` and package.json `imports`.
  final jsAliases = <_JsAlias>[];

  void _readJsAliases(String dir, String name, String text) {
    Object? json;
    try {
      json = jsonDecode(_looseJson(text));
    } catch (_) {
      return;
    }
    if (json is! Map) return;
    if (name == 'package.json') {
      final imports = json['imports'];
      if (imports is! Map) return;
      for (final entry in imports.entries) {
        final target = _aliasTarget(entry.value);
        if (target != null) {
          jsAliases.add(
            _JsAlias(dir, entry.key as String, [_join(dir, target)]),
          );
        }
      }
      return;
    }
    final options = json['compilerOptions'];
    if (options is! Map) return;
    final base = _join(dir, (options['baseUrl'] as String?) ?? '.');
    final paths = options['paths'];
    if (paths is! Map) return;
    for (final entry in paths.entries) {
      final targets = [
        for (final t in (entry.value is List ? entry.value as List : const []))
          if (t is String && !t.contains('node_modules')) _join(base, t),
      ];
      if (targets.isNotEmpty) {
        jsAliases.add(_JsAlias(dir, entry.key as String, targets));
      }
    }
  }

  String? firstExisting(Iterable<String> candidates) {
    for (final c in candidates) {
      final n = _normalize(c);
      if (n != null && paths.contains(n)) return n;
    }
    return null;
  }
}

class _JsAlias {
  _JsAlias(this.scope, this.pattern, this.targets);

  /// Folder of the config that declares it; it applies to files below.
  final String scope;
  final String pattern;
  final List<String> targets;

  /// Targets for [spec], or null when the alias does not match it.
  List<String>? expand(String spec) {
    final star = pattern.indexOf('*');
    if (star < 0) return spec == pattern ? targets : null;
    final pre = pattern.substring(0, star);
    final post = pattern.substring(star + 1);
    if (!spec.startsWith(pre) ||
        !spec.endsWith(post) ||
        spec.length < pre.length + post.length) {
      return null;
    }
    final mid = spec.substring(pre.length, spec.length - post.length);
    return [for (final t in targets) t.replaceFirst('*', mid)];
  }
}

/// A package.json `imports` value: a path, or conditions holding one.
String? _aliasTarget(Object? value) {
  if (value is String) return value;
  if (value is Map) {
    for (final key in const ['import', 'default', 'types', 'node', 'require']) {
      final hit = _aliasTarget(value[key]);
      if (hit != null) return hit;
    }
  }
  return null;
}

/// tsconfig allows comments and trailing commas; strips both outside strings.
String _looseJson(String text) {
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final c = text[i];
    if (c == '"') {
      final start = i++;
      while (i < text.length && text[i] != '"') {
        if (text[i] == '\\') i++;
        i++;
      }
      out.write(text.substring(start, math.min(i + 1, text.length)));
      i++;
    } else if (text.startsWith('//', i)) {
      while (i < text.length && text[i] != '\n') {
        i++;
      }
    } else if (text.startsWith('/*', i)) {
      final end = text.indexOf('*/', i + 2);
      i = end < 0 ? text.length : end + 2;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString().replaceAllMapped(
    RegExp(r',(\s*[}\]])'),
    (m) => m.group(1)!,
  );
}

String _dir(String path) =>
    path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';

String _join(String dir, String rel) => dir.isEmpty ? rel : '$dir/$rel';

/// Collapses `.` and `..`; null when it climbs out of the repository.
String? _normalize(String path) {
  final out = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (out.isEmpty) return null;
      out.removeLast();
    } else {
      out.add(part);
    }
  }
  return out.join('/');
}

final _dartImport = RegExp(
  r'''^\s*(import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);
final _pyImport = RegExp(r'^\s*import\s+([\w., ]+)', multiLine: true);
final _pyFrom = RegExp(
  r'^\s*from\s+(\.*)([\w.]*)\s+import\s+([\w*, ()]+)',
  multiLine: true,
);
final _jsImport = RegExp(
  r'''(?:\bfrom\s*|\bimport\s*\(?\s*|\brequire\s*\(\s*)['"]([^'"\n]+)['"]''',
);
final _rustMod = RegExp(
  r'^\s*(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;',
  multiLine: true,
);
final _rustUse = RegExp(
  r'^\s*(?:pub(?:\([^)]*\))?\s+)?use\s+([^;]+);',
  multiLine: true,
);

/// Expands one `use` tree into paths: `a::{b, c::{d as e}}` gives `a::b` and
/// `a::c::d`. `self` inside braces names the prefix; `*` is dropped.
List<List<String>> _rustUsePaths(String tree) {
  final out = <List<String>>[];
  void walk(List<String> prefix, String part) {
    part = part.trim();
    if (part.isEmpty) return;
    final open = part.indexOf('{');
    if (open < 0) {
      final name = part.split(RegExp(r'\s+as\s+')).first.trim();
      final segs = name
          .split('::')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);
      final path = [...prefix];
      for (final seg in segs) {
        if (seg == '*') break;
        if (seg == 'self' && path.isNotEmpty) continue;
        path.add(seg);
      }
      if (path.isNotEmpty) out.add(path);
      return;
    }
    final head = part
        .substring(0, open)
        .split('::')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    final close = part.lastIndexOf('}');
    final inner = part.substring(open + 1, close < open ? part.length : close);
    var depth = 0, start = 0;
    for (var i = 0; i < inner.length; i++) {
      final c = inner[i];
      if (c == '{') depth++;
      if (c == '}') depth--;
      if (c == ',' && depth == 0) {
        walk([...prefix, ...head], inner.substring(start, i));
        start = i + 1;
      }
    }
    walk([...prefix, ...head], inner.substring(start));
  }

  walk(const [], tree.replaceAll(RegExp(r'//[^\n]*'), ''));
  return out;
}

final _rustExternCrate = RegExp(r'^\s*extern\s+crate\s+(\w+)', multiLine: true);
final _goImportBlock = RegExp(r'^import\s*\(([\s\S]*?)\)', multiLine: true);
final _goImportOne = RegExp(r'^import\s+(?:\w+\s+)?"([^"]+)"', multiLine: true);
final _cInclude = RegExp(
  r'^\s*#\s*include\s*([<"])([^>"]+)[>"]',
  multiLine: true,
);
final _jvmImport = RegExp(
  r'^\s*import\s+(?:static\s+)?([\w.]+)',
  multiLine: true,
);
final _swiftImport = RegExp(r'^\s*import\s+(\w+)', multiLine: true);
final _gdLoad = RegExp(r'''(?:preload|load)\s*\(\s*["']res://([^"']+)["']''');
final _gdExtends = RegExp(
  r'''^extends\s+["']res://([^"']+)["']''',
  multiLine: true,
);

_Found _imports(String lang, String path, String text, _Resolver r) {
  final found = _Found();
  final dir = _dir(path);
  void internal(String? target) {
    if (target != null) found.internal.add(target);
  }

  switch (lang) {
    case 'dart':
      for (final m in _dartImport.allMatches(text)) {
        final uri = m.group(2)!;
        void dartInternal(String? target) {
          internal(target);
          if (target == null) return;
          if (m.group(1) == 'export') found.exports.add(target);
          if (m.group(1) == 'part') found.parts.add(target);
        }

        if (uri.startsWith('dart:')) {
          found.external.add('dart:${uri.substring(5).split('/').first}');
        } else if (uri.startsWith('package:')) {
          final rest = uri.substring(8);
          final slash = rest.indexOf('/');
          if (slash < 0) continue;
          final pkg = rest.substring(0, slash);
          final root = r.dartPackages[pkg];
          if (root == null) {
            found.external.add(pkg);
          } else {
            dartInternal(
              r.firstExisting([
                _join(root, 'lib/${rest.substring(slash + 1)}'),
              ]),
            );
          }
        } else if (!uri.contains(':')) {
          dartInternal(r.firstExisting([_join(dir, uri)]));
        }
      }
    case 'python':
      List<String> moduleFiles(String base, String dotted) {
        final rel = dotted.replaceAll('.', '/');
        final stem = rel.isEmpty ? base : _join(base, rel);
        return ['$stem.py', '$stem/__init__.py', '$stem.pyi'];
      }
      String? absolute(String dotted) {
        // Repo root, a src/ layout, then this file's top folder.
        final roots = <String>{'', 'src', path.split('/').first, dir};
        for (final root in roots) {
          final hit = r.firstExisting(moduleFiles(root, dotted));
          if (hit != null) return hit;
        }
        return _pythonStdlib.contains(dotted.split('.').first)
            ? null
            : pythonModuleByName(r.byName, path, text, dotted);
      }
      for (final m in _pyImport.allMatches(text)) {
        for (final name in m.group(1)!.split(',')) {
          final dotted = name.trim().split(RegExp(r'\s+')).first;
          if (dotted.isEmpty) continue;
          final hit = absolute(dotted);
          if (hit != null) {
            internal(hit);
          } else {
            found.external.add(dotted.split('.').first);
          }
        }
      }
      for (final m in _pyFrom.allMatches(text)) {
        final dots = m.group(1)!.length;
        final dotted = m.group(2)!;
        if (dots > 0) {
          var base = dir;
          for (var i = 1; i < dots; i++) {
            base = _dir(base);
          }
          // `from . import a, b` imports submodules a and b.
          final names = dotted.isEmpty
              ? m.group(3)!.replaceAll(RegExp(r'[()]'), '').split(',')
              : [''];
          for (final name in names) {
            final sub = [
              dotted,
              name.trim().split(RegExp(r'\s+')).first,
            ].where((s) => s.isNotEmpty).join('.');
            internal(r.firstExisting(moduleFiles(base, sub)));
          }
        } else {
          // `from pkg import a` may name the module pkg/a.py.
          final modules = {
            for (final name
                in m.group(3)!.replaceAll(RegExp(r'[()]'), '').split(','))
              if (name.trim().split(RegExp(r'\s+')).first case final n
                  when n.isNotEmpty && n != '*')
                ?absolute('$dotted.$n'),
          };
          modules.forEach(internal);
          final hit =
              absolute(dotted) ??
              absolute(
                dotted.contains('.')
                    ? dotted.substring(0, dotted.lastIndexOf('.'))
                    : '\u0000',
              );
          if (hit != null) {
            internal(hit);
          } else if (dotted.isNotEmpty && modules.isEmpty) {
            found.external.add(dotted.split('.').first);
          }
        }
      }
    case 'javascript' || 'typescript':
      for (final m in _jsImport.allMatches(text)) {
        final spec = m.group(1)!;
        String? resolve(String base) {
          final stripped = base.replaceFirst(
            RegExp(r'\.(js|mjs|cjs|jsx)$'),
            '',
          );
          return r.firstExisting([
            base,
            for (final ext in const [
              'ts',
              'tsx',
              'js',
              'jsx',
              'mjs',
              'cjs',
              'mts',
              'd.ts',
            ])
              '$stripped.$ext',
            for (final ext in const ['ts', 'tsx', 'js', 'jsx'])
              '$base/index.$ext',
          ]);
        }

        if (spec.startsWith('.') || spec.startsWith('/')) {
          internal(
            resolve(
              spec.startsWith('/') ? spec.substring(1) : _join(dir, spec),
            ),
          );
          continue;
        }
        String? aliased;
        var aliasMatched = false;
        // Nearest config first, so a package's own aliases win.
        final aliases =
            r.jsAliases
                .where((a) => a.scope.isEmpty || path.startsWith('${a.scope}/'))
                .toList()
              ..sort((a, b) => b.scope.length.compareTo(a.scope.length));
        for (final alias in aliases) {
          final targets = alias.expand(spec);
          if (targets == null) continue;
          aliasMatched = true;
          for (final t in targets) {
            aliased ??= resolve(t);
          }
          if (aliased != null) break;
        }
        if (aliased != null) {
          internal(aliased);
        } else if (aliasMatched) {
          continue;
        } else if (!spec.contains(':') || spec.startsWith('node:')) {
          final parts = spec.replaceFirst('node:', '').split('/');
          found.external.add(
            spec.startsWith('@') && parts.length > 1
                ? '${parts[0]}/${parts[1]}'
                : parts[0],
          );
        }
      }
    case 'rust':
      final stem = path.split('/').last.replaceFirst(RegExp(r'\.rs$'), '');
      final modDir = {'mod', 'lib', 'main'}.contains(stem)
          ? dir
          : _join(dir, stem);
      final elsewhere = rustPathModules(text);
      for (final rel in elsewhere.values) {
        final target = _normalize(_join(dir, rel));
        if (target != null) internal(r.firstExisting([target]));
      }
      for (final m in _rustMod.allMatches(text)) {
        final name = m.group(1)!;
        if (elsewhere.containsKey(name)) continue;
        internal(
          r.firstExisting([
            _join(modDir, '$name.rs'),
            _join(modDir, '$name/mod.rs'),
          ]),
        );
      }
      final crateRoot = r.rustCrates
          .where((c) => c.isEmpty || path.startsWith('$c/'))
          .fold<String?>(
            null,
            (best, c) => best == null || c.length > best.length ? c : best,
          );
      // Longest module prefix of [parts] under [src]: `a/b.rs`, `a/b/mod.rs`.
      String? modulePath(String src, List<String> parts) {
        for (var n = parts.length; n >= 1; n--) {
          final rel = parts.sublist(0, n).join('/');
          final hit = r.firstExisting([
            _join(src, '$rel.rs'),
            _join(src, '$rel/mod.rs'),
          ]);
          if (hit != null) return hit;
        }
        return null;
      }

      for (final m in _rustUse.allMatches(text)) {
        for (final parts in _rustUsePaths(m.group(1)!)) {
          final head = parts.first;
          if (head == 'crate' && crateRoot != null) {
            internal(modulePath(_join(crateRoot, 'src'), parts.sublist(1)));
          } else if (head == 'self' || head == 'super') {
            var base = modDir;
            var rest = parts;
            while (rest.isNotEmpty && rest.first == 'super') {
              base = _dir(base);
              rest = rest.sublist(1);
            }
            if (rest.isNotEmpty && rest.first == 'self') rest = rest.sublist(1);
            if (rest.isNotEmpty) internal(modulePath(base, rest));
          } else if (r.rustCrateNames.containsKey(head)) {
            final src = _join(r.rustCrateNames[head]!, 'src');
            internal(
              modulePath(src, parts.sublist(1)) ??
                  r.firstExisting([_join(src, 'lib.rs')]),
            );
          } else if (!{'std', 'core', 'alloc'}.contains(head)) {
            // `use base::*` after `mod base;` names a child module.
            final child = modulePath(modDir, parts);
            if (child != null) {
              internal(child);
            } else {
              found.external.add(head);
            }
          }
        }
      }
      for (final m in _rustExternCrate.allMatches(text)) {
        found.external.add(m.group(1)!);
      }
    case 'go':
      final specs = <String>[
        for (final m in _goImportOne.allMatches(text)) m.group(1)!,
        for (final block in _goImportBlock.allMatches(text))
          for (final m in RegExp(r'"([^"]+)"').allMatches(block.group(1)!))
            m.group(1)!,
      ];
      for (final spec in specs) {
        var hit = false;
        for (final entry in r.goModules.entries) {
          if (spec == entry.key || spec.startsWith('${entry.key}/')) {
            final rel = spec
                .substring(entry.key.length)
                .replaceFirst(RegExp('^/'), '');
            final folder = _join(entry.value, rel);
            if (r.dirs.contains('$folder/')) internal('$folder/');
            hit = true;
            break;
          }
        }
        if (!hit && spec.contains('.')) {
          found.external.add(spec.split('/').take(3).join('/'));
        }
      }
    case 'c' || 'cpp':
      for (final m in _cInclude.allMatches(text)) {
        final spec = m.group(2)!;
        final local = r.firstExisting([
          _join(dir, spec),
          spec,
          'include/$spec',
          'src/$spec',
        ]);
        if (local != null) {
          internal(local);
        } else if (m.group(1) == '"') {
          final same = r.byName[spec.split('/').last];
          if (same != null && same.length == 1) internal(same.single);
        }
      }
    case 'java' || 'kotlin':
      for (final m in _jvmImport.allMatches(text)) {
        final dotted = m.group(1)!;
        final rel = dotted.replaceAll('.', '/');
        final name = rel.split('/').last;
        String? hit;
        for (final ext in const ['kt', 'java']) {
          for (final candidate in r.byName['$name.$ext'] ?? const <String>[]) {
            if (candidate.endsWith('$rel.$ext')) hit ??= candidate;
          }
        }
        if (hit != null) {
          internal(hit);
        } else {
          found.external.add(dotted.split('.').take(2).join('.'));
        }
      }
    case 'swift':
      for (final m in _swiftImport.allMatches(text)) {
        found.external.add(m.group(1)!);
      }
    case 'gdscript':
      final root = r.godotRoots
          .where((g) => g.isEmpty || path.startsWith('$g/'))
          .fold<String?>(
            null,
            (best, g) => best == null || g.length > best.length ? g : best,
          );
      if (root != null) {
        for (final m in [
          ..._gdLoad.allMatches(text),
          ..._gdExtends.allMatches(text),
        ]) {
          internal(r.firstExisting([_join(root, m.group(1)!)]));
        }
      }
  }
  return found;
}

// ------------------------------------------------------------------- summary

String _files(int n) => n == 1 ? '1 file' : '$n files';

String _short(String? sha) => sha == null
    ? 'unpinned'
    : sha.substring(0, sha.length < 7 ? sha.length : 7);

/// The first line of every repo map answer (docs/graph-format.md rule 2):
/// which commit and date it shows. The state is `current` or `behind` only
/// when the caller knows the repository's head ([head]); otherwise the map is
/// labelled "as of" its date.
String repoMapFreshness(RepoMap map, {String? date, String? head}) {
  final when = date ?? map.at;
  final line = 'Map of ${map.repo} at ${_short(map.commit)}';
  if (head != null && map.commit != null) {
    return '$line${when == null ? '' : ', $when'}; state: '
        '${head == map.commit ? 'current' : 'behind (head ${_short(head)})'}';
  }
  return when == null ? '$line; state: unknown' : '$line, as of $when';
}

/// A plain-text overview within [budget] characters, for the CLI and MCP:
/// areas with what they depend on, the most imported files, outside packages.
/// With [area], that area's files instead, most imported first.
String repoMapSummary(RepoMap map, {String? area, int budget = 6000}) {
  final out = StringBuffer();
  bool add(String line) {
    if (out.length + line.length + 1 > budget) {
      if (out.length + 2 <= budget) out.writeln('…');
      return false;
    }
    out.writeln(line);
    return true;
  }

  final code = map.langs;
  final codeFiles = code.values.fold(0, (s, n) => s + n);
  final langLine = code.entries
      .take(4)
      .map(
        (e) =>
            '${e.key} ${(100 * e.value / (codeFiles == 0 ? 1 : codeFiles)).round()}%',
      )
      .join(', ');
  add(
    '${map.repo} @ ${_short(map.commit)} · ${map.files.length} files · '
    '${map.lines} lines${langLine.isEmpty ? '' : ' · $langLine'}',
  );
  if (map.readme != null) add('README: ${map.readme}');
  final change = map.change;
  if (change != null) {
    add('Since ${_short(change.from)}: ${change.summary}');
    if (area == null && !change.isEmpty) {
      final named = [
        ...change.added.take(5).map((p) => '+$p'),
        ...change.removed.take(3).map((p) => '-$p'),
        ...change.changed.take(5).map((p) => '~$p'),
      ];
      if (named.isNotEmpty) add('  ${named.join(', ')}');
    }
  }
  final dead = map.dead;
  if (dead != null && area == null && dead.declarations.isNotEmpty) {
    add(
      'Unused or used only by tests: ${dead.declarations.length} declarations, '
      '${dead.files.length} files. Largest: '
      '${dead.declarations.take(5).map((d) => '${d.path}#${d.name}').join(', ')}',
    );
  }
  if (area != null) {
    final files = map.files.where((f) => f.area == area).toList()
      ..sort(
        (a, b) => b.importedBy != a.importedBy
            ? b.importedBy.compareTo(a.importedBy)
            : a.path.compareTo(b.path),
      );
    if (files.isEmpty) {
      add(
        'No area named "$area". Areas: ${map.areas.map((a) => a.id).join(', ')}',
      );
      return out.toString();
    }
    final uses = map.areaEdges
        .where((e) => e.from == area)
        .map((e) => '${e.to} (${e.count})');
    final usedBy = map.areaEdges
        .where((e) => e.to == area)
        .map((e) => '${e.from} (${e.count})');
    add('Area $area: ${_files(files.length)}');
    if (uses.isNotEmpty) add('Uses: ${uses.join(', ')}');
    if (usedBy.isNotEmpty) add('Used by: ${usedBy.join(', ')}');
    for (final f in files) {
      final defs = f.mainDefs
          .take(8)
          .map((d) => '${d.kind} ${d.name}:${d.line}');
      if (!add(
        '- ${f.path} (${f.lang}, ${f.lines} lines${f.importedBy > 0 ? ', imported by ${f.importedBy}' : ''})'
        '${defs.isEmpty ? '' : ': ${defs.join(', ')}'}',
      )) {
        break;
      }
    }
    return out.toString();
  }
  add('Areas (files, main language, uses):');
  var cut = false;
  for (final a in map.areas) {
    final uses = map.areaEdges
        .where((e) => e.from == a.id)
        .take(4)
        .map((e) => '${e.to} (${e.count})');
    if (!add(
      '- ${a.id}: ${_files(a.files)}${a.mainLang == null ? '' : ', ${a.mainLang}'}'
      '${uses.isEmpty ? '' : ' → ${uses.join(', ')}'}',
    )) {
      cut = true;
      break;
    }
  }
  if (!cut) {
    final ranked = map.files.where((f) => f.importedBy > 0).toList()
      ..sort(
        (a, b) => b.importedBy != a.importedBy
            ? b.importedBy.compareTo(a.importedBy)
            : a.path.compareTo(b.path),
      );
    if (ranked.isNotEmpty && add('Most imported files:')) {
      for (final f in ranked.take(15)) {
        final defs = f.mainDefs.take(4).map((d) => d.name);
        if (!add(
          '- ${f.path} (${f.importedBy})${defs.isEmpty ? '' : ': ${defs.join(', ')}'}',
        )) {
          cut = true;
          break;
        }
      }
    }
  }
  if (!cut && map.external.isNotEmpty) {
    add(
      'Outside packages: ${map.external.entries.take(15).map((e) => '${e.key} (${e.value})').join(', ')}',
    );
  }
  return out.toString();
}

// ------------------------------------------------------------ task files

/// A file a task names in its `files` property.
typedef TaskFile = ({String path, String? decl});

/// The files of a task's `files` property: comma-separated repository paths,
/// each optionally `path#declaration`, once each in the written order.
List<TaskFile> parseTaskFiles(Object? value) {
  final out = <TaskFile>{};
  for (final part in (value is List ? value.join(',') : '${value ?? ''}').split(
    ',',
  )) {
    final hash = part.indexOf('#');
    var path = (hash < 0 ? part : part.substring(0, hash)).trim();
    while (path.startsWith('./') || path.startsWith('/')) {
      path = path.substring(path.indexOf('/') + 1);
    }
    final decl = hash < 0 ? '' : part.substring(hash + 1).trim();
    if (path.isNotEmpty) {
      out.add((path: path, decl: decl.isEmpty ? null : decl));
    }
  }
  return out.toList();
}

// ------------------------------------------------------------ note mentions

/// A file of a mapped repository that a note names by path.
class RepoFileMention {
  const RepoFileMention(this.repo, this.path, {this.line});

  /// `owner/name`.
  final String repo;
  final String path;

  /// From `path:81` in the note.
  final int? line;
}

/// Paths a note can name: at least one folder and a file extension, with an
/// optional `:line`. Bare names (`README.md`) are left out: in a vault scan
/// they matched the wrong repository far more often than the right one.
final _mentionedPath = RegExp(
  r'(?<![\w/.-])((?:[\w.-]+/)+[\w.-]*\w\.[A-Za-z0-9]{1,8})(?::(\d+))?(?![\w/])',
);

/// File paths of mapped repositories, for finding the files a note names.
/// A note's path matches a file exactly, or as the end of exactly one file's
/// path in that repository (`src/repo_map.dart` for
/// `packages/anthorum_core/lib/src/repo_map.dart`).
class RepoPathIndex {
  final _exact = <String, Map<String, String>>{};
  final _suffix = <String, Map<String, String?>>{};

  bool get isEmpty => _exact.isEmpty;
  Iterable<String> get repos => _exact.keys;

  /// Adds (or replaces) [repo]'s files.
  void add(String repo, Iterable<String> paths) {
    final exact = <String, String>{};
    final suffix = <String, String?>{};
    for (final path in paths) {
      exact[path.toLowerCase()] = path;
      final parts = path.split('/');
      for (var i = 1; i < parts.length - 1; i++) {
        final key = parts.sublist(i).join('/').toLowerCase();
        // Two files with the same ending make it ambiguous: null.
        suffix[key] = suffix.containsKey(key) ? null : path;
      }
    }
    _exact[repo] = exact;
    _suffix[repo] = suffix;
  }

  /// Files [text] names, once each per repository, in order of first mention.
  List<RepoFileMention> mentionsIn(String text) {
    if (_exact.isEmpty || !text.contains('/')) return const [];
    final out = <RepoFileMention>[];
    final seen = <String>{};
    for (final m in _mentionedPath.allMatches(text)) {
      var token = m.group(1)!;
      while (token.startsWith('./')) {
        token = token.substring(2);
      }
      final key = token.toLowerCase();
      // URLs name pages, not files of a checkout.
      if (m.start >= 3 && text.substring(m.start - 3, m.start) == '://') {
        continue;
      }
      for (final repo in _exact.keys) {
        final path = _exact[repo]![key] ?? _suffix[repo]![key];
        if (path == null || !seen.add('$repo\u0000$path')) continue;
        out.add(
          RepoFileMention(repo, path, line: int.tryParse(m.group(2) ?? '')),
        );
      }
    }
    return out;
  }
}

/// Calls from each top-level declaration of the Dart source [text] to names
/// in [names], one per (from, name) at its first line. `X.y(` counts as a
/// call to X only when X is in [types] (a constructor or static member).
List<RepoCall> dartCallSites(
  String text,
  List<RepoDef> defs, {
  required Set<String> names,
  required Set<String> types,
}) {
  final lines = _dartCode(text).split('\n');
  final starts = {
    for (final d in defs.reversed)
      if (d.kind != 'heading') d.line: d,
  };
  const skip = {
    'if',
    'for',
    'while',
    'switch',
    'catch',
    'assert',
    'super',
    'this',
    'return',
    'await',
    'new',
    'const',
    'throw',
    'yield',
    'else',
    'case',
    'in',
    'do',
    'when',
    'is',
    'as',
    'on',
    'try',
    'sync',
    'async',
    'final',
    'var',
    'late',
    'void',
    'factory',
    'get',
    'set',
    'operator',
    'typedef',
    'required',
    'covariant',
    'external',
    'static',
    'abstract',
    'extends',
    'with',
    'implements',
    'Function',
  };
  const allowed = {
    'return',
    'await',
    'new',
    'const',
    'throw',
    'yield',
    'else',
    'in',
    'do',
    'when',
  };
  final out = <RepoCall>[], seen = <String>{};
  RepoDef? from;
  var declSeen = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (_dartItemStart.hasMatch(line)) {
      from = starts[i + 1];
      declSeen = false;
    }
    if (from == null || !line.contains('(')) continue;
    for (final m in _dartCallsIn(line)) {
      final (:name, :member, :start, :end) = m;
      if (skip.contains(name)) continue;
      if (member != null ? !types.contains(name) : !names.contains(name)) {
        continue;
      }
      final before = line.substring(0, start).trimRight();
      final word = _dartLastWord.firstMatch(before);
      if (word != null && !allowed.contains(word.group(1))) continue;
      // `String? f(` and `List<int> f(` declare; `c ? f(` and `a > f(` call.
      if (_dartTypeEnd.hasMatch(before)) continue;
      // The declaration itself (first on its own line; a recursive call
      // later on that line counts), or a constructor declaration.
      if (name == from.name &&
          ((i + 1 == from.line && !declSeen) ||
              (from.kind != 'function' &&
                  _dartCtorStart.hasMatch(line.substring(0, start))))) {
        declSeen = true;
        continue;
      }
      // `Foo() => ...` in a switch arm, or a local `helper() {`: not a call.
      if (_dartDeclAfter.hasMatch(_afterParens(line, end))) continue;
      if (seen.add('${from.name}\u0000$name')) {
        out.add(RepoCall(from.name, name, i + 1));
      }
    }
  }
  return out;
}

/// Type uses in the Dart source [text]: for each top-level declaration, the
/// names in [types] it writes outside a call, one per (declaration, type) at
/// its first line. `X(`, `X<T>(`, `X.y` and `@X` are calls, members or
/// annotations, not type uses; a declaration naming itself is left out.
List<RepoCall> dartTypeUses(
  String text,
  List<RepoDef> defs, {
  required Set<String> types,
}) {
  final lines = _dartCode(text).split('\n');
  final starts = {
    for (final d in defs.reversed)
      if (d.kind != 'heading') d.line: d,
  };
  final out = <RepoCall>[], seen = <String>{};
  RepoDef? from;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (_dartItemStart.hasMatch(line)) from = starts[i + 1];
    if (from == null) continue;
    for (final m in _dartIdent.allMatches(line)) {
      final name = m[1]!;
      if (name == from.name || !types.contains(name)) continue;
      var j = m.end;
      while (j < line.length && line.codeUnitAt(j) == 0x20) {
        j++;
      }
      if (j < line.length && line.codeUnitAt(j) == 0x3C) {
        // `X<T>(` constructs; `X<T> name` is a type.
        var depth = 0;
        for (; j < line.length; j++) {
          final c = line.codeUnitAt(j);
          if (c == 0x3C) depth++;
          if (c == 0x3E && --depth == 0) break;
        }
        j++;
        while (j < line.length && line.codeUnitAt(j) == 0x20) {
          j++;
        }
      }
      if (j < line.length &&
          (line.codeUnitAt(j) == 0x28 || line.codeUnitAt(j) == 0x2E)) {
        continue;
      }
      if (seen.add('${from.name}\u0000$name')) {
        out.add(RepoCall(from.name, name, i + 1));
      }
    }
  }
  return out;
}

final _dartIdent = RegExp(r'(?<![\w$.@])([A-Za-z_$][\w$]*)');

bool _identUnit(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == 0x24;

/// `name(`, `name<T>(` and `Type.member(` on one line of masked Dart code,
/// read backwards from each `(`: [start] is where the name begins, [end] just
/// after the `(`. A name after a single `.` or a `..` cascade (a member of an
/// object) or after `@` (an annotation) is left out; a `...` spread is kept.
Iterable<({String name, String? member, int start, int end})> _dartCallsIn(
  String line,
) sync* {
  var p = line.indexOf('(');
  while (p >= 0) {
    var j = p - 1;
    while (j >= 0 && line.codeUnitAt(j) == 0x20) {
      j--;
    }
    if (j >= 0 && line.codeUnitAt(j) == 0x3E) {
      // Type arguments: `<...>`, nested.
      var depth = 0;
      for (; j >= 0; j--) {
        final c = line.codeUnitAt(j);
        if (c == 0x3E) depth++;
        if (c == 0x3C && --depth == 0) break;
        if (c == 0x28 || c == 0x29 || c == 0x3B || c == 0x3D) j = 0;
      }
      j--;
      while (j >= 0 && line.codeUnitAt(j) == 0x20) {
        j--;
      }
    }
    String? word() {
      final end = j + 1;
      while (j >= 0 && _identUnit(line.codeUnitAt(j))) {
        j--;
      }
      if (j + 1 == end) return null;
      final c = line.codeUnitAt(j + 1);
      if (c >= 0x30 && c <= 0x39) return null;
      return line.substring(j + 1, end);
    }

    final next = p + 1;
    var name = word();
    String? member;
    if (name != null &&
        j > 0 &&
        line.codeUnitAt(j) == 0x2E &&
        _identUnit(line.codeUnitAt(j - 1))) {
      member = name;
      j--;
      name = word();
    }
    final dots = j >= 2 && line.startsWith('...', j - 2) ? 3 : 0;
    final c = j >= 0 ? line.codeUnitAt(j) : 0x20;
    if (name != null && (c != 0x2E || dots == 3) && c != 0x40) {
      yield (name: name, member: member, start: j + 1, end: next);
    }
    p = line.indexOf('(', next);
  }
}

final _dartItemStart = RegExp(r'^[A-Za-z_$(]');
final _dartLastWord = RegExp(r'(?<![\w$])([\w$]+)$');
final _dartTypeEnd = RegExp(r'(?:[\w$>]\?|[^=\- ]>)$');
final _dartCtorStart = RegExp(r'^\s*(?:const\s+)?$');
final _dartDeclAfter = RegExp(r'^\s*(?:=>|(?:async\*?|sync\*)?\s*\{)');

/// The rest of [line] after the parenthesis opened just before [start] closes;
/// empty when it does not close on this line.
String _afterParens(String line, int start) {
  var depth = 1;
  for (var i = start; i < line.length; i++) {
    final c = line.codeUnitAt(i);
    if (c == 0x28) depth++;
    if (c == 0x29 && --depth == 0) return line.substring(i + 1);
  }
  return '';
}

/// [_dartCode] for readers of names (dead_code.dart): string contents go to
/// [strings], and `$name` interpolation stays code like `${...}`.
String dartCodeAndStrings(String text, StringSink strings) =>
    _dartCode(text, strings: strings);

/// [text] with comments and string contents blanked to spaces (line breaks
/// kept); code inside `${...}` stays, since it can hold calls.
String _dartCode(String text, {StringSink? strings}) {
  final s = text.codeUnits;
  final out = List<int>.of(s);
  final n = s.length;
  const slash = 0x2F, star = 0x2A, quote1 = 0x27, quote2 = 0x22;
  const backslash = 0x5C, dollar = 0x24, open = 0x7B, close = 0x7D;
  const newline = 0x0A, cr = 0x0D, space = 0x20;
  bool ident(int c) =>
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F ||
      c == dollar;
  void blank(int from, int to) {
    for (var k = from; k < to && k < n; k++) {
      if (s[k] != newline && s[k] != cr) out[k] = space;
    }
  }

  var i = 0;
  bool at(int k, int c) => k < n && s[k] == c;
  late void Function(bool interpolation) code;
  void string(bool raw) {
    if (raw) blank(i, ++i);
    final q = s[i];
    final triple = at(i + 1, q) && at(i + 2, q);
    final width = triple ? 3 : 1;
    blank(i, i += width);
    while (i < n) {
      final c = s[i];
      if (c == q && (!triple || (at(i + 1, q) && at(i + 2, q)))) {
        blank(i, i += width);
        strings?.write('\n');
        return;
      }
      if (!triple && c == newline) return;
      if (!raw && c == backslash) {
        strings?.write(' ');
        blank(i, i += 2);
        continue;
      }
      if (!raw && c == dollar && at(i + 1, open)) {
        blank(i, i += 2);
        strings?.write(' ');
        code(true);
        continue;
      }
      if (strings != null && !raw && c == dollar) {
        var j = i + 1;
        while (j < n && s[j] != dollar && ident(s[j])) {
          j++;
        }
        if (j > i + 1) {
          strings.write(' ');
          blank(i, i + 1); // the `$`, so the name reads as written
          i = j;
          continue;
        }
      }
      strings?.writeCharCode(c);
      blank(i, ++i);
    }
  }

  code = (bool interpolation) {
    var depth = 0;
    while (i < n) {
      final c = s[i];
      if (c == slash && at(i + 1, slash)) {
        final from = i;
        while (i < n && s[i] != newline) {
          i++;
        }
        blank(from, i);
        continue;
      }
      if (c == slash && at(i + 1, star)) {
        final from = i;
        var nested = 0;
        while (i < n) {
          if (s[i] == slash && at(i + 1, star)) {
            nested++;
            i += 2;
          } else if (s[i] == star && at(i + 1, slash)) {
            i += 2;
            if (--nested == 0) break;
          } else {
            i++;
          }
        }
        blank(from, i);
        continue;
      }
      final raw =
          (c == 0x72 || c == 0x52) &&
          (at(i + 1, quote1) || at(i + 1, quote2)) &&
          (i == 0 || !ident(s[i - 1]));
      if (raw || c == quote1 || c == quote2) {
        string(raw);
        continue;
      }
      if (interpolation && c == open) depth++;
      if (interpolation && c == close) {
        if (depth == 0) {
          blank(i, ++i);
          return;
        }
        depth--;
      }
      i++;
    }
  };
  code(false);
  return String.fromCharCodes(out);
}
