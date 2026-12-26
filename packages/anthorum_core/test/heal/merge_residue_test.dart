import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _header = '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "20261027-230735-flowgroove",
  title: "flowgroove",
  kind: "project",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: (:),
)

= flowgroove

''';

// Shape of notes/flowgroove.typ after the 2026-11-13 bulk merge.
const _damaged = '''$_header
// merged from articles/FlowGroove (2).typ id md-3b7a2305beedce32 tags tags: (), aliases aliases: (), properties properties: ("import_format": "markdown", "import_sha256": "3b7a",),
== Merged from FlowGroove (2026-11-13)

= FlowGroove

title:: FlowGroove — Real\\-Time Setlist Sync
tags:: \\#музыка \\#кавер\\-группы \\#синхронизация сет\\-листов
type:: article
journal\\-day:: \\[\\[2026\\-04\\-27\\]\\]
status:: processed
read\\_status:: unread
url:: #link("https://flowgroove.app/")[https:\\/\\/flowgroove.app\\/]

#strong[Summary]
FlowGroove syncs setlists.

// merged from articles/flowgroove.app - FlowGroove.typ id md-77347c77f024416d tags tags: ("музыка", "workflow",), aliases aliases: (), properties properties: ("status": "unread",),
== Merged from FlowGroove (2026-11-13)


= FlowGroove

== Summary

Rehearsal app.
''';

void main() {
  test('repairs the flowgroove merge residue', () {
    final repair = repairMergeResidue(_damaged, path: 'notes/flowgroove.typ')!;
    final text = repair.source;
    expect(repair.markers, 2);
    expect(repair.headings, 2);
    expect(text, isNot(contains('// merged from')));
    expect(text, isNot(contains('::')));
    expect(text, isNot(contains('\n= FlowGroove')));
    expect('== Merged from FlowGroove (2026-11-13)'.allMatches(text).length, 2);
    expect(
      text,
      contains('- journal day: #tylog.date-ref("2026-04-27")[2026-04-27]'),
    );
    expect(text, contains('- url: #link("https://flowgroove.app/")'));
    expect(text, isNot(contains('read status')));
    expect(text, isNot(contains('- type:')));
    expect(text, contains('FlowGroove syncs setlists.'));
    expect(text, contains('Rehearsal app.'));
    final note = scanNote('notes/flowgroove.typ', text);
    expect(note.title, 'flowgroove');
    expect(
      note.tags,
      containsAll([
        'музыка',
        'кавер-группы',
        'синхронизация-сет-листов',
        'workflow',
      ]),
    );
    // 'FlowGroove' folds to the page title, so it is not an alias.
    expect(note.aliases, ['FlowGroove — Real-Time Setlist Sync']);
    expect(repairMergeResidue(text, path: 'notes/flowgroove.typ'), isNull);
  });

  test('leaves the page\'s own leading property lines alone', () {
    const page = '''${_header}author:: Ann
source:: web

Text.
''';
    expect(repairMergeResidue(page, path: 'notes/a.typ'), isNull);
  });

  test('leaves key:: runs outside merged sections alone (templates, logs)', () {
    const page = '''${_header}Intro.

== Template

tags:: тег1, тег2, тег3
title:: [Заголовок статьи]
''';
    expect(repairMergeResidue(page, path: 'notes/AGENTS.typ'), isNull);
  });

  test(
    'inside a merged section: secrets stay, markup is not a tag, repeats go',
    () {
      const page = '''$_header
// merged from notes/b.typ id md-1 tags tags: (), aliases aliases: (), properties properties: (:),
== Merged from Flowgroove (2026-11-13)

= Flowgroove

tag:: #tylog.ref-note("m")[movie]
alias:: Flow, FLOW
url:: https://x.org

#line(length: 100%)

= flowgroove

Body.

login:: me
pswrd:: hunter2
''';
      final repair = repairMergeResidue(page, path: 'notes/flowgroove.typ')!;
      final text = repair.source;
      expect(text, contains('- tag: #tylog.ref-note("m")[movie]'));
      expect(repair.addedTags, isEmpty);
      expect(repair.addedAliases, ['Flow']);
      expect(text, contains('aliases: ("Flow",)'));
      expect(text, isNot(contains('\n= flowgroove\n\nBody')));
      expect(text, contains('Body.'));
      expect(text, contains('login:: me\npswrd:: hunter2'));
    },
  );

  test('aliases drop Logseq brackets and numbered duplicate copies', () {
    const page = '''$_header
// merged from notes/a (1).typ id md-1 tags tags: (), aliases aliases: (), properties properties: (:),
== Merged from Groove page (1) (2026-11-13)

Copy zero.

// merged from notes/c (2).typ id md-3 tags tags: (), aliases aliases: (), properties properties: (:),
== Merged from Groove page (2) (2026-11-13)

Copy one.

// merged from notes/b.typ id md-2 tags tags: (), aliases aliases: (), properties properties: (:),
== Merged from Flow]] in [[Groove (2026-11-13)

Copy two.
''';
    final repair = repairMergeResidue(page, path: 'notes/flowgroove.typ')!;
    expect(repair.addedAliases, ['Groove page', 'Flow in Groove']);
  });

  test('never touches protected thesis pages or pages without a header', () {
    expect(repairMergeResidue(_damaged, path: 'projects/thesis/a.typ'), isNull);
    expect(repairMergeResidue('// merged from a id b tags ()\n'), isNull);
  });
}
