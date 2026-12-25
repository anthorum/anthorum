import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(
  String id, {
  String? importSourcePath,
  List<String> outgoingLinks = const [],
  List<AttachmentRef> attachments = const [],
}) => NoteRef(
  id: id,
  path: '$id.typ',
  title: id,
  outgoingLinks: outgoingLinks,
  attachments: attachments,
  properties: {
    'import_source_path': ?importSourcePath,
    'import_format': 'obsidian',
  },
);

final _index = VaultIndex(
  notesByPath: {
    'a1.typ': _note(
      'a1',
      importSourcePath: 'vault-A/01/x.md',
      attachments: const [
        AttachmentRef(path: 'assets/obsidian/vault-A/f.pdf'),
        AttachmentRef(path: 'assets/other/g.png'),
        AttachmentRef(path: 'notes/x.typ'),
      ],
    ),
    'a2.typ': _note('a2', importSourcePath: 'vault-A/01/y.md'),
    'a3.typ': _note(
      'a3',
      importSourcePath: r'vault-A\02\z.md',
      outgoingLinks: const ['a1.typ', 'b1.typ', 'n1.typ', 'gone.typ'],
    ),
    'b1.typ': _note('b1', importSourcePath: 'vault-B/02/y.md'),
    'n1.typ': _note('n1'),
  },
  backlinksByTarget: const {},
);

ClassPackSpec _spec(List<String> markers) =>
    ClassPackSpec(id: 'class-a', name: 'Class A', sourceMarkers: markers);

void main() {
  test('matches source markers, normalizes separators and gathers assets', () {
    final plan = planClassPack(_index, _spec(['vault-A']));

    expect(plan.notePaths, ['a1.typ', 'a2.typ', 'a3.typ']);
    expect(plan.assetPaths, [
      'assets/obsidian/vault-A/f.pdf',
      'assets/other/g.png',
    ]);
  });

  test(
    'lists sorted outgoing links to notes outside the pack or missing notes',
    () {
      final plan = planClassPack(_index, _spec(['vault-A']));

      expect(
        plan.externalLinks.map((ref) => [ref.fromPath, ref.target]).toList(),
        [
          ['a3.typ', 'b1.typ'],
          ['a3.typ', 'gone.typ'],
          ['a3.typ', 'n1.typ'],
        ],
      );
    },
  );

  test('excludes notes claimed elsewhere and reports them', () {
    final plan = planClassPack(_index, _spec(['vault-A']), claimed: {'a2.typ'});

    expect(plan.notePaths, ['a1.typ', 'a3.typ']);
    expect(plan.claimedElsewhere, ['a2.typ']);
  });

  test('multiple markers take their union in index order', () {
    final plan = planClassPack(_index, _spec(['vault-A', 'vault-B']));

    expect(plan.notePaths, ['a1.typ', 'a2.typ', 'a3.typ', 'b1.typ']);
  });

  test('validates markers and returns empty results when nothing matches', () {
    expect(() => planClassPack(_index, _spec([])), throwsArgumentError);
    expect(() => planClassPack(_index, _spec([''])), throwsArgumentError);

    final plan = planClassPack(_index, _spec(['no-such-vault']));
    expect(plan.notePaths, isEmpty);
    expect(plan.assetPaths, isEmpty);
    expect(plan.externalLinks, isEmpty);
    expect(plan.claimedElsewhere, isEmpty);
  });

  test('a note without import_source_path never matches', () {
    final plan = planClassPack(_index, _spec(['n1']));

    expect(plan.notePaths, isEmpty);
  });
}
