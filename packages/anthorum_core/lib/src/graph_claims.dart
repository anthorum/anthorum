// Graph claims (docs/graph-format.md, ADR 0010): one statement per JSON
// line with its proof, one file per source, and the check that keeps the
// files readable, sorted and backed by their sources.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'maintenance.dart';
import 'models.dart';
import 'ontology.dart';
import 'repo_map.dart';
import 'scanner.dart';
import 'storage.dart';

const graphClaimsDir = '_system/derived/graph@1';
const graphModelClaimsDir = '_system/graph/model';
const coreGraphRelations = [
  'links_to',
  'mentions',
  'declares',
  'imports',
  'runs',
  'names',
  'calls',
  'uses_type',
  'cites',
  'about',
  'states',
  'replaces',
  'mapped_at',
];
const claimSureValues = ['extracted', 'inferred', 'ambiguous', 'held'];

class ClaimSource {
  const ClaimSource({
    required this.id,
    this.line,
    this.page,
    this.cell,
    this.quote,
    this.sha,
  });
  final String id;
  final int? line, page;
  final String? cell, quote, sha;

  Map<String, Object> toJson() => {
    'id': id,
    'line': ?line,
    'page': ?page,
    'cell': ?cell,
    'quote': ?quote,
    'sha': ?sha,
  };
}

class Claim {
  const Claim({
    required this.s,
    required this.r,
    required this.o,
    required this.src,
    required this.by,
    required this.sure,
    this.why,
    this.maybe,
    required this.at,
    this.from,
    this.until,
    this.closed,
    this.replaces,
    this.text,
  });
  final String s, r, o, by, sure, at;
  final ClaimSource src;
  final String? why, from, until, closed, replaces, text;
  final List<String>? maybe;

  String toLine() => jsonEncode({
    's': s,
    'r': r,
    'o': o,
    'src': src.toJson(),
    'by': by,
    'sure': sure,
    if (maybe != null) 'maybe': maybe,
    if (why != null) 'why': why,
    'at': at,
    if (from != null) 'from': from,
    if (until != null) 'until': until,
    if (closed != null) 'closed': closed,
    if (replaces != null) 'replaces': replaces,
    if (text != null) 'text': text,
  });

  String get key => sha256
      .convert(utf8.encode(jsonEncode([s, r, o, src.id])))
      .toString()
      .substring(0, 16);

  static Claim fromJson(Map json) {
    String requiredString(Map map, String field, [String? label]) {
      final value = map[field];
      if (value is! String || value.isEmpty) {
        throw FormatException(label ?? field);
      }
      return value;
    }

    final s = requiredString(json, 's');
    final r = requiredString(json, 'r');
    final o = requiredString(json, 'o');
    final source = json['src'];
    if (source is! Map) throw const FormatException('src.id');
    final id = requiredString(source, 'id', 'src.id');
    final by = requiredString(json, 'by');
    final sure = requiredString(json, 'sure');
    final at = requiredString(json, 'at');
    return Claim(
      s: s,
      r: r,
      o: o,
      src: ClaimSource(
        id: id,
        line: source['line'] is int ? source['line'] : null,
        page: source['page'] is int ? source['page'] : null,
        cell: source['cell'] is String ? source['cell'] : null,
        quote: source['quote'] is String ? source['quote'] : null,
        sha: source['sha'] is String ? source['sha'] : null,
      ),
      by: by,
      sure: sure,
      at: at,
      why: json['why'] is String ? json['why'] : null,
      maybe:
          json['maybe'] is List &&
              (json['maybe'] as List).every((v) => v is String)
          ? (json['maybe'] as List).cast<String>()
          : null,
      from: json['from'] is String ? json['from'] : null,
      until: json['until'] is String ? json['until'] : null,
      closed: json['closed'] is String ? json['closed'] : null,
      replaces: json['replaces'] is String ? json['replaces'] : null,
      text: json['text'] is String ? json['text'] : null,
    );
  }
}

// shortcut: names over 255 bytes and ids differing only by case are not handled;
// upgrade when a real vault hits one.
String sourceKey(String sourceId) {
  String hex(int n) => '%${n.toRadixString(16).toUpperCase().padLeft(2, '0')}';
  final reserved = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
    caseSensitive: false,
  ).hasMatch(sourceId.split('.').first);
  final out = StringBuffer();
  final runes = sourceId.runes.toList();
  for (var i = 0; i < runes.length; i++) {
    final c = runes[i];
    if ((i == 0 && reserved) ||
        c == 37 ||
        c == 126 ||
        c < 32 ||
        '<>:"\\|?*#'.runes.contains(c) ||
        (i == runes.length - 1 && (c == 46 || c == 32))) {
      out.write(hex(c));
    } else if (c == 47) {
      out.write('~');
    } else {
      out.writeCharCode(c);
    }
  }
  return out.toString();
}

