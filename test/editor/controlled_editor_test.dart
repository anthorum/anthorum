import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';

void main() {
  test('issue preview omits leading project and marker references', () {
    const line =
        '- 09:15 #tylog.ref-note("project")[TyLog] '
        '#tylog.ref-note("marker:fixit")[fixit] P2 issue sync test';
    expect(issuePreview(line), 'P2 issue sync test');
  });

  test('issue metadata is absent from linked-reference excerpts', () {
    const line =
        '- #tylog.ref-note("p")[Project] bug #metadata(("tylog-issue-status": "done"))';
    expect(_excerpts(line, {'p'}), ['• Project bug']);
  });

  test('blank lines inside a doing task do not split its call', () {
    const source =
        '#tylog.task(id: "t1", text: "First", status: "todo")\n\n'
        '#tylog.task(\n id: "t2",\n\n text: "Second", status: "doing"\n)';
    final blocks = parseControlledTypst(source).blocks;
    expect(blocks.map((b) => b.kind), [
      ControlledBlockKind.task,
      ControlledBlockKind.task,
    ]);
    expect(controlledBlockPreview(blocks.last), 'Second');
  });
  test(
    'a blank line inside a code fence does not split the block (W45.29)',
    () {
      // 2024-03-19 daily: the halves paired their backticks with neighbours and
      // the rich editor showed "`mermaid" plus unstyled lines.
      for (final source in [
        'a\n\n```py\nx = 1\n\ny = 2\n```\n\nb',
        '- item\n- ```sh\n  echo hi\n\n  echo bye\n  ```\n- next',
      ]) {
        final blocks = parseControlledTypst(source).blocks;
        final fence = blocks.singleWhere((b) => b.source.contains('```'));
        expect('```'.allMatches(fence.source).length, 2, reason: source);
      }
    },
  );
  test('a code fence is one block: `= x` inside is not a heading, `- x` not '
      'a list (audit 2026-11-29)', () {
    // An article's ``` fence opened with a `====` banner line: the parser split
    // it into a heading and the editor reverted every nearby edit.
    const source =
        'spend.\n\n```\n======== Set-Covering ========\nMinimum : 4\n'
        '- General Agent\n\n- CRM Agent\n```\n\nnext';
    final blocks = parseControlledTypst(source).blocks;
    expect(blocks.map((b) => b.kind), [
      ControlledBlockKind.paragraph,
      ControlledBlockKind.paragraph,
      ControlledBlockKind.paragraph,
    ]);
    expect('```'.allMatches(blocks[1].source).length, 2);
  });

  test('a closing ``` is not read as the next fence\'s opener', () {
    // Enter at the end of a fence's code added a blank line inside it; the
    // scan then paired the previous fence's closer with this opener and the
    // list item between them turned into a raw block (edit reverted).
    final blocks = parseControlledTypst(
      '```\na\n```\n\n- Model\n\n```\nb\n\nc\n```\n\n- next',
    ).blocks;
    expect(blocks.map((b) => b.source), [
      '```\na\n```',
      '- Model',
      '```\nb\n\nc\n```',
      '- next',
    ]);
  });

  test('text typed before a fence keeps it one block, and `+ x` inside it '
      'is code', () {
    // Typing at the start of a code block put the letter before the ```; the
    // block then read as a list and its closing ``` as the next opener.
    for (final fence in ['```', 'x```', 'x```py', '```code here']) {
      final source = '$fence\nSQLite\n+ FTS5\n```\n\nnext\n\n```\nb\n```';
      final blocks = parseControlledTypst(source).blocks;
      expect(blocks.map((b) => b.kind).toList(), [
        ControlledBlockKind.paragraph,
        ControlledBlockKind.paragraph,
        ControlledBlockKind.paragraph,
      ], reason: fence);
      expect(blocks[1].source, 'next', reason: fence);
    }
  });

  test('a paragraph that mentions ``` once does not swallow the next ones', () {
    final blocks = parseControlledTypst(
      'type ``` to open a fence\n\nsecond\n\nthird',
    ).blocks;
    expect(blocks.map((b) => b.source), [
      'type ``` to open a fence',
      'second',
      'third',
    ]);
  });

  test('blank line between tasks preserves both calls', () {
    const source =
        '#show: tylog.note.with(id: "p", title: "P", kind: "project")\n\n'
        '#tylog.task(id: "t1", text: "First", status: "todo")\n\n'
        '#tylog.task(id: "t2", text: "Second", status: "doing")';
    final blocks = parseControlledTypst(source).blocks;
    expect(blocks.map((b) => b.kind), [
      ControlledBlockKind.task,
      ControlledBlockKind.task,
    ]);
  });

  test('controlled parser hides source behind clean block previews', () {
    const source = '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "a", title: "A", kind: "note")

= Heading

#strong[Visible] and #tylog.tag("topic")

#custom-function()[Keep exactly]
''';
    final document = parseControlledTypst(source);
    expect(document.blocks.map((block) => block.kind), [
      ControlledBlockKind.heading,
      ControlledBlockKind.paragraph,
      // Cleanly delimited unknown calls stay in an editable paragraph.
      ControlledBlockKind.paragraph,
    ]);
    expect(document.blocks.map(controlledBlockPreview), [
      'Heading',
      'Visible and topic',
      'Keep exactly',
    ]);
  });

  test('adjacent heading and task remain separate styled blocks', () {
    const source = '''== header from mac
#tylog.task(
  id: "task-1",
  text: "Launch update",
  due: "2026-07-06",
  project: none,
)
= Next heading''';

    final document = parseControlledTypst(source);

    expect(document.blocks.map((block) => block.kind), [
      ControlledBlockKind.heading,
      ControlledBlockKind.task,
      ControlledBlockKind.heading,
    ]);
    expect(document.blocks.map(controlledBlockPreview), [
      'header from mac',
      'Launch update',
      'Next heading',
    ]);
    expect(document.blocks[1].source, startsWith('#tylog.task('));
    expect(document.blocks[1].source, endsWith(')'));
  });

  // The shape the Logseq importer emits — thousands of lines in a migrated
  // vault. Without this the `- ` demotes the task to a list, and the call is
  // rendered as an inline atom labelled with its first quoted string: the id.
  test('a task written as a list item is still its own task block', () {
    const source =
        '- #tylog.task(id: "t1", text: "Buy milk", status: "done")\n'
        '  - #tylog.task(id: "t2", text: "Sub", status: "done")';

    final document = parseControlledTypst(source);

    expect(document.blocks.map((block) => block.kind), [
      ControlledBlockKind.task,
      ControlledBlockKind.task,
    ]);
    expect(document.blocks.map(controlledBlockPreview), ['Buy milk', 'Sub']);
    // The marker + indent stay in the block source; that is what lets
    // replaceTaskText round-trip byte-for-byte.
    expect(document.blocks[1].source, startsWith('  - #tylog.task('));
  });

  test('mentionParts says which section or passage each mention points at', () {
    const source =
        '''idea for #tylog.ref-note("ch2", heading: "Memory models")[2.3]

the whole chapter #tylog.ref-note("ch2")[Ch 2]

quote #tylog.ref-note("other")[x] and #tylog.ref-note("CH2", label: "ch2-p4-a3f")[p. 4]''';
    expect(mentionParts(source, {'ch2'}).map((m) => (m.heading, m.label)), [
      ('Memory models', null),
      (null, null),
      (null, 'ch2-p4-a3f'),
    ]);
  });

  test(
    'an excerpt shows a section link by its label when the heading has ")"',
    () {
      const source =
          '- see #tylog.ref-note("ch5", heading: "Usability (optional, RQ1b)")[Evaluation › Usability (optional, RQ1b)]';
      expect(_excerpts(source, {'ch5'}), [
        '• see Evaluation › Usability (optional, RQ1b)',
      ]);
    },
  );

  test('mentionParts finds ref-note, @mention and [[wiki]] lines', () {
    const source = '''met #tylog.ref-note("fabricio")[Fabricio] about the launch

random note with no mention

owner is @fabricio for this project

see [[Fabricio Mardel]] notes

unrelated @someone else''';
    final targets = {'fabricio', 'fabricio mardel'};
    final excerpts = _excerpts(source, targets);
    expect(excerpts, [
      'met Fabricio about the launch',
      'owner is fabricio for this project',
      'see Fabricio Mardel notes',
    ]);
    expect(_excerpts(source, const {}), isEmpty);
    expect(_excerpts('nothing here', targets), isEmpty);
  });

  test('preview drops the full importer escape set, not a subset', () {
    final document = parseControlledTypst(
      '- С 10\\-16 доставка МФУ\n- \\+79050163009 телефон',
    );
    expect(
      controlledBlockPreview(document.blocks.single),
      ['• С 10-16 доставка МФУ', '• +79050163009 телефон'].join('\n'),
    );
  });

  test('source-mode preview keeps a bare email but strips a citation @', () {
    final document = parseControlledTypst('mail a@b.com and cite @knuth');
    expect(
      controlledBlockPreview(document.blocks.single),
      'mail a@b.com and cite knuth',
    );
  });

  test('a note link can point at a section or a passage', () {
    final section = applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      const MagicRequest(
        action: MagicAction.noteLink,
        id: 'chapter-2',
        value: 'Chapter 2 › Memory "models"',
        heading: 'Memory "models"',
      ),
    );
    expect(
      section.text,
      r'#tylog.ref-note("chapter-2", heading: "Memory \"models\"")[Chapter 2 › Memory "models"]',
    );
    final passage = applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      const MagicRequest(
        action: MagicAction.noteLink,
        id: 'baddeley2000',
        value: 'Baddeley 2000, p. 4',
        label: 'baddeley2000-p4-a3f',
      ),
    );
    expect(
      passage.text,
      '#tylog.ref-note("baddeley2000", label: "baddeley2000-p4-a3f")[Baddeley 2000, p. 4]',
    );
  });

  test('Magic actions emit escaped valid TyLog Typst', () {
    final linked = applyMagicEdit(
      'Amazon',
      const TextSelection(baseOffset: 0, extentOffset: 6),
      const MagicRequest(
        action: MagicAction.noteLink,
        id: 'amazon',
        value: 'Amazon',
      ),
    );
    expect(linked.text, '#tylog.ref-note("amazon")[Amazon]');

    final mention = applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      const MagicRequest(
        action: MagicAction.mention,
        id: 'fabricio-mardel',
        value: 'Fabricio Mardel',
      ),
    );
    // Same shape as noteLink — the old '@'-prefixed body was a second on-disk
    // spelling of the same reference that previews had to strip again.
    expect(mention.text, '#tylog.ref-note("fabricio-mardel")[Fabricio Mardel]');

    final task = applyMagicEdit(
      'write "report"',
      const TextSelection(baseOffset: 0, extentOffset: 14),
      const MagicRequest(
        action: MagicAction.task,
        id: 'task-1',
        due: '2026-07-13',
        project: 'phd',
      ),
    );
    expect(task.text, contains(r'text: "write \"report\""'));
    expect(task.text, contains('due: "2026-07-13"'));
    expect(task.text, contains('project: "phd"'));
  });

  test(
    'format, date, attachment, table, and citation actions are deterministic',
    () {
      SourceEdit edit(MagicRequest request, [String source = 'x']) =>
          applyMagicEdit(
            source,
            TextSelection(baseOffset: 0, extentOffset: source.length),
            request,
          );

      expect(
        edit(const MagicRequest(action: MagicAction.bold)).text,
        '#strong[x]',
      );
      expect(
        edit(const MagicRequest(action: MagicAction.italic)).text,
        '#emph[x]',
      );
      expect(
        edit(
          const MagicRequest(action: MagicAction.date, value: '2026-07-13'),
        ).text,
        '#tylog.date-ref("2026-07-13")[x]',
      );
      expect(
        edit(
          const MagicRequest(action: MagicAction.citation, value: 'smith-2026'),
        ).text,
        '@smith-2026',
      );
      // Better BibTeX keys carry ':' and '.' (Typst label charset).
      expect(
        edit(
          const MagicRequest(
            action: MagicAction.citation,
            value: 'smith:2026.ab',
          ),
        ).text,
        '@smith:2026.ab',
      );
      expect(
        () => edit(
          const MagicRequest(action: MagicAction.citation, value: 'bad key'),
        ),
        throwsArgumentError,
      );
      expect(
        edit(
          const MagicRequest(
            action: MagicAction.attachment,
            value: '/assets/a.pdf',
          ),
        ).text,
        '#tylog.attachment("/assets/a.pdf", kind: "file")[x]',
      );
      expect(
        edit(
          const MagicRequest(action: MagicAction.table, rows: 2, columns: 2),
        ).text,
        '#table(columns: 2, table.header([], [Column 2]), [], [], [], [])\n\n',
      );
    },
  );

  test('source Magic leaves a safe typing caret', () {
    final table = applyMagicEdit(
      'beforeafter',
      const TextSelection.collapsed(offset: 6),
      const MagicRequest(action: MagicAction.table, rows: 2, columns: 3),
    );
    expect(
      table.text,
      'before\n\n#table(columns: 3, table.header([], [Column 2], [Column 3]), [], [], [], [], [], [])\n\nafter',
    );
    expect(table.selection.baseOffset, table.text.indexOf('after'));
    expect(
      table.text.replaceRange(table.selection.start, table.selection.end, 'x'),
      contains(
        '#table(columns: 3, table.header([], [Column 2], [Column 3]), [], [], [], [], [], [])\n\nxafter',
      ),
    );

    for (final action in [MagicAction.bold, MagicAction.italic]) {
      final edit = applyMagicEdit(
        '',
        const TextSelection.collapsed(offset: 0),
        MagicRequest(action: action),
      );
      expect(
        edit.text.replaceRange(edit.selection.start, edit.selection.end, 'x'),
        action == MagicAction.bold ? '#strong[x]' : '#emph[x]',
      );
    }

    final heading = applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      const MagicRequest(action: MagicAction.heading),
    );
    expect(heading.text, '= \n\n');
    expect(
      heading.text.replaceRange(
        heading.selection.start,
        heading.selection.end,
        'Title',
      ),
      '= Title\n\n',
    );
  });

  test('a new empty list in source leaves the caret in it', () {
    final list = applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      const MagicRequest(action: MagicAction.list),
    );
    expect(
      list.text.replaceRange(list.selection.start, list.selection.end, 'Milk'),
      '- Milk\n\n',
    );
  });

  test('taskSnippet escapes quotes and backslashes', () {
    final result = taskSnippet(id: 't1', text: 'say "hi" \\ done');
    expect(result, contains(r'text: "say \"hi\" \\ done"'));
    expect(result, contains('id: "t1"'));
  });
}

List<String> _excerpts(String source, Set<String> targets) => [
  for (final mention in mentionParts(source, targets)) mention.text,
];
