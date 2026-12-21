// Derive repository claims and write one file per area.
// See docs/graph-format.md section 2 for where derived claims live.

import 'dart:convert';

import 'graph_claims.dart';
import 'repo_map.dart';
import 'storage.dart';

/// Vault path of the claim file for one area of repository [repo] (`owner/name`).
String repoAreaClaimPath(String repo, String area) =>
    claimFilePath('$repo:$area');

/// Claims the repo map states. Empty when map.repo contains no '/'.
List<Claim> repoMapClaims(RepoMap map, {required String at}) {
  if (!map.repo.contains('/')) return [];
  final claims = <String, Claim>{};
  for (final f in map.files) {
    if (f.sha == null) continue;
    final id = '${map.repo}:${f.path}';
    void add(String relation, String object, {int? line, String? why}) {
      final claim = Claim(
        s: id,
        r: relation,
        o: object,
        src: ClaimSource(id: id, sha: f.sha, line: line),
        by: 'parser:repo-map@${map.rules}',
        sure: why == null ? 'extracted' : 'inferred',
        why: why,
        at: at,
      );
      final old = claims[claim.key];
      if (old == null ||
          (line != null && old.src.line != null && line < old.src.line!)) {
        claims[claim.key] = claim;
      }
    }

    for (final d in f.defs) {
      if (d.kind != 'heading') add('declares', '$id#${d.name}', line: d.line);
    }
    for (final target in f.imports) {
      // shortcut: Go folder imports are skipped, add per-file claims when call edges (GF.2b) need them.
      if (!target.endsWith('/')) add('imports', '${map.repo}:$target');
    }
    for (final name in f.external) {
      add('imports', '?$name', why: 'outside the repository');
    }
    add('part_of', map.repo);
  }
  return claims.values.toList();
}

/// Claim file path to file text, one file per area containing claims.
Map<String, String> repoMapClaimFiles(RepoMap map, {required String at}) {
  final areas = {for (final f in map.files) '${map.repo}:${f.path}': f.area};
  final grouped = <String, List<Claim>>{};
  for (final claim in repoMapClaims(map, at: at)) {
    final path = repoAreaClaimPath(map.repo, areas[claim.src.id]!);
    (grouped[path] ??= []).add(claim);
  }
  return {for (final e in grouped.entries) e.key: claimFileText(e.value)};
}

class RepoClaimsWrite {
  const RepoClaimsWrite({
    required this.written,
    required this.unchanged,
    required this.deleted,
    required this.claims,
  });
  final int written, unchanged, deleted, claims;
  @override
  String toString() =>
      '$claims claims: $written files written, $unchanged unchanged, $deleted deleted';
}

/// Writes changed area files and removes obsolete files for [repo].
Future<RepoClaimsWrite> writeRepoClaimFiles(
  VaultStorage storage,
  String repo,
  Map<String, String> files,
) async {
  for (final dir in ['_system', '_system/derived', graphClaimsDir]) {
    if (!await storage.exists(dir)) await storage.createDirectory(dir);
  }
  var written = 0, unchanged = 0, deleted = 0, claims = 0;
  for (final e in files.entries) {
    claims += const LineSplitter()
        .convert(e.value)
        .where((line) => line.isNotEmpty)
        .length;
    var text = e.value;
    if (await storage.exists(e.key)) {
      final old = utf8.decode(
        await storage.readBytes(e.key),
        allowMalformed: true,
      );
      // A claim keeps the date it was first recorded, so a new map date does
      // not rewrite the files of unchanged sources. `at` follows every field
      // that orders the lines, so the order stays the same.
      final kept = {
        for (final line in const LineSplitter().convert(old))
          _undated(line): line,
      };
      text = const LineSplitter()
          .convert(text)
          .map((line) => '${kept[_undated(line)] ?? line}\n')
          .join();
      if (text == old) {
        unchanged++;
        continue;
      }
    }
    await storage.writeBytes(e.key, utf8.encode(text));
    written++;
  }
  for (final e in await storage.list(path: graphClaimsDir)) {
    final path = e.path.startsWith('$graphClaimsDir/')
        ? e.path
        : '$graphClaimsDir/${e.path}';
    final name = path.substring(graphClaimsDir.length + 1);
    if (!e.isDirectory &&
        !name.contains('/') &&
        name.startsWith(sourceKey('$repo:')) &&
        name.endsWith('.jsonl') &&
        !files.containsKey(path)) {
      await storage.delete(path);
      deleted++;
    }
  }
  return RepoClaimsWrite(
    written: written,
    unchanged: unchanged,
    deleted: deleted,
    claims: claims,
  );
}

final _atField = RegExp(r',"at":"[^"]*"');
String _undated(String line) => line.replaceFirst(_atField, '');

/// Derives and writes the claims for [map].
Future<RepoClaimsWrite> writeRepoMapClaims(
  VaultStorage storage,
  RepoMap map, {
  required String at,
}) {
  if (!map.repo.contains('/')) {
    return Future.value(
      const RepoClaimsWrite(written: 0, unchanged: 0, deleted: 0, claims: 0),
    );
  }
  return writeRepoClaimFiles(storage, map.repo, repoMapClaimFiles(map, at: at));
}
