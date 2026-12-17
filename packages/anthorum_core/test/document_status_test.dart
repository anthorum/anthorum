import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const project = TypstProject(
    root: 'projects/thesis',
    main: 'thesis/main.typ',
    name: 'Dissertation',
    deadline: '2027-06-30',
  );

  test('word count leaves out code, comments, labels and references', () {
    const source = '''
#import "template.typ": *
#set text(lang: "en")
// a comment that does not count
= Introduction <intro>

The archive is a living thing, see @baddeley2000. Don't skip it.
/* block
comment */
```
raw code here
```
#emph[Two words]
''';
    // Introduction + The archive is a living thing see Don't skip it +
    // Two words.
    expect(typstWordCount(source), 13);
    expect(typstWordCount('Ещё одна глава'), 3);
  });

  test('chapters follow the include order, loose chapters last', () {
    final files = {
      'projects/thesis/thesis/main.typ':
          '#include "chapters/02-method.typ"\n'
          '#include "chapters/01-intro.typ"\n'
          '#include "missing.typ"\n',
      'projects/thesis/thesis/chapters/01-intro.typ': '= Intro\n\nOne two.',
      'projects/thesis/thesis/chapters/02-method.typ': '= Method\n\nThree.',
      'projects/thesis/thesis/chapters/03-draft.typ': 'Loose words here.',
    };
    final chapters = documentChapters(project, files);
    expect(chapters.map((c) => c.title), ['Method', 'Intro', '03-draft']);
    expect(chapters.map((c) => c.words), [2, 3, 3]);
    expect(chapters.map((c) => c.included), [true, true, false]);
  });

  test('days to deadline', () {
    expect(daysToDeadline(project, DateTime(2027, 6, 28, 23)), 2);
    expect(daysToDeadline(project, DateTime(2027, 7, 1)), -1);
    expect(
      daysToDeadline(const TypstProject(root: 'a', main: 'b'), DateTime(2027)),
      isNull,
    );
  });

  test('inbox lines carry the document tag', () {
    expect(documentInboxTags(project), {'dissertation', 'thesis'});
    const daily = '''
= 2026-12-15
- Read #tylog.ref-note("baddeley")[Baddeley] for the method #tylog.tag("thesis")
- Buy bread #tylog.tag("home")
- [ ] Ask supervisor about APA #tylog.tag("Dissertation")
''';
    final lines = documentInboxLines(
      'daily/2026/12/2026-12-15.typ',
      daily,
      documentInboxTags(project),
    );
    expect(lines.map((l) => l.text), [
      'Read Baddeley for the method',
      'Ask supervisor about APA',
    ]);
    expect(lines.map((l) => l.line), [2, 4]);
  });
}
