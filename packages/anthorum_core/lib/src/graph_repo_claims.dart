// Derive repository claims and write one file per area.
// See docs/graph-format.md section 2 for where derived claims live.

import 'dart:convert';

import 'graph_claims.dart';
import 'native_edges.dart';
import 'repo_map.dart';
import 'storage.dart';

/// Vault path of the claim file for one area of repository [repo] (`owner/name`).
String repoAreaClaimPath(String repo, String area) =>
    claimFilePath('$repo:$area');

/// A member name that more types than this have is not followed.
const _maxMemberTypes = 4;

/// Claims the repo map states. Empty when map.repo contains no '/'.
List<Claim> repoMapClaims(RepoMap map, {required String at}) =>
    _claims(map, at: at, uses: false);

/// What the map knows of members and of uses that are not plain calls
/// (rules 8): `calls` and `reads`. Not written to claim files, they would
/// double them: `explore` derives them when it reads the map.
List<Claim> repoMapUseClaims(RepoMap map, {required String at}) =>
    _claims(map, at: at, uses: true);

List<Claim> _claims(RepoMap map, {required String at, required bool uses}) {
  if (!map.repo.contains('/')) return [];
  final claims = <String, Claim>{};
  const linked = {'dart', 'python', 'rust', 'kotlin', 'java', 'swift'};
  final byPath = {
    for (final f in map.files)
      if (linked.contains(f.lang)) f.path: f,
  };
  // A name is looked up among the files of its own language; native ones in
  // their platform folder.
  String named(RepoFile f, String name) =>
      '${nativeScope(f.path) ?? f.lang}\u0000$name';
  final partOf = <String, String>{};
  final declared = <String, List<String>>{};
  for (final f in byPath.values) {
    for (final p in f.parts) {
      partOf[p] = f.path;
    }
    final native = nativeScope(f.path) != null;
    for (final d in f.defs.where((d) => d.kind != 'heading')) {
      if (native && !isNativeType(d.kind)) continue;
      final paths = declared.putIfAbsent(named(f, d.name), () => []);
      if (!paths.contains(f.path)) paths.add(f.path);
    }
  }
  for (final paths in declared.values) {
    paths.sort();
  }
  // Member name to the places that declare it: path, `Type.member`, whether it
  // is called or read.
  final memberOf = <String, List<(String, String, bool)>>{};
  for (final f in byPath.values) {
    for (final d in f.members) {
      (memberOf[d.name.split('.').last] ??= []).add((
        f.path,
        d.name,
        const {'method', 'constructor'}.contains(d.kind),
      ));
    }
  }
  String lib(String path) => partOf[path] ?? path;
  // The folder that holds a crate's sources.
  String crate(String path) => path.substring(0, path.lastIndexOf('src/') + 1);
  Set<String> libFiles(String path) => {path, ...?byPath[path]?.parts};
  // The files a library sees: its imports and what those export or are made of.
  final scopes = <String, Set<String>>{};
  Set<String> reach(String library) => scopes[library] ??= () {
    final root = byPath[library];
    final scope = <String>{};
    if (root == null) return scope;
    for (final g in root.imports) {
      // An exported file counts too: the map does not tell whether it is
      // also imported, and a file rarely exports what it does not use.
      if (root.parts.contains(g)) continue;
      scope.addAll(libFiles(lib(g)));
      final hands = g.endsWith('/__init__.py')
          ? byPath[g]?.imports
          : byPath[g]?.exports;
      for (final e in hands ?? <String>[]) {
        scope.addAll(libFiles(lib(e)));
      }
    }
    return scope;
  }();
  for (final f in map.files) {
    if (f.sha == null) continue;
    final id = '${map.repo}:${f.path}';
    void add(
      String relation,
      String object, {
      int? line,
      String? why,
      String? subject,
      String? certainty,
      List<String>? maybe,
    }) {
      final claim = Claim(
        s: subject ?? id,
        r: relation,
        o: object,
        src: ClaimSource(id: id, sha: f.sha, line: line),
        by: 'parser:repo-map@${map.rules}',
        sure: certainty ?? (why == null ? 'extracted' : 'inferred'),
        maybe: maybe,
        why: why,
        at: at,
      );
      final old = claims[claim.key];
      if (old == null ||
          (line != null && old.src.line != null && line < old.src.line!)) {
        claims[claim.key] = claim;
      }
    }

    if (!uses) {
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
    if (linked.contains(f.lang)) {
      final library = lib(f.path);
      final local = libFiles(library);
      final scope = reach(library);
      for (final (relation, c) in [
        if (!uses) ...[
          for (final c in f.calls) ('calls', c),
          for (final c in f.uses) ('uses_type', c),
        ] else
          for (final c in f.reads)
            if (!c.name.contains('.')) ('reads', c),
      ]) {
        final native = nativeScope(f.path) != null;
        // A nested native type `Outer.Inner` is in the file that has `Outer`.
        final name = native ? c.name.split('.').first : c.name;
        final paths = declared[named(f, name)] ?? const <String>[];
        String? target;
        String? certainty, why;
        List<String>? maybe;
        if (c.to case final to?) {
          target = to;
          if (to != f.path) why = 'by its path';
        } else if (paths.contains(f.path)) {
          target = f.path;
        } else {
          final same = paths.where(local.contains).toList();
          if (same.isNotEmpty) {
            target = same.first;
          } else {
            // A `_name` is private to its library.
            if (f.lang == 'dart' && c.name.startsWith('_')) continue;
            var candidates = native
                ? paths
                : paths.where(scope.contains).toList();
            // `super::f` and `crate::f` need no import.
            final near = candidates.isEmpty && f.lang == 'rust';
            if (near) {
              candidates = [
                for (final p in paths)
                  if (crate(p) == crate(f.path)) p,
              ];
            }
            if (candidates.isEmpty) continue;
            target = candidates.first;
            if (candidates.length == 1) {
              certainty = 'inferred';
              why = native
                  ? 'by name in the same platform folder'
                  : near
                  ? 'by name in the same crate'
                  : 'by name through an import';
            } else {
              certainty = 'ambiguous';
              why = native
                  ? 'several files of the platform folder declare this name'
                  : near
                  ? 'several files of the crate declare this name'
                  : 'several imported files declare this name';
              maybe = [for (final p in candidates) '${map.repo}:$p#${c.name}'];
            }
          }
        }
        add(
          relation,
          '${map.repo}:$target#${c.name}',
          subject: c.from.isEmpty ? id : '$id#${c.from}',
          line: c.line,
          certainty: certainty,
          why: why,
          maybe: maybe,
        );
      }
    }
    for (final c in uses ? f.reads : const <RepoCall>[]) {
      final dot = c.name.indexOf('.');
      if (dot < 0) continue;
      final library = lib(f.path);
      final local = libFiles(library);
      final name = c.name.substring(dot + 1);
      final all = [
        for (final m in memberOf[name] ?? const <(String, String, bool)>[])
          // `Type.member` where the code writes the type; a `_name` only in
          // its own library.
          if ((dot == 0 || m.$2 == c.name) &&
              (!name.startsWith('_') || local.contains(m.$1)))
            m,
      ];
      final here = all.where((m) => local.contains(m.$1)).toList();
      final near = dot > 0 && here.isNotEmpty
          ? here
          : all
                .where(
                  (m) => local.contains(m.$1) || reach(library).contains(m.$1),
                )
                .toList();
      final hits = near.isNotEmpty ? near : (all.length == 1 ? all : const []);
      // A name that many types have says nothing about one of them.
      if (hits.isEmpty || hits.length > _maxMemberTypes) continue;
      final maybe = [for (final m in hits) '${map.repo}:${m.$1}#${m.$2}'];
      for (final m in hits) {
        add(
          m.$3 ? 'calls' : 'reads',
          '${map.repo}:${m.$1}#${m.$2}',
          subject: c.from.isEmpty ? id : '$id#${c.from}',
          line: c.line,
          certainty: hits.length > 1
              ? 'ambiguous'
              : dot > 0 && here.isNotEmpty
              ? 'extracted'
              : 'inferred',
          why: hits.length > 1
              ? 'several types have this member'
              : dot > 0 && here.isNotEmpty
              ? null
              : 'by the name of the member',
          maybe: hits.length > 1 ? maybe : null,
        );
      }
    }
    for (final c in uses ? const <RepoCall>[] : f.channels) {
      add('calls', '${map.repo}:${c.from}', line: c.line, why: c.name);
    }
    for (final c in uses ? f.names : const <RepoCall>[]) {
      add('names', '${map.repo}:${c.name}', line: c.line);
    }
    for (final target in uses ? const <String>[] : f.runs) {
      add('runs', '${map.repo}:$target', why: 'named in the text');
    }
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
  // Each area file names the map it was made from (GF.3c), so a reader can
  // tell whether it is current for the saved map.
  if (map.commit case final commit? when commit.isNotEmpty) {
    for (final area in {...areas.values}) {
      final path = repoAreaClaimPath(map.repo, area);
      grouped[path]?.add(
        Claim(
          s: map.repo,
          r: 'mapped_at',
          o: 'commit:$commit',
          src: ClaimSource(id: '${map.repo}:$area', sha: commit),
          by: 'parser:repo-map@${map.rules}',
          sure: 'extracted',
          at: at,
        ),
      );
    }
  }
  return {for (final e in grouped.entries) e.key: claimFileText(e.value)};
}

/// The file paths of [map]'s repository read from its area claim files
/// ([areaTexts], claim file path to text, null when missing), or null when
/// any area file is missing or was made from another map commit or rules
/// (then read the map itself).
List<String>? repoPathsFromClaims(RepoMap map, Map<String, String?> areaTexts) {
  final commit = map.commit;
  if (commit == null || commit.isEmpty || !map.repo.contains('/')) {
    return null;
  }
  final stamp = 'commit:$commit', by = 'parser:repo-map@${map.rules}';
  final paths = <String>[];
  for (final area in {for (final f in map.files) f.area}) {
    final text = areaTexts[repoAreaClaimPath(map.repo, area)];
    if (text == null) return null;
    var current = false;
    for (final line in const LineSplitter().convert(text)) {
      if (line.isEmpty) continue;
      final claim = Claim.fromJson(jsonDecode(line) as Map);
      if (claim.r == 'mapped_at') {
        current = claim.o == stamp && claim.by == by;
      } else if (claim.r == 'part_of' && claim.o == map.repo) {
        paths.add(claim.s.substring(map.repo.length + 1));
      }
    }
    if (!current) return null;
  }
  return paths;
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
