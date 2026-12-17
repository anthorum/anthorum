import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/paged_notes.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum_core/models.dart';

void main() {
  const summary = NodeSummary(
    id: 'one',
    type: 'note',
    title: 'Old title',
    attributesJson: '{"path":"one.typ"}',
    updatedAtMs: 0,
  );
  const liveNote = NoteRef(
    id: 'one',
    path: 'one.typ',
    title: 'Live title',
    kind: 'person',
    outgoingLinks: [],
  );

  test('uses the live kind and title', () {
    final notes = <String, NoteRef>{};
    addLivePagedNote(notes, summary, {'one.typ': liveNote});
    expect(notes['one.typ']!.kind, 'person');
    expect(notes['one.typ']!.title, 'Live title');
  });

  test('skips paths absent from the live index', () {
    final notes = <String, NoteRef>{};
    addLivePagedNote(notes, summary, {});
    expect(notes, isEmpty);
  });

  test('skips deleted notes', () {
    final notes = <String, NoteRef>{};
    const deleted = NodeSummary(
      id: 'one',
      type: 'note',
      title: 'Old title',
      attributesJson: '{"path":"one.typ","deletedAtMs":1}',
      updatedAtMs: 0,
    );
    addLivePagedNote(notes, deleted, {'one.typ': liveNote});
    expect(notes, isEmpty);
  });

  test('uses the summary kind when the live index is unavailable', () {
    final notes = <String, NoteRef>{};
    addLivePagedNote(notes, summary, null);
    expect(notes['one.typ']!.kind, 'note');
  });

  // W55.T102: two files that share an id have one row between them, so the
  // Library counted 5,097 articles where the index held 5,099.
  test('index notes without a row of their own are listed too', () {
    const twin = NoteRef(
      id: 'one',
      path: 'one copy.typ',
      title: 'Live title',
      kind: 'person',
      outgoingLinks: [],
    );
    final live = {'one.typ': liveNote, 'one copy.typ': twin};
    final notes = <String, NoteRef>{};
    addLivePagedNote(notes, summary, live);
    addIndexOnlyNotes(notes, live);
    expect(notes.keys, unorderedEquals(['one.typ', 'one copy.typ']));
    // The row's note is kept as it is.
    expect(notes['one.typ']!.id, 'one');
    addIndexOnlyNotes(notes, null);
    expect(notes, hasLength(2));
  });
}