String sourceIdOfKey(String key) => key
    .replaceAll('~', '/')
    .replaceAllMapped(
      RegExp(r'%([0-9A-Fa-f]{2})'),
      (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
    );
String claimFilePath(String sourceId, {bool model = false}) =>
    '${model ? graphModelClaimsDir : graphClaimsDir}/${sourceKey(sourceId)}.jsonl';

int _compare(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  for (var i = 0; i < x.length && i < y.length; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return x.length.compareTo(y.length);
}

String claimFileText(Iterable<Claim> claims) {
  final lines = claims.map((c) => c.toLine()).toSet().toList()..sort(_compare);
  return lines.isEmpty ? '' : '${lines.join('\n')}\n';
}

Future<void> writeClaimFile(
  VaultStorage storage,
  String path,
  Iterable<Claim> claims,
) async {
  final text = claimFileText(claims);
  if (text.isEmpty) {
    if (await storage.exists(path)) await storage.delete(path);
  } else {
    await storage.writeBytes(path, utf8.encode(text));
  }
}

Future<List<Claim>> readClaimFile(VaultStorage storage, String path) async {
  final lines = const LineSplitter().convert(
    utf8.decode(await storage.readBytes(path)),
  );
  final claims = <Claim>[];
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trim().isEmpty) continue;
    try {
      final value = jsonDecode(lines[i]);
      if (value is! Map) throw const FormatException('expected object');
      claims.add(Claim.fromJson(value));
    } catch (e) {
      throw FormatException('line ${i + 1}: $e');
    }
  }
  return claims;
}

Future<List<String>> _claimFiles(VaultStorage storage) async {
  final files = <String>[];
  for (final dir in [graphClaimsDir, graphModelClaimsDir]) {
    for (final entry in await storage.list(path: dir)) {
      final path = entry.path.startsWith('$dir/')
          ? entry.path
          : '$dir/${entry.path}';
      if (!entry.isDirectory &&
          path.endsWith('.jsonl') &&
          !path.substring(dir.length + 1).contains('/')) {
        files.add(path);
      }
    }
  }
  return files..sort();
}

/// Every claim saved in the vault, or only those of the files in [dir].
Future<List<({String file, Claim claim})>> readVaultClaims(
  VaultStorage storage, {
  String? dir,
}) async {
  final result = <({String file, Claim claim})>[];
  for (final file in await _claimFiles(storage)) {
    if (dir != null && !file.startsWith('$dir/')) continue;
    for (final line in const LineSplitter().convert(
      await storage.readText(file),
    )) {
      if (line.trim().isEmpty) continue;
      try {
        final value = jsonDecode(line);
        if (value is Map) {
          result.add((file: file, claim: Claim.fromJson(value)));
        }
      } catch (_) {}
    }
  }
  return result;
}

class GraphProblem {
  const GraphProblem(
    this.code,
    this.file,
    this.line,
    this.message, {
    this.warning = false,
  });
  final String code, file, message;
  final int line;
  final bool warning;
  Map<String, Object> toJson() => {
    'code': code,
    'file': file,
    'line': line,
    'message': message,
    'severity': warning ? 'warning' : 'error',
  };
}

