import 'dart:convert';

import 'extension_settings.dart'
    show builtInExtensionSummaries, optionalBuiltInExtensions;

/// The extension registry (CX.7, decision 0057): `registry/index.json` on the
/// app repository's main branch, read by Settings > Extensions > Browse. A copy ships
/// with the app, so Browse works offline and before the first fetch.
const extensionRegistryRepo = 'anthorum/anthorum';
const extensionRegistryPath = 'registry/index.json';

/// The market: a second registry in its own repository, for vault and other
/// packs ([mergeRegistries]).
const extensionMarketRepo = 'anthorum/market';
const extensionMarketPath = 'index.json';

/// One extension on offer: a first-party extension (`kind: builtin`,
/// installed by switching it on) or a `.anthorumpack` published as a GitHub
/// release: `kind: pack` (installed from [repo]'s [tag] or latest release) or
/// `kind: vault`, a pack that is a whole vault.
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
    this.tag,
    this.version,
    this.sha256,
  });

  final String id, kind, name, summary, category, author;

  /// `owner/repo` whose release carries the `.anthorumpack` (not built-ins).
  final String? repo;

  /// Where it shows up once installed, one line each.
  final List<String> adds;

  /// What it may touch, one line each.
  final List<String> permissions;

  /// The release holding the pack, the pack's version and the asset's digest:
  /// always set for a vault, optional for a pack.
  final String? tag, version, sha256;

  bool get isBuiltin => kind == 'builtin';
  bool get isVault => kind == 'vault';
}

final _repoPattern = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');
final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

final _tagPattern = RegExp(r'^[A-Za-z0-9._-]+$');
final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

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
    if (id is! String || !_idPattern.hasMatch(id)) continue;
    if (name is! String || name.trim().isEmpty) continue;
    final repo = raw['repo'];
    if (kind == 'builtin') {
      if (!optionalBuiltInExtensions.containsKey(id)) continue;
    } else if (kind == 'pack' || kind == 'vault') {
      if (repo is! String || !_repoPattern.hasMatch(repo)) continue;
      // A vault needs all three; a pack may leave any out, never garble one.
      bool ok(String key, bool Function(String) valid) {
        final value = raw[key];
        if (value == null) return kind == 'pack';
        return value is String && valid(value);
      }

      if (!ok('tag', _tagPattern.hasMatch) ||
          !ok('version', (v) => v.trim().isNotEmpty) ||
          !ok('sha256', _sha256Pattern.hasMatch)) {
        continue;
      }
    } else {
      continue;
    }
    // Only a good entry takes the id: a broken one must not hide it.
    if (!seen.add(id)) continue;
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
        repo: kind == 'builtin' ? null : repo as String,
        tag: kind == 'builtin' ? null : raw['tag'] as String?,
        version: kind == 'builtin' ? null : raw['version'] as String?,
        sha256: kind == 'builtin' ? null : raw['sha256'] as String?,
        adds: _lines(raw['adds']),
        permissions: _lines(raw['permissions']),
      ),
    );
  }
  return entries;
}

/// [shipped] first, then the [market] entries whose id is free. The market's
/// built-ins are dropped, so it can never replace or add one.
List<RegistryEntry> mergeRegistries(
  List<RegistryEntry> shipped,
  List<RegistryEntry> market,
) {
  final taken = {for (final e in shipped) e.id};
  return [
    ...shipped,
    for (final e in market)
      if (!e.isBuiltin && taken.add(e.id)) e,
  ];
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
