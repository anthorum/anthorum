import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('a name in another script keeps its letters (21.8)', () {
    expect(documentSlug('Мой отчёт 2'), 'мой-отчёт-2');
    expect(documentSlug('Relatório: final!'), 'relatório-final');
    expect(documentSlug('Final report'), 'final-report');
    expect(documentSlug('?!'), 'document');
  });

  test('a citation after a web address is checked (21.7)', () {
    expect(
      citedKeys(['See https://example.org/a and @smith2020. // not @gone']),
      {'smith2020'},
    );
    expect(citedKeys(['`a // b` then @jones // @gone']), {'jones'});
  });

  test('words count what is read, not the arguments of calls (21.23)', () {
    int words(String source) => typstWordCount(source);
    expect(words('#tylog.tag("lab work") One'), 1);
    expect(
      words(
        '#figure(image("a b.png", width: 50%), caption: [The #emph[hall]])',
      ),
      2,
    );
    expect(words('#tylog.task(id: "t 1", text: "Buy putty", done: true)'), 2);
    expect(words('#link("https://example.org/a")[The site] two'), 3);
    expect(words('#f(not closed'), 2);
  });

  test('a one-line template call ends on its line (25.9)', () {
    const outline = '\n#outline(title: "Contents")\n= Heading\n';
    expect(
      projectFileTitle('#show: thesis.with(lang: "en")$outline', 'main'),
      'Heading',
    );
    expect(
      projectFileTitle(
        '#show: thesis.with(note: [a) b], sign: ")", title: "Mine")$outline',
        'main',
      ),
      'Mine',
    );
    expect(
      projectFileTitle('#show: thesis.with(\n  // a )\n  title: "Two"\n)', 'x'),
      'Two',
    );
  });

  test('a report includes a page whose name has a quote (24.4)', () {
    final source = generateReportSource('R', const [
      NoteRef(
        id: 'q',
        path: 'notes/The "best" lamp.typ',
        title: 'Q',
        outgoingLinks: [],
      ),
    ]);
    expect(source, contains(r'#include "/notes/The \"best\" lamp.typ"'));
  });
}
