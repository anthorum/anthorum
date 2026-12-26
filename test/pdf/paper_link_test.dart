import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/pdf/paper_link.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart' show Passage;

void main() {
  const pdfPath = 'projects/thesis/articles/a.pdf';

  NoteRef paper(
    String path, {
    List<String> refs = const [],
    Map<String, Object?> properties = const {},
  }) => NoteRef(
    id: path,
    path: 'papers/$path.typ',
    title: path,
    kind: 'paper',
    outgoingLinks: const [],
    fileRefs: refs,
    properties: properties,
  );

  VaultIndex index(List<NoteRef> notes) => VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
  );

  test('returns every paper page attaching the PDF', () {
    final result = paperPagesForPdf(
      index([
        paper('a', refs: const [pdfPath]),
        paper('b', refs: const [pdfPath]),
      ]),
      pdfPath,
    );
    expect(result.map((note) => note.id), ['a', 'b']);
  });

  test('pdf-primary selects only its paper page', () {
    final result = paperPagesForPdf(
      index([
        paper('a', refs: const [pdfPath]),
        paper(
          'b',
          refs: const [pdfPath],
          properties: const {'pdf-primary': pdfPath},
        ),
      ]),
      pdfPath,
    );
    expect(result.map((note) => note.id), ['b']);
  });

  test('does not return non-paper notes', () {
    final result = paperPagesForPdf(
      index([
        NoteRef(
          id: 'note',
          path: 'notes/note.typ',
          title: 'note',
          outgoingLinks: const [],
          fileRefs: const [pdfPath],
        ),
      ]),
      pdfPath,
    );
    expect(result, isEmpty);
  });

  test('matches file references with or without a leading slash', () {
    expect(
      paperPagesForPdf(
        index([
          paper('slash', refs: const ['/projects/thesis/articles/a.pdf']),
        ]),
        pdfPath,
      ).map((note) => note.id),
      ['slash'],
    );
    expect(
      paperPagesForPdf(
        index([
          paper('plain', refs: const [pdfPath]),
        ]),
        '/$pdfPath',
      ).map((note) => note.id),
      ['plain'],
    );
  });

  test('tapping a file or audio attachment opens its vault path', () {
    expect(
      tappedAttachmentPath(
        '#tylog.attachment("/projects/thesis/articles/a.pdf", kind: "file")[PDF]',
      ),
      'projects/thesis/articles/a.pdf',
    );
    expect(
      tappedAttachmentPath(
        '#tylog.attachment("/assets/song.m4a", kind: "audio")[Song]',
      ),
      'assets/song.m4a',
    );
    expect(
      tappedAttachmentPath(
        r'#tylog.attachment("/a/q\"x.pdf", kind: "file")[PDF]',
      ),
      'a/q"x.pdf',
    );
    expect(
      tappedAttachmentPath(
        '#tylog.attachment("/assets/p.png", kind: "image")[P]',
      ),
      isNull,
    );
    expect(tappedAttachmentPath('#tylog.ref-note("x")[X]'), isNull);
  });

  test('an attachment with no kind argument opens its vault path (T92)', () {
    expect(
      tappedAttachmentPath('#tylog.attachment("/assets/x.csv")[x.csv]'),
      'assets/x.csv',
    );
    expect(
      tappedAttachmentPath(
        '#tylog.attachment("/assets/x.csv", kind: "image")[x]',
      ),
      isNull,
    );
  });

  test('a note from a passage gets a short readable title', () {
    const short = Passage(
      id: 'x-p4-abc',
      page: 4,
      quote: 'the episodic\nbuffer',
    );
    expect(
      passageNoteTitle('baddeley2000', short),
      'baddeley2000 p. 4 — the episodic buffer',
    );
    const long = Passage(
      id: 'x-p1-abc',
      page: 1,
      quote: 'one two three four five six seven eight nine ten',
    );
    expect(
      passageNoteTitle('k', long),
      'k p. 1 — one two three four five six seven eight…',
    );
  });
}
