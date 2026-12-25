import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/metadata_lines.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../w48/typst_compile.dart';

const _iade = NoteRef(
  id: '20260715-001621-iade',
  path: 'notes/iade.typ',
  title: 'IADE',
  outgoingLinks: [],
);
const _unidcom = NoteRef(
  id: 'uni-1',
  path: 'notes/unidcom.typ',
  title: 'UNIDCOM',
  outgoingLinks: [],
);
const _otherIade = NoteRef(
  id: 'other-iade',
  path: 'notes/other-iade.typ',
  title: 'IADE',
  outgoingLinks: [],
);
const _notes = [_iade, _unidcom];

NoteRef _child(String parent) => NoteRef(
  id: 'child',
  path: 'notes/child.typ',
  title: 'Child',
  outgoingLinks: const [],
  properties: {
    'part_of': [parent],
  },
);

void main() {
  setUp(() => partOfWritesLinks = false);

  test('displays each parent form using the live title', () {
    for (final parent in [
      '[[20260715-001621-iade|IADE]]',
      '20260715-001621-iade',
      '[[IADE]]',
      '[[20260715-001621-iade|Old title]]',
    ]) {
      expect(
        metadataLines(_child(parent), _notes),
        'part of:: IADE',
        reason: parent,
      );
    }
  });

  for (final links in [false, true]) {
    group(links ? 'link writes' : 'bare writes', () {
      if (links) {
        setUp(() {
          partOfWritesLinks = true;
          addTearDown(() => partOfWritesLinks = true);
        });
      }

      test('unchanged lines normalize each parent form', () {
        for (final parent in [
          '[[20260715-001621-iade|IADE]]',
          '20260715-001621-iade',
          '[[IADE]]',
        ]) {
          final note = _child(parent);
          final draft = applyMetadataLines(
            note,
            metadataLines(note, _notes),
            _notes,
          );
          expect(draft.properties['part_of'], [
            links ? '[[20260715-001621-iade|IADE]]' : '20260715-001621-iade',
          ], reason: parent);
        }
      });

      test('typing a second parent resolves both titles', () {
        final draft = applyMetadataLines(
          _child('[[20260715-001621-iade|IADE]]'),
          'part of:: IADE, UNIDCOM',
          _notes,
        );
        expect(
          draft.properties['part_of'],
          links
              ? ['[[20260715-001621-iade|IADE]]', '[[uni-1|UNIDCOM]]']
              : ['20260715-001621-iade', 'uni-1'],
        );
      });

      test('keeps the existing parent id when titles repeat', () {
        final draft = applyMetadataLines(
          _child('[[20260715-001621-iade|IADE]]'),
          'part of:: IADE',
          [_otherIade, _iade],
        );
        expect(draft.properties['part_of'], [
          links ? '[[20260715-001621-iade|IADE]]' : '20260715-001621-iade',
        ]);
      });

      test('keeps an unknown typed parent', () {
        final draft = applyMetadataLines(
          _child('20260715-001621-iade'),
          'part of:: Nowhere',
          _notes,
        );
        expect(draft.properties['part_of'], [
          links ? '[[Nowhere]]' : 'Nowhere',
        ]);
      });

      test('removing the line removes the property', () {
        final draft = applyMetadataLines(
          _child('[[20260715-001621-iade|IADE]]'),
          'alias:: Example',
          _notes,
        );
        expect(draft.properties.containsKey('part_of'), isFalse);
      });

      testWidgets('written header compiles and preserves bytes outside it', (
        tester,
      ) async {
        final initial = NoteMetadataDraft(
          id: 'child',
          title: 'Child',
          properties: const {
            'part_of': ['20260715-001621-iade'],
          },
        );
        final oldHeader = serializeNoteHeader(initial);
        final before =
            '#import "/_system/tylog.typ" as tylog\n\n'
            '$oldHeader\n\nA body with *emphasis*.\n\nSecond paragraph.\n';
        final note = _child('20260715-001621-iade');
        final draft = applyMetadataLines(
          note,
          'part of:: IADE, UNIDCOM',
          _notes,
        );
        final after = replaceNoteHeader(before, draft);
        expect(
          after.replaceFirst(serializeNoteHeader(draft), '<header>'),
          before.replaceFirst(oldHeader, '<header>'),
        );
        await expectTypstCompiles(tester, after);
      });
    });
  }
}
