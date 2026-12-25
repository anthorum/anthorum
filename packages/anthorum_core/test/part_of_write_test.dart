import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart' hide typstCompiles;

import 'table/typst_cli.dart';

void main() {
  final draft = NoteMetadataDraft(
    id: 'kid-1',
    title: 'Kid',
    kind: 'person',
    properties: {
      'part_of': ['par-1'],
      'email': 'k@x.pt',
    },
  );
  final note = '${replaceNoteHeader('', draft)}Body that must stay.\n';

  Future<void> compileIfAvailable(String source) async {
    if (!await typstAvailable()) {
      print('Skipping Typst compile expectation: typst --version failed');
      return;
    }
    await typstCompiles(source);
  }

  test(
    'replaceNotePartOf writes link values and scans their targets',
    () async {
      final result = replaceNotePartOf(note, draft, [
        '[[par-1|Parent One]]',
        '[[par-2|Plan (v2)]]',
      ]);

      final scanned = scanNote('notes/kid.typ', result);
      expect(scanned.partOf, ['par-1', 'par-2']);
      expect(scanned.properties['part_of'], [
        '[[par-1|Parent One]]',
        '[[par-2|Plan (v2)]]',
      ]);
      await compileIfAvailable(result);
    },
  );

  test('replaceNotePartOf changes only the part_of property', () {
    final result = replaceNotePartOf(note, draft, [
      '[[par-1|Parent One]]',
      '[[par-2|Plan (v2)]]',
    ]);
    expect(
      removeNoteProperty(note, 'part_of'),
      removeNoteProperty(result, 'part_of'),
    );
  });

  test(
    'replaceNoteProperty preserves quoted and escaped link labels',
    () async {
      const link = '[[par-1|Say "hi" \\ there]]';
      final result = replaceNoteProperty(note, 'part_of', [link]);
      expect(scanNote('notes/kid.typ', result).properties['part_of'], [link]);
      await compileIfAvailable(result);
    },
  );

  test('replaceNoteProperty round trips Cyrillic and emoji labels', () async {
    for (final title in ['Проект', '🚀']) {
      final link = '[[par-1|$title]]';
      final result = replaceNoteProperty(note, 'part_of', [link]);
      expect(scanNote('notes/kid.typ', result).properties['part_of'], [link]);
      await compileIfAvailable(result);
    }
  });

  test(
    'retargetLinks changes link target and preserves its label and other text',
    () async {
      final source = replaceNoteProperty(note, 'part_of', [
        '[[old-1|Old title]]',
      ]);
      final result = retargetLinks(
        source,
        links: {'old-1': 'new-1'},
        plain: {'old-1': 'new-1'},
        plainKeys: {'part_of'},
      );
      expect(scanNote('notes/kid.typ', result).properties['part_of'], [
        '[[new-1|Old title]]',
      ]);
      expect(
        removeNoteProperty(source, 'part_of'),
        removeNoteProperty(result, 'part_of'),
      );
      await compileIfAvailable(result);
    },
  );

  test('retargetLinks updates bare and title-only part_of values', () {
    final bare = replaceNoteProperty(note, 'part_of', ['old-1']);
    expect(
      scanNote(
        'notes/kid.typ',
        retargetLinks(
          bare,
          links: {'old-1': 'new-1'},
          plain: {'old-1': 'new-1'},
          plainKeys: {'part_of'},
        ),
      ).properties['part_of'],
      ['new-1'],
    );

    final titleOnly = replaceNoteProperty(note, 'part_of', ['[[Old Name]]']);
    expect(
      scanNote(
        'notes/kid.typ',
        retargetLinks(titleOnly, links: {'Old Name': 'New Name'}),
      ).properties['part_of'],
      ['[[New Name]]'],
    );
  });

  test('retargetLinks leaves unmatched part_of links unchanged', () {
    final source = replaceNoteProperty(note, 'part_of', [
      '[[old-1|Old title]]',
    ]);
    expect(retargetLinks(source, links: {'other-1': 'new-1'}), source);
  });
}
