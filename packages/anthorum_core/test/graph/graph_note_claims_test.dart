import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/cli.dart';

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

  // Was the GF.3a parity test (claims against the graph's own link
  // computation); since GF.3b the graph reads the claims, so the drawn
  // edges are fixed here.
  test('the graph draws the resolved claims (GF.3b)', () async {
    List<String> drawn(NoteGraph graph) => [
      for (final e in graph.edges)
        if (e.kind != GraphEdgeKind.tag)
          '${e.from} > ${e.to}${e.mutual ? ' (mutual)' : ''}',
    ];
    final graph = buildNoteGraph(index);
    expect(drawn(graph), [
      'notes/a.typ > notes/b.typ (mutual)',
      'notes/a.typ > notes/c.typ',
      'notes/bench.typ > notes/lab.typ',
      // The accepted mention: accepting wrote the link into the note.
      'notes/day.typ > notes/ada.typ',
      'notes/essay.typ > cite:doe2019',
      'notes/essay.typ > cite:smith2020',
      'notes/laser.typ > notes/bench.typ',
      'notes/paper.typ > cite:smith2020',
      // One clipped page of x/once and no github note: no hub.
      'notes/proj.typ > repo:acme/tool',
    ]);
    // Not drawn: [[missing-page]] and [[nowhere]] (?target), the header-only
    // slot of printer, Ben (rejected) and Cleo (undecided).
    final cs = await claims();
    expect(triples(cs.where((c) => c.o.startsWith('?'))), {
      'a links_to ?missing-page',
      'old-scope links_to ?nowhere',
      'old-scope location ?nowhere',
    });
    expect(triples(cs, 'location'), contains('printer location lab'));
    // A filtered index reads the whole vault's claims: links to notes left
    // out are dropped, nothing resolves differently.
    final kept = VaultIndex(
      notesByPath: {
        for (final e in index.notesByPath.entries)
          if (e.key != 'notes/c.typ') e.key: e.value,
      },
      backlinksByTarget: const {},
    );
    expect(
      drawn(buildNoteGraph(kept, claims: cs)),
      drawn(graph).where((e) => !e.contains('notes/c.typ')).toList(),
    );
    expect(NoteLinks(index).backlinks['notes/b.typ'], ['notes/a.typ']);
  });

  test('graph claims CLI reads the saved index and filters', () async {
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(index),
    );
    final before = await storage.list(recursive: true);
    Future<ProcessResult> run(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      [cliFile, 'graph', 'claims', temp.path, ...args],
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

  test('task files are mentions of the note, with the task titles', () async {
    expect(parseTaskFiles(' ./lib/a.dart#A , tool/x.py,lib/a.dart#A,'), [
      (path: 'lib/a.dart', decl: 'A'),
      (path: 'tool/x.py', decl: null),
    ]);
    expect(parseTaskFiles(null), isEmpty);
    String task(String id, String files, {String project = ''}) =>
        '#tylog.task(id: "$id", text: "Card $id", $project'
        'properties: (files: "$files", "done-when": "it works"))\n';
    await storage.writeText(
      'notes/plan.typ',
      _note(
        'plan',
        'note',
        task('one', 'lib/a.dart#A') + task('two', 'lib/a.dart'),
        header: '  properties: (github: "acme/tool",),\n',
      ),
    );
    // The repository comes from the project's note; without one, no claim.
    await storage.writeText(
      'notes/other.typ',
      _note(
        'other',
        'note',
        task('three', 'lib/b.dart', project: 'project: "proj", ') +
            task('four', 'lib/c.dart'),
      ),
    );
    index = await scanVaultStorage(storage);
    final cs = await claims();
    expect(triples(cs, 'mentions').where((t) => t.contains('acme/')), [
      'other mentions acme/tool:lib/b.dart',
      'plan mentions acme/tool:lib/a.dart',
      'plan mentions acme/tool:lib/a.dart#A',
    ]);
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(index),
    );
    final text = await exploreGraph(storage, what: 'lib/a.dart');
    expect(text, contains('mentioned in'));
    expect(text, contains('- plan  notes/plan.typ  task: Card one; Card two'));
  });
}
