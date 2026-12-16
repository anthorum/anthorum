import 'dart:convert';

import 'extension_settings.dart'
    show builtInExtensionSummaries, optionalBuiltInExtensions;

/// The extension registry (CX.7, decision 0057): `registry/index.json` on the
/// TypstSeq main branch, read by Settings > Extensions > Browse. A copy ships
/// with the app, so Browse works offline and before the first fetch.
const extensionRegistryRepo = 'berlogabob/TypstSeq';
const extensionRegistryPath = 'registry/index.json';

/// One extension on offer: a first-party extension (`kind: builtin`,
/// installed by switching it on) or a `.tylogpack` published as a GitHub
/// release (`kind: pack`, installed from [repo]'s latest release).
class RegistryEntry {
  const RegistryEntry({
    required this.id,
    required this.kind,
    required this.name,
    required this.summary,
    this.category = 'Other',
    this.author = '',
    this.repo,
    this.adds = const [],
    this.permissions = const [],
  });

  final String id, kind, name, summary, category, author;

  /// `owner/repo` whose latest release carries the `.tylogpack` (packs only).
  final String? repo;

  /// Where it shows up once installed, one line each.
  final List<String> adds;

  /// What it may touch, one line each.
  final List<String> permissions;

  bool get isBuiltin => kind == 'builtin';
}

final _repoPattern = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');
final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

List<String> _lines(Object? value) => [
  if (value is List)
    for (final line in value)
      if (line is String && line.trim().isNotEmpty) line.trim(),
];

/// Reads a registry file. Throws [FormatException] when the file itself is
/// wrong; a single bad entry is skipped, so one broken pull request never
/// empties Browse. A built-in this app does not know (a newer app's) is
/// skipped too.
List<RegistryEntry> parseExtensionRegistry(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const FormatException('Registry is not valid JSON');
  }
  if (json is! Map || json['schema'] != 1 || json['entries'] is! List) {
    throw const FormatException('Not a schema 1 extension registry');
  }
  final seen = <String>{};
  final entries = <RegistryEntry>[];
  for (final raw in json['entries'] as List) {
    if (raw is! Map) continue;
    final id = raw['id'], kind = raw['kind'], name = raw['name'];
    if (id is! String || !_idPattern.hasMatch(id) || !seen.add(id)) continue;
    if (name is! String || name.trim().isEmpty) continue;
    final repo = raw['repo'];
    if (kind == 'builtin') {
      if (!optionalBuiltInExtensions.containsKey(id)) continue;
    } else if (kind == 'pack') {
      if (repo is! String || !_repoPattern.hasMatch(repo)) continue;
    } else {
      continue;
    }
    String text(String key, String fallback) {
      final value = raw[key];
      return value is String && value.trim().isNotEmpty
          ? value.trim()
          : fallback;
    }

    entries.add(
      RegistryEntry(
        id: id,
        kind: kind as String,
        name: name.trim(),
        summary: text('summary', builtInExtensionSummaries[id] ?? ''),
        category: text('category', 'Other'),
        author: text('author', ''),
        repo: kind == 'pack' ? repo as String : null,
        adds: _lines(raw['adds']),
        permissions: _lines(raw['permissions']),
      ),
    );
  }
  return entries;
}

/// Every built-in, even one the registry file leaves out, so Browse always
/// lists the full set; registry entries keep their order and details.
List<RegistryEntry> withAllBuiltins(List<RegistryEntry> entries) => [
  ...entries,
  for (final MapEntry(key: id, value: name)
      in optionalBuiltInExtensions.entries)
    if (!entries.any((e) => e.isBuiltin && e.id == id))
      RegistryEntry(
        id: id,
        kind: 'builtin',
        name: name,
        summary: builtInExtensionSummaries[id] ?? '',
        author: 'Anthorum',
      ),
];

/// Entries whose name, summary, category or author contains [query].
List<RegistryEntry> searchExtensionRegistry(
  List<RegistryEntry> entries,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return entries;
  return [
    for (final e in entries)
      if ([
        e.name,
        e.summary,
        e.category,
        e.author,
      ].any((field) => field.toLowerCase().contains(q)))
        e,
  ];
}
