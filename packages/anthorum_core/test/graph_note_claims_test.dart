import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

String _note(String id, String kind, String body, {String header = ''}) =>
    '#show: tylog.note.with(\n  id: "$id",\n  title: "$id",\n  kind: "$kind",\n$header)\n\n$body\n';

// One note per case GF.3a maps (docs/graph-format.md section 2, "Claims a
// note holds").
const _notes = {
  'a': (
    'note',
    '#tylog.ref-note("b")[B], [[c]] and [[missing-page]].',
    '  tags: ("ml", "ai"),\n',
  ),
  'b': ('note', 'Back to #tylog.ref-note("a")[A].', '  tags: ("ml",),\n'),
  'c': ('note', 'Plain.', ''),
  'lab': ('lab', '', ''),
  'bench': ('place', 'part_of:: [[lab]]', ''),
  'laser': ('equipment', 'location:: [[bench]]', ''),
  // A slot in the header only: no link in the body.
  'printer': ('equipment', '', '  properties: (location: "lab",),\n'),
  'old-scope': ('equipment', 'location:: [[nowhere]]', ''),
  'ada': ('person', '', ''),
  'ben': ('person', '', ''),
  'cleo': ('person', '', ''),
  // Ada accepted (the app writes the link), Ben rejected, Cleo undecided.
  'day': ('daily', 'Met #tylog.ref-note("ada")[Ada], Ben and Cleo.', ''),
  'paper': ('note', 'As shown in @smith2020.', ''),
  'essay': ('note', 'Compare @smith2020 and @doe2019.', ''),
  'proj': (
    'project',
    'Work on lib/a.dart today.',
    '  properties: (github: "acme/tool",),\n',
  ),
  'clip': (
    'article',
    '',
    '  properties: (url: "https://github.com/x/once",),\n',
  ),
};