Future<List<GraphProblem>> checkClaims(VaultStorage storage) async {
  final problems = <GraphProblem>[];
  final entries = <({String file, int line, Claim claim})>[];
  final ontology = (await loadOntology(storage)).ontology;
  final notes = <String, String>{
    for (final e
        in (await loadVaultIndex(storage))?.notesByPath.entries ??
            const <MapEntry<String, NoteRef>>[])
      e.value.id: e.key,
  };
  final texts = <String, String>{};
  Map<String, String>? scanned;
  // The saved index first; a miss or a gone path (stale or no index) scans
  // the notes once.
  Future<String?> notePath(String id) async {
    final known = notes[id];
    if (known != null && await storage.exists(known)) return known;
    scanned ??= await _scanNoteIds(storage);
    return scanned![id];
  }

  final maps = <String, RepoMap>{};
  final mapShas = <RepoMap, Map<String, String?>>{};
  final mapAreas = <RepoMap, Map<String, String>>{};
  for (final e in await storage.list(path: repoMapDir)) {
    final p = e.path.startsWith('$repoMapDir/')
        ? e.path
        : '$repoMapDir/${e.path}';
    final name = p.split('/').last;
    if (e.isDirectory || !name.endsWith('.json') || !name.contains('__')) {
      continue;
    }
    try {
      maps[name
          .substring(0, name.length - 5)
          .replaceFirst('__', '/')
          .toLowerCase()] = RepoMap.decode(
        await storage.readText(p),
      );
    } catch (_) {}
  }
  for (final file in await _claimFiles(storage)) {
    final lines = const LineSplitter().convert(await storage.readText(file));
    String? previous;
    var unsorted = false;
    final seen = <String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty) continue;
      void add(String code, String message, {bool warning = false}) => problems
          .add(GraphProblem(code, file, i + 1, message, warning: warning));
      if (previous != null && _compare(previous, line) > 0 && !unsorted) {
        add('unsorted', 'Lines are out of order');
        unsorted = true;
      }
      if (!seen.add(line)) add('duplicate', 'Duplicate line');
      previous = line;
      Object? value;
      try {
        value = jsonDecode(line);
      } catch (_) {
        add('bad-json', 'Invalid JSON object');
        continue;
      }
      if (value is! Map) {
        add('bad-json', 'Expected JSON object');
        continue;
      }
      Claim claim;
      try {
        claim = Claim.fromJson(value);
      } on FormatException catch (e) {
        add('missing-field', e.message);
        continue;
      }
      entries.add((file: file, line: i + 1, claim: claim));
      if (claim.toLine() != line) {
        add('not-canonical', 'Line is not canonical', warning: true);
      }
      if (!claimSureValues.contains(claim.sure)) {
        add('unknown-sure', claim.sure);
      }
      if (['inferred', 'ambiguous', 'held'].contains(claim.sure) &&
          (claim.why == null || claim.why!.trim().isEmpty)) {
        add('missing-why', 'Missing why');
      }
      if (claim.sure == 'ambiguous' &&
          (claim.maybe == null || claim.maybe!.isEmpty)) {
        add('missing-maybe', 'Missing alternatives');
      }
      if (!coreGraphRelations.contains(claim.r) &&
          !ontology.isEntitySlot(claim.r)) {
        add('unknown-relation', claim.r);
      }

      if (!RegExp(
        r'^(human|parser:.+@.+|model:.+|agent:.+)$',
      ).hasMatch(claim.by)) {
        add('bad-by', claim.by);
      }
      if (claim.by.startsWith('model:') &&
          file.startsWith('$graphClaimsDir/')) {
        add('model-in-derived', 'Model claims belong in $graphModelClaimsDir');
      }
      if (claim.o.startsWith('?') && claim.sure == 'extracted') {
        add(
          'unresolved-extracted',
          'An unresolved object is inferred or ambiguous',
        );
      }
      if (claim.by.startsWith('model:') &&
          (claim.src.quote == null || claim.src.quote!.isEmpty) &&
          claim.sure != 'held') {
        add('missing-quote', 'Missing quote');
      }
      final code = RegExp(
        r'^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+):([^#]+)(#.*)?$',
      ).firstMatch(claim.src.id);
      final name = file.split('/').last;
      if (code != null) {
        final map = maps[code[1]!.toLowerCase()];
        final area = map == null
            ? null
            : (mapAreas[map] ??= {
                for (final f in map.files) f.path: f.area,
              })[code[2]];
        final prefix = sourceKey('${code[1]}:');
        if (area == null
            ? !name.startsWith(prefix)
            : name != '${sourceKey('${code[1]}:$area')}.jsonl') {
          add('wrong-file', claim.src.id);
        }
        if (claim.src.sha == null || claim.src.sha!.isEmpty) {
          add('missing-field', 'src.sha');
        } else if (map != null) {
          final shas = mapShas[map] ??= {
            for (final f in map.files) f.path: f.sha,
          };
          final sha = shas[code[2]];
          if (sha != null && sha != claim.src.sha) {
            add('changed', 'Source has changed', warning: true);
          }
        }
        // Code files are not in the vault, so a model's quote cannot be
        // checked here (spec review item 12).
        if (claim.by.startsWith('model:') && claim.sure != 'held') {
          add('quote-unchecked', 'Quote on a code source', warning: true);
        }
        if (claim.r == 'mapped_at' &&
            map != null &&
            (claim.o != 'commit:${map.commit}' ||
                claim.by != 'parser:repo-map@${map.rules}')) {
          add('stale-map', 'Made from another map', warning: true);
        }
      } else {
        if (name != '${sourceKey(claim.src.id)}.jsonl') {
          add('wrong-file', claim.src.id);
        }
        final id = claim.src.id.split('#').first;
        final path = await notePath(id);
        if (path == null) {
          add('missing-source', id);
        } else if (claim.sure != 'held' &&
            claim.src.quote != null &&
            claim.src.quote!.isNotEmpty) {
          final text = texts[path] ??= await storage.readText(path);
          if (!text.contains(claim.src.quote!)) {
            add('quote-not-found', 'Quote not found');
          }
        }
      }
    }
  }
  final keys = entries.map((e) => e.claim.key).toSet();
  for (final e in entries) {
    if (e.claim.replaces != null && !keys.contains(e.claim.replaces)) {
      problems.add(
        GraphProblem('unknown-replaces', e.file, e.line, e.claim.replaces!),
      );
    }
  }
  problems.sort((a, b) {
    final c = a.file.compareTo(b.file);
    return c != 0 ? c : a.line.compareTo(b.line);
  });
  return problems;
}

Future<Map<String, String>> _scanNoteIds(VaultStorage storage) async => {
  for (final e in await storage.list(recursive: true))
    if (!e.isDirectory &&
        e.path.endsWith('.typ') &&
        !e.path.startsWith('_system/') &&
        !e.path.startsWith('_index/') &&
        !e.path.startsWith('.anthorum/'))
      scanNote(e.path, await storage.readText(e.path)).id: e.path,
};
