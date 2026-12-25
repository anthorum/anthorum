import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// The TechLAB competency questions in docs/ontology/README.md, answered from
// a scanned fixture vault.
String _note(String id, String kind, [String body = '']) =>
    '''
#show: tylog.note.with(
  id: "$id",
  title: "$id",
  kind: "$kind",
)

$body
''';

void main() {
  late VaultIndex index;
  late LocalVaultStorage storage;
  setUpAll(() async {
    final root = await Directory.systemTemp.createTemp('tylog-cq-');
    addTearDown(() => root.delete(recursive: true));
    storage = LocalVaultStorage(root);
    final notes = {
      'FabLab': ('lab', ''),
      'Room 1': ('room', 'part_of:: [[FabLab]]'),
      'Bench A': ('place', 'part_of:: [[Room 1]]'),
      'Library': ('place', ''),
      'Laser': ('equipment', 'location:: [[Bench A]]'),
      'Printer': ('equipment', 'location:: [[FabLab]]'),
      'Scanner': ('equipment', 'location:: [[Library]]'),
      'Workshop': (
        'booking',
        'places:: [[Room 1]]\nstarts_at:: 2026-11-23T10:00',
      ),
      'Tour': ('booking', 'places:: [[FabLab]]\nstarts_at:: 2026-11-24T09:00'),
      'Atlas': ('project', ''),
      'Ada': ('person', 'Works on [[Atlas]].'),
      'Ben': ('person', 'Reviewed [[Atlas]] last week.'),
      'Cleo': ('person', 'Knows Ben.'),
      'Notes on Atlas': ('note', '[[Atlas]]'),
    };
    for (final entry in notes.entries) {
      await storage.writeText(
        'notes/${entry.key.replaceAll(' ', '-')}.typ',
        _note(entry.key, entry.value.$1, entry.value.$2),
      );
    }
    await storage.writeText(
      '$ontologyDir/techlab.json',
      File('../../docs/ontology/techlab.json').readAsStringSync(),
    );
    index = await scanVaultStorage(storage);
  });

  Set<String> ids(Iterable<NoteRef> notes) => {for (final n in notes) n.id};

  test('the domain exports as a blob and as Turtle', () async {
    await storage.writeText(
      '$enrichFeedbackDir/dev.jsonl',
      '{"at":"t","decision":"accept","surface":"fab","entity":"FabLab","note":"d"}\n'
          '{"at":"t","decision":"reject","surface":"lib","entity":"Library","note":"d"}\n',
    );
    final files = await exportDomain(storage, index, 'techlab');
    final instances = const LineSplitter()
        .convert(files['instances.jsonl']!)
        .map((line) => (jsonDecode(line) as Map)['id']);
    // Library is a plain place, a core class: not part of this domain.
    expect(instances, ['FabLab', 'Room 1', 'Tour', 'Workshop']);
    expect(files['decisions.jsonl'], contains('"kind":"lab"'));
    expect(files['decisions.jsonl'], isNot(contains('Library')));
    final ttl = files['techlab.ttl']!;
    expect(
      ttl,
      contains(
        '<urn:tylog:class#lab> rdfs:subClassOf <urn:tylog:class#place> .',
      ),
    );
    expect(
      ttl,
      contains(
        '<urn:tylog:entity#Room%201> <urn:tylog:slot#part_of> '
        '<urn:tylog:entity#FabLab> .',
      ),
    );
    final out = Platform.environment['ANTHORUM_TTL_OUT'];
    if (out != null) await File(out).writeAsString(ttl);
    expect(() => exportDomain(storage, index, 'nope'), throwsArgumentError);
    final rooms = await exportDomain(
      storage,
      index,
      'techlab',
      onlyClass: 'room',
    );
    expect(
      const LineSplitter().convert(rooms['instances.jsonl']!),
      hasLength(1),
    );
  });

  test('the fixture conforms to the TechLAB ontology', () {
    expect(index.problems.where((p) => p.code.startsWith('ontology')), isEmpty);
  });

  test('CQ1: where is equipment X?', () {
    final laser = index.notes.singleWhere((n) => n.id == 'Laser');
    expect(Ontology.slotValues(laser.properties['location'], entity: true), [
      'Bench A',
    ]);
  });

  test('CQ2: what equipment is in lab L, including its rooms?', () {
    expect(ids(pointingInto(index, 'location', 'FabLab')), {
      'Laser',
      'Printer',
    });
    expect(ids(pointingInto(index, 'location', 'Room 1')), {'Laser'});
  });

  test('CQ3: which bookings use place P on day D?', () {
    final onDay = pointingInto(
      index,
      'places',
      'FabLab',
    ).where((n) => '${n.properties['starts_at']}'.startsWith('2026-11-23'));
    expect(ids(onDay), {'Workshop'});
  });

  test('CQ4: which people are linked to project P?', () {
    final atlas = index.notes.singleWhere((n) => n.id == 'Atlas');
    final backlinkPaths =
        index.backlinksByTarget[atlas.path] ?? const <String>[];
    final linkedPeople = index.notes
        .where(
          (note) => backlinkPaths.contains(note.path) && note.kind == 'person',
        )
        .map((note) => note.id)
        .toSet();

    expect(linkedPeople, {'Ada', 'Ben'});
    expect(linkedPeople, isNot(contains('Cleo')));
    expect(linkedPeople, isNot(contains('Notes on Atlas')));
  });

  test('CQ5: what evidence supports a given link?', () async {
    const notePath = 'daily/2026/11/d.typ';
    final mentionsPath = enrichMentionsPath(notePath);
    await storage.writeText(
      mentionsPath,
      '{"schema":1,"note":"daily/2026/11/d.typ","content_sha":"x",'
      '"mentions":[{"surface":"Ada","type":"person","line":3},'
      '{"surface":"Adinha","type":"person","line":5,"entity":"Ada"},'
      '{"surface":"Ben","type":"person","line":4}]}',
    );
    final feedbackPath = '$enrichFeedbackDir/dev.jsonl';
    await storage.writeText(
      feedbackPath,
      '{"note":"daily/2026/11/d.typ","surface":"Ada","entity":"Ada",'
      '"decision":"accept","at":"t1","proposed_by":"auto"}\n'
      '{"note":"daily/2026/11/d.typ","surface":"Ada","entity":"Ada",'
      '"decision":"reject","at":"t2","proposed_by":"auto"}\n'
      '{"note":"daily/other.typ","surface":"Ada","entity":"Ada",'
      '"decision":"accept","at":"t3"}\n'
      '{"note":"daily/2026/11/d.typ","surface":"Ben","entity":"Ben",'
      '"decision":"accept","at":"t4"}\n',
    );
    await storage.writeText(
      '$enrichShownDir/dev.jsonl',
      '{"note":"daily/2026/11/d.typ","surface":"Ada","entity":"Ada",'
          '"decision":"shown","at":"t0"}\n',
    );

    final evidence = await linkEvidence(storage, notePath, 'Ada');
    expect(
      evidence.mentions.map((mention) => (mention.surface, mention.line)),
      [('Ada', 3), ('Adinha', 5)],
    );
    expect(
      evidence.decisions.map((decision) => (decision.at, decision.accepted)),
      [('t1', true), ('t2', false)],
    );

    final unknown = await linkEvidence(storage, notePath, 'Unknown');
    expect(unknown.mentions, isEmpty);
    expect(unknown.decisions, isEmpty);

    await storage.delete(mentionsPath);
    final withoutMentions = await linkEvidence(storage, notePath, 'Ada');
    expect(withoutMentions.mentions, isEmpty);
    expect(withoutMentions.decisions.map((decision) => decision.at), [
      't1',
      't2',
    ]);

    await storage.writeText(mentionsPath, '{malformed');
    final malformed = await linkEvidence(storage, notePath, 'Ada');
    expect(malformed.mentions, isEmpty);
    expect(malformed.decisions.map((decision) => decision.at), ['t1', 't2']);
  });
}
