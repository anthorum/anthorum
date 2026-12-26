import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../support/cli.dart';

void main() {
  late Directory temp;
  late Directory vault;
  late LocalVaultStorage storage;

  Claim good({
    String? s,
    String? r,
    String? o,
    ClaimSource? src,
    String? by,
    String? sure,
    String? why,
    List<String>? maybe,
    String? at,
    String? from,
    String? until,
    String? closed,
    String? replaces,
    String? text,
  }) => Claim(
    s: s ?? 'sync-notes',
    r: r ?? 'mentions',
    o: o ?? 'server',
    src:
        src ??
        const ClaimSource(
          id: 'sync-notes',
          line: 5,
          quote: 'the server rate-limits',
        ),
    by: by ?? 'model:qwen',
    sure: sure ?? 'extracted',
    why: why,
    maybe: maybe,
    at: at ?? '2026-12-21',
    from: from,
    until: until,
    closed: closed,
    replaces: replaces,
    text: text,
  );
  Future<void> raw(String id, List<String> lines) async {
    // Model claims live in the model folder (graph format section 2).
    final path = claimFilePath(
      id,
      model: lines.any((l) => l.contains('"by":"model:')),
    );
    await storage.writeBytes(path, utf8.encode('${lines.join('\n')}\n'));
  }

  Future<List<GraphProblem>> check() => checkClaims(storage);
  List<String> codes(List<GraphProblem> problems) =>
      problems.map((p) => p.code).toList();
  Future<void> clean() => raw('sync-notes', [good().toLine()]);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('graph_claims_');
    vault = temp;
    storage = LocalVaultStorage(vault);
    await storage.writeText('.anthorum/settings.json', '{"version":5}');
    await storage.writeText(
      'notes/sync-notes.typ',
      '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(id: "sync-notes", title: "Sync notes", kind: "note")\n\nRetries stay at three because the server rate-limits.\n',
    );
  });
  tearDown(() => temp.delete(recursive: true));

  test('serialization order, omission, and round trip', () {
    final c = good(
      why: 'why',
      maybe: ['a'],
      from: 'x',
      until: 'y',
      closed: 'z',
      replaces: '0123456789abcdef',
      text: 't',
      src: const ClaimSource(
        id: 'sync-notes',
        line: 5,
        page: 2,
        cell: 'c',
        quote: 'q',
        sha: 'h',
      ),
    );
    final decoded = jsonDecode(c.toLine()) as Map;
    expect(decoded.keys, [
      's',
      'r',
      'o',
      'src',
      'by',
      'sure',
      'maybe',
      'why',
      'at',
      'from',
      'until',
      'closed',
      'replaces',
      'text',
    ]);
    expect((decoded['src'] as Map).keys, [
      'id',
      'line',
      'page',
      'cell',
      'quote',
      'sha',
    ]);
    expect(Claim.fromJson(decoded).toLine(), c.toLine());
    expect(good().toLine(), isNot(contains('null')));
  });

  test('key hashes only subject relation object and source id', () {
    final a = good();
    expect(a.key, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(
      a.key,
      sha256
          .convert(utf8.encode(jsonEncode([a.s, a.r, a.o, a.src.id])))
          .toString()
          .substring(0, 16),
    );
    expect(
      good(
        src: const ClaimSource(id: 'sync-notes', line: 9, quote: 'x'),
        by: 'parser:x',
        at: 'later',
      ).key,
      a.key,
    );
    expect(good(o: 'other').key, isNot(a.key));
  });

  test('writeClaimFile sorts, deduplicates, reads, and deletes', () async {
    final a = good(o: 'a'), b = good(o: 'b');
    final path = claimFilePath('sync-notes');
    await writeClaimFile(storage, path, [b, a, a]);
    final bytes = await storage.readBytes(path);
    expect(utf8.decode(bytes), '${[a.toLine(), b.toLine()].join('\n')}\n');
    await writeClaimFile(storage, path, [b, a, a]);
    expect(await storage.readBytes(path), bytes);
    expect((await readClaimFile(storage, path)).map((c) => c.toLine()), [
      a.toLine(),
      b.toLine(),
    ]);
    await writeClaimFile(storage, path, []);
    expect(await storage.exists(path), isFalse);
  });

  test('source keys round trip and are filename safe', () {
    for (final id in [
      'berlogabob/TypstSeq:lib/graph.dart#build',
      'a~b',
      '50%',
      'a?b*c',
      'end.',
      'end ',
      'con',
      'CON.x',
      'nul/x',
      'a\u0001b',
      'a"b<c>d|e\\f',
    ]) {
      final key = sourceKey(id);
      expect(sourceIdOfKey(key), id);
      expect(key, isNot(matches(RegExp(r'''[/\\:*?"<>|#]|[\x00-\x1f]'''))));
      expect(key, isNot(matches(RegExp(r'[. ]$'))));
      expect(
        key.split('.').first,
        isNot(
          matches(
            RegExp(
              r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
              caseSensitive: false,
            ),
          ),
        ),
      );
    }
    expect(
      sourceKey('berlogabob/TypstSeq:lib/graph.dart'),
      'berlogabob~TypstSeq%3Alib~graph.dart',
    );
  });

  test('clean claims and held claims pass', () async {
    await clean();
    expect(await check(), isEmpty);
    await raw('sync-notes', [
      good(
        sure: 'held',
        src: const ClaimSource(id: 'sync-notes'),
        why: 'quote not in note',
      ).toLine(),
    ]);
    expect(await check(), isEmpty);
  });

  final cases = <String, Claim Function()>{
    'unknown-sure': () => good(sure: 'maybe'),
    'missing-why': () => good(sure: 'inferred'),
    'missing-maybe': () => good(sure: 'ambiguous', why: 'unclear'),
    'unknown-relation': () => good(r: 'likes'),
    'missing-quote': () => good(
      src: const ClaimSource(id: 'sync-notes'),
      by: 'model:qwen',
    ),
    'quote-not-found': () => good(
      src: const ClaimSource(id: 'sync-notes', quote: 'rate limits apply'),
    ),
    'missing-source': () => good(src: const ClaimSource(id: 'no-such-note')),
    'unknown-replaces': () => good(replaces: 'ffffffffffffffff'),
  };
  for (final entry in cases.entries) {
    test(entry.key, () async {
      await raw('sync-notes', [entry.value().toLine()]);
      expect(codes(await check()), contains(entry.key));
    });
  }
  test(
    'bad json, missing field, unsorted, duplicate, noncanonical and wrong file',
    () async {
      await raw('sync-notes', ['{not json']);
      expect(codes(await check()), contains('bad-json'));
      await raw('sync-notes', [
        jsonEncode({
          's': 'x',
          'r': 'mentions',
          'o': 'x',
          'src': {'id': 'sync-notes'},
          'by': 'x',
          'sure': 'extracted',
        }),
      ]);
      expect(codes(await check()), contains('missing-field'));
      final a = good(o: 'a').toLine(), b = good(o: 'b').toLine();
      await raw('sync-notes', [b, a]);
      expect(codes(await check()), contains('unsorted'));
      await raw('sync-notes', [a, a]);
      expect(codes(await check()), contains('duplicate'));
      final map = jsonDecode(good().toLine()) as Map;
      await raw('sync-notes', [
        jsonEncode({'at': map['at'], ...map}),
      ]);
      expect(
        (await check()).any((p) => p.code == 'not-canonical' && p.warning),
        isTrue,
      );
      await raw('other-note', [good().toLine()]);
      expect(codes(await check()), contains('wrong-file'));
    },
  );

  test('repo map source sha validation', () async {
    final map = buildRepoMap(
      {'lib/sync.dart': utf8.encode('int retries() => 3;\n')},
      repo: 'me/app',
      commit: 'feedbeef00',
    );
    await storage.writeText(
      repoMapPath(const GitHubRepoRef('me', 'app')),
      map.encode(),
    );
    final sha = RepoMap.decode(map.encode()).files.single.sha!;
    Claim repoClaim(String? hash) => good(
      s: 'me/app:lib/sync.dart#retries',
      r: 'calls',
      o: 'me/app:lib/sync.dart#x',
      src: ClaimSource(id: 'me/app:lib/sync.dart', sha: hash),
      by: 'parser:repo-map@4',
    );
    // Code claims live in their area's file (graph format section 2).
    await raw('me/app:lib', [repoClaim(sha).toLine()]);
    expect(await check(), isEmpty);
    await raw('me/app:lib', [repoClaim('0000000000000000').toLine()]);
    final changed = await check();
    expect(changed.single.code, 'changed');
    expect(changed.single.warning, isTrue);
    await raw('me/app:lib', [repoClaim(null).toLine()]);
    expect(codes(await check()), ['missing-field']);
    await storage.delete(claimFilePath('me/app:lib'));
    // A model's quote on a code file cannot be checked in the vault.
    await raw('me/app:lib', [
      good(
        s: 'me/app:lib/sync.dart#retries',
        src: ClaimSource(id: 'me/app:lib/sync.dart', sha: sha, quote: 'x'),
      ).toLine(),
    ]);
    final unchecked = await check();
    expect(unchecked.single.code, 'quote-unchecked');
    expect(unchecked.single.warning, isTrue);
  });

  test('graph check exits 0 clean or with warnings, 1 on errors', () async {
    Future<ProcessResult> run([String? flag]) => Process.run(
      Platform.resolvedExecutable,
      [cliFile, 'graph', 'check', vault.path, ?flag],
    );
    await clean();
    expect((await run()).exitCode, 0);
    // Not canonical (keys reordered) is a warning only.
    final line = jsonDecode(good(o: 'retries').toLine()) as Map;
    await raw('sync-notes', [
      jsonEncode({'r': line['r'], ...line}),
      good().toLine(),
    ]);
    final warned = await run();
    expect(warned.exitCode, 0, reason: '${warned.stdout}');
    expect(warned.stdout, contains('0 errors, 1 warnings'));
    await raw('sync-notes', ['{not json']);
    final failed = await run('--json');
    expect(failed.exitCode, 1);
    expect((jsonDecode(failed.stdout as String) as Map)['errors'], 1);
  });

  test('maker, model folder and unresolved object rules', () async {
    await raw('sync-notes', [good(by: 'someone').toLine()]);
    expect(codes(await check()), ['bad-by']);
    await storage.delete(claimFilePath('sync-notes', model: true));
    await storage.writeText(
      claimFilePath('sync-notes'),
      '${good().toLine()}\n',
    );
    expect(codes(await check()), ['model-in-derived']);
    await storage.delete(claimFilePath('sync-notes'));
    await raw('sync-notes', [good(o: '?Alice').toLine()]);
    expect(codes(await check()), ['unresolved-extracted']);
  });

  test('a cited note is found by scanning when the index has no entry', () async {
    await storage.writeText(
      'notes/new-note.typ',
      '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(id: "new-note", title: "New", kind: "note")\n\nthe server rate-limits\n',
    );
    await raw('new-note', [
      good(
        src: const ClaimSource(id: 'new-note', quote: 'the server rate-limits'),
      ).toLine(),
    ]);
    expect(await check(), isEmpty);
  });

  test('ontology entity slot is accepted', () async {
    await storage.writeText(
      '_system/settings/ontology/test.json',
      '{"schema":1,"slots":{"located_in":{"type":"entity"}}}',
    );
    await raw('sync-notes', [good(r: 'located_in').toLine()]);
    expect(await check(), isEmpty);
  });
}
