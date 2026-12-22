import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('picturePaths keeps safe asset paths once, in order', () {
    expect(
      picturePaths(
        'assets/b.png, assets/a.png,assets/b.png, ../x.png, notes/a.typ',
      ),
      ['assets/b.png', 'assets/a.png'],
    );
    expect(picturePaths(null), isEmpty);
    expect(picturePaths(['assets/a.png']), ['assets/a.png']);
  });

  test("notePicture is the page's own picture, else the first on the page", () {
    NoteRef note(Map<String, Object?> properties) => NoteRef(
      id: 'a',
      path: 'people/a.typ',
      title: 'A',
      kind: 'person',
      outgoingLinks: const [],
      properties: properties,
      attachments: const [
        AttachmentRef(path: 'assets/doc.pdf', kind: 'file'),
        AttachmentRef(path: 'assets/page.png', kind: 'image'),
      ],
    );
    expect(notePicture(note(const {})), 'assets/page.png');
    expect(
      notePicture(note(const {'pictures': 'assets/a.png'})),
      'assets/a.png',
    );
  });
}