void main() {
  late Directory temp;
  late LocalVaultStorage storage;
  late VaultIndex index;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('graph_note_claims_');
    storage = LocalVaultStorage(temp);
    await storage.writeText('.anthorum/settings.json', '{"version":5}');
    for (final e in _notes.entries) {
      await storage.writeText(
        'notes/${e.key}.typ',
        _note(e.key, e.value.$1, e.value.$2, header: e.value.$3),
      );
    }
    await storage.writeText(
      '$ontologyDir/test.json',
      jsonEncode({
        'schema': 1,
        'slots': {
          'location': {'type': 'entity'},
        },
      }),
    );
    await storage.writeText(
      '$enrichFeedbackDir/mac.jsonl',
      [
        for (final (entity, decision) in [
          ('ada', 'accept'),
          ('ben', 'reject'),
          ('c', 'accept'),
          ('c', 'reject'),
        ])
          jsonEncode({
            'at': '2026-12-20T10:00:00Z',
            'decision': decision,
            'surface': entity,
            'entity': entity,
            'note': 'notes/day.typ',
          }),
      ].join('\n'),
    );
    index = await scanVaultStorage(storage);
  });
  tearDown(() => temp.delete(recursive: true));

  Future<List<Claim>> claims() async => noteClaims(
    index,
    ontology: (await loadOntology(storage)).ontology,
    feedback: await loadEnrichFeedback(storage),
  );
  Set<String> triples(Iterable<Claim> cs, [String? r]) => {
    for (final c in cs)
      if (r == null || c.r == r) '${c.s} ${c.r} ${c.o}',
  };

  test('links, dead links, slots, citations and repositories', () async {
    final cs = await claims();
    expect(
      triples(cs, 'links_to'),
      containsAll(['a links_to b', 'b links_to a', 'a links_to c']),
    );
    final dead = cs.singleWhere((c) => c.o == '?missing-page');
    expect(
      [dead.r, dead.sure, dead.why, dead.by],
      ['links_to', 'inferred', 'target not found', 'human'],
    );
    expect(triples(cs, 'part_of'), {'bench part_of lab'});
    expect(triples(cs, 'location'), {
      'laser location bench',
      'printer location lab',
      'old-scope location ?nowhere',
    });
    expect(triples(cs, 'cites'), {
      'paper cites cite:smith2020',
      'essay cites cite:smith2020',
      'essay cites cite:doe2019',
    });
    expect(triples(cs, 'about'), {'proj about acme/tool', 'clip about x/once'});
    final link = cs.firstWhere((c) => c.s == 'a' && c.o == 'b');
    expect([link.src.id, link.sure, link.src.sha], ['a', 'extracted', null]);
    // Tags are a property of the note, not a claim.
    expect(cs.where((c) => c.o.contains('ml')), isEmpty);
    // A repository file a note names needs the note's text: not in the index.
    expect(cs.where((c) => c.o.contains('a.dart')), isEmpty);
  });

  test('only accepted mentions are claims; the last decision counts', () async {
    final mentions = (await claims()).where((c) => c.r == 'mentions').toList();
    expect(triples(mentions), {'day mentions ada'});
    expect([mentions.single.by, mentions.single.at], ['human', '2026-12-20']);
  });

  test('at is the note date, else its modified day', () async {
    final cs = await claims();
    final a = index.notes.firstWhere((n) => n.id == 'a');
    expect(
      cs.firstWhere((c) => c.s == 'a').at,
      DateTime.fromMillisecondsSinceEpoch(
        a.modifiedMillis!,
        isUtc: true,
      ).toIso8601String().substring(0, 10),
    );
    expect(
      Claim.fromJson(jsonDecode(cs.first.toLine()) as Map).toLine(),
      cs.first.toLine(),
    );
  });

  test(
    'allClaims keeps one claim per key: human over parser over model',
    () async {
      final human = (await claims()).firstWhere(
        (c) => c.s == 'a' && c.o == 'b',
      );
      Claim copy(Claim c, String by, {String? quote}) => Claim(
        s: c.s,
        r: c.r,
        o: c.o,
        src: ClaimSource(id: c.src.id, quote: quote),
        by: by,
        sure: 'extracted',
        at: '2026-01-01',
      );
      final extra = Claim(
        s: 'c',
        r: 'links_to',
        o: 'lab',
        src: const ClaimSource(id: 'c'),
        by: 'parser:x@1',
        sure: 'extracted',
        at: '2026-01-01',
      );
      await writeClaimFile(storage, claimFilePath('a'), [
        copy(human, 'parser:x@1'),
      ]);
      await writeClaimFile(storage, claimFilePath('c'), [extra]);
      await writeClaimFile(storage, claimFilePath('c', model: true), [
        copy(extra, 'model:m', quote: 'Plain'),
      ]);
      final all = await allClaims(storage, index);
      expect(all.where((c) => c.key == human.key).single.by, 'human');
      expect(all.where((c) => c.key == extra.key).single.by, 'parser:x@1');
      expect(all.map((c) => c.key).toSet().length, all.length);
    },
  );

  test('parity: note-to-note and note-to-entity edges of buildNoteGraph', () async {
    final graph = buildNoteGraph(index);
    final pathOf = {for (final n in index.notes) n.id: n.path};
    // Tag hubs are a view of a note property, not claims: left out on both sides.
    final graphEdges = <String>{
      for (final e in graph.edges)
        if (e.kind == GraphEdgeKind.link) ...[
          '${e.from} > ${e.to}',
          // A mutual link is drawn once; it stands for both directions.
          if (e.mutual) '${e.to} > ${e.from}',
        ] else if (e.kind == GraphEdgeKind.citation)
          '${e.from} > ${e.to}',
    };
    final cs = await claims();
    final repoNotes = <String, int>{};
    for (final c in cs.where((c) => c.r == 'about')) {
      repoNotes[c.o] = (repoNotes[c.o] ?? 0) + 1;
    }
    final declared = {
      for (final n in index.notes)
        if (n.properties['github'] is String)
          repoOfProperties(n.properties)!.slug,
    };
    final claimEdges = <String>{
      for (final c in cs)
        if (!c.o.startsWith('?'))
          if (c.r == 'links_to' || c.r == 'mentions')
            '${pathOf[c.s]} > ${pathOf[c.o]}'
          else if (c.r == 'cites')
            '${pathOf[c.s]} > ${c.o}'
          // The graph's view rule: a repository hub needs a `github:` note or two notes.
          else if (c.r == 'about' &&
              (declared.contains(c.o) || repoNotes[c.o]! >= 2))
            '${pathOf[c.s]} > $repoNodePrefix${c.o}',
    };
    expect(claimEdges, graphEdges);
    // Slot claims the graph does not draw: a slot set in the header only.
    final slotEdges = {
      for (final c in cs)
        if (c.r == 'part_of' || c.r == 'location')
          if (!c.o.startsWith('?')) '${pathOf[c.s]} > ${pathOf[c.o]}',
    };
    expect(slotEdges.difference(graphEdges), {
      'notes/printer.typ > notes/lab.typ',
    });
  });

  test('graph claims CLI reads the saved index and filters', () async {
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(index),
    );
    final before = await storage.list(recursive: true);
    Future<ProcessResult> run(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      ['run', 'bin/anthorum.dart', 'graph', 'claims', temp.path, ...args],
    );
    final text = await run(['--about', 'a', '--relation', 'links_to']);
    expect(text.exitCode, 0, reason: '${text.stderr}');
    expect(text.stdout, contains('a -links_to-> b  (a, human, extracted)'));
    expect(text.stdout, contains('b -links_to-> a'));
    expect(
      text.stdout,
      contains('a -links_to-> ?missing-page  (a, human, inferred)'),
    );
    expect((text.stdout as String).trim().split('\n').last, '4 claims');
    final json = await run(['--relation', 'cites', '--limit', '2', '--json']);
    final lines = (json.stdout as String).trim().split('\n');
    expect(lines, hasLength(2));
    expect(
      lines.map((l) => Claim.fromJson(jsonDecode(l) as Map).r),
      everyElement('cites'),
    );
    // Reading writes nothing.
    expect((await storage.list(recursive: true)).length, before.length);
  });
}
