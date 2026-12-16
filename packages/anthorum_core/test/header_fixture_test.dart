import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('basic note header matches the shared fixture', () {
    const draft = NoteMetadataDraft(
      id: 'fixture-1',
      title: 'He said "hi"',
      kind: 'person',
      tags: ['friend'],
      aliases: ['Fix'],
      properties: {
        'import_format': 'logseq',
        'import_source_name': 'Fixture.md',
      },
    );
    final fixture = File(
      '../../spec/fixtures/header/basic.typ',
    ).readAsStringSync().trimRight();
    expect(serializeNoteHeader(draft), fixture);
  });

  test('the derived kind tag is omitted from written tags', () {
    const draft = NoteMetadataDraft(
      id: 'person-1',
      title: 'Person',
      kind: 'person',
      tags: ['person', 'friend'],
    );
    expect(serializeNoteHeader(draft), contains('tags: ("friend",),'));
  });

  test('an explicit note tag is retained for the note kind', () {
    const draft = NoteMetadataDraft(
      id: 'note-1',
      title: 'Note',
      tags: ['note'],
    );
    expect(serializeNoteHeader(draft), contains('tags: ("note",),'));
  });
}
