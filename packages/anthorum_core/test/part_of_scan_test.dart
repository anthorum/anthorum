import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  String note({
    required String id,
    required String title,
    Map<String, Object?> properties = const {},
    List<String> aliases = const [],
    String body = '',
  }) =>
      '${replaceNoteHeader(
        '',
        NoteMetadataDraft(
          id: id,
          title: title,
          kind: 'note',
          aliases: aliases,
          properties: properties,
        ),
      )}$body';

  final parent = scanNote(
    'notes/parent.typ',
    note(
      id: 'par-1',
      title: 'Parent One',
      aliases: ['Mother'],
    ),
  );

  NoteRef child(Object? partOf, {Map<String, Object?> extra = const {}, String body = ''}) =>
      scanNote(
        'notes/child.typ',
        note(
          id: 'child-1',
          title: 'Child One',
          properties: {'part_of': partOf, ...extra},
          body: body,
        ),
      );

  test('scans every supported header and body form of part_of', () {
    final bareId = child(['par-1']);
    expect(bareId.partOf, ['par-1']);

    final linkedId = child(['[[par-1|Parent One]]']);
    expect(linkedId.partOf, ['par-1']);
    expect(childrenByParent([parent, linkedId])['par-1'], contains(linkedId));

    final linkedIdString = child('[[par-1|Parent One]]');
    expect(linkedIdString.partOf, ['par-1']);
    expect(childrenByParent([parent, linkedIdString])['par-1'], contains(linkedIdString));

    final linkedTitle = child(['[[Parent One]]']);
    expect(linkedTitle.partOf, ['Parent One']);
    expect(childrenByParent([parent, linkedTitle])['par-1'], contains(linkedTitle));

    final alias = child(['Mother']);
    expect(alias.partOf, ['Mother']);
    expect(childrenByParent([parent, alias])['par-1'], contains(alias));

    expect(
      child(['par-1', '[[par-1|Parent One]]', '[[par-2|Other]]']).partOf,
      ['par-1', 'par-2'],
    );

    expect(
      child(
        ['[[par-1|Parent One]]'],
        extra: {'project': 'par-1'},
      ).partOf,
      ['par-1'],
    );

    final withBodyParent = child(
      ['[[par-1|Parent One]]'],
      body: '\npart of:: [[Parent One]]\n',
    );
    expect(withBodyParent.partOf, ['par-1', 'Parent One']);
    expect(
      childrenByParent([parent, withBodyParent])['par-1']
          ?.where((entry) => entry.id == withBodyParent.id)
          .length,
      1,
    );

    expect(linkedId.outgoingLinks, contains('par-1'));
    expect(bareId.outgoingLinks, isNot(contains('par-1')));

    final fallback = scanNote(
      'notes/fallback.typ',
      note(
        id: 'fallback-1',
        title: 'Fallback Child',
        properties: {'part_of': ['[[par-1|Parent One]]']},
      ),
    );
    expect(fallback.partOf, ['par-1']);

    expect(linkedId.toJson()['partOf'], ['par-1']);
  });
}
