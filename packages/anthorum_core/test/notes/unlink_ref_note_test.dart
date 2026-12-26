import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('unlinks a matching ref note', () {
    expect(
      unlinkRefNote('Met #tylog.ref-note("b1")[Berta] today', 'b1'),
      'Met Berta today',
    );
  });

  test('leaves a link to another id untouched', () {
    const source = 'Met #tylog.ref-note("b2")[Berta] today';
    expect(unlinkRefNote(source, 'b1'), source);
  });

  test('unlinks every matching link while preserving surrounding bytes', () {
    const source =
        'Before  #tylog.ref-note("b1")[Berta]  after  \n'
        'and #tylog.ref-note("b1")[Berta] stays  \n';
    expect(
      unlinkRefNote(source, 'b1'),
      'Before  Berta  after  \n'
      'and Berta stays  \n',
    );
  });

  test('round trips a note source through link and unlink', () {
    const source = '= Day\n\nMet Berta today  \n';
    final linked = linkMentionInline(
      source,
      EnrichMention(surface: 'Berta', type: 'person', line: 3),
      NoteRef(
        id: 'b1',
        title: 'Berta',
        kind: 'person',
        path: 'notes/b.typ',
        outgoingLinks: const [],
      ),
    );
    expect(unlinkRefNote(linked, 'b1'), source);
  });

  test('leaves a call with an extra label argument untouched', () {
    const source = '#tylog.ref-note("b1", label: "x")[Berta]';
    expect(unlinkRefNote(source, 'b1'), source);
  });

  test('leaves a call inside backticks untouched', () {
    const source = '`#tylog.ref-note("b1")[Berta]`';
    expect(unlinkRefNote(source, 'b1'), source);
  });

  test('returns a source with no matching link unchanged', () {
    const source = 'Plain text';
    expect(unlinkRefNote(source, 'b1'), same(source));
  });
}
