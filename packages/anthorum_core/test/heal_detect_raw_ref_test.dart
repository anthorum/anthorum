import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_apply.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_run.dart';
import 'package:anthorum_core/src/scanner.dart';

import 'heal_test_support.dart';

void main() {
  const path = 'notes/imported.typ';
  Future<List<dynamic>> detect(
    String source, {
    bool hasFormat = true,
    String notePath = path,
  }) async => run(
    detectRawRef,
    healCtx(
      notes: [
        if (hasFormat)
          healNote(
            'imported',
            notePath,
            'Imported',
            properties: {'import_format': 'logseq'},
          )
        else
          healNote('plain', notePath, 'Plain'),
      ],
      files: {notePath: source},
    ),
  );

  test('rewrites inline raw refs and records tier one evidence', () async {
    const source = 'Run `x = #tylog.ref-note("a b")[a b]` now';
    final records = await detect(source);
    expect(records, hasLength(1));
    final record = records.single;
    expect(record.detector, 'raw-ref');
    expect(record.tier, 1);
    expect(record.edits.single.before, '#tylog.ref-note("a b")[a b]');
    expect(record.edits.single.after, '[[a b]]');
    expect(unescapeMarkup('a b'), 'a b');
  });

  test('preserves a differing label', () async {
    final records = await detect('`#tylog.ref-note("Page")[shown]`');
    expect(records.single.edits.single.after, '[[Page|shown]]');
  });

  test(
    'groups repeated identical calls and records different calls separately in a fence',
    () async {
      final source =
          '```typ\n'
          '#tylog.ref-note("a")[a] #tylog.ref-note("b")[b]\n'
          '#tylog.ref-note("a")[a]\n```';
      final records = await detect(source);
      expect(records, hasLength(2));
      final a = records.singleWhere((r) => r.edits.first.after == '[[a]]');
      expect(a.edits, hasLength(2));
      expect(
        records.singleWhere((r) => r.edits.first.after == '[[b]]').edits,
        hasLength(1),
      );
    },
  );

  test('rewrites line and block comment refs', () async {
    final records = await detect(
      '// see #tylog.ref-note("x")[x]\n/* #tylog.ref-note("y")[z] */',
    );
    expect(
      records.map((r) => r.edits.single.after),
      containsAll(['[[x]]', '[[y|z]]']),
    );
  });

  test('unescapes markup in labels', () async {
    final records = await detect(
      r'`#tylog.ref-note("snake_case")[snake\_case]`',
    );
    expect(records.single.edits.single.after, '[[snake_case]]');
  });

  test(
    'ignores normal markup, non-imported notes, unsafe calls, and thesis notes',
    () async {
      expect(await detect('#tylog.ref-note("x")[x]'), isEmpty);
      expect(
        await detect('`#tylog.ref-note("x")[x]`', hasFormat: false),
        isEmpty,
      );
      expect(await detect('`#tylog.ref-note("x", heading: "H")[x]`'), isEmpty);
      expect(await detect('`#tylog.ref-note("x")`'), isEmpty);
      expect(await detect('`#tylog.ref-note("a|b")[label]`'), isEmpty);
      expect(await detect('`#tylog.ref-note("a]]b")[label]`'), isEmpty);
      expect(
        await detect(
          '`#tylog.ref-note("x")[x]`',
          notePath: 'projects/thesis/note.typ',
        ),
        isEmpty,
      );
    },
  );

  test('case three edits compile in a temporary vault', () async {
    if (await Process.run('typst', [
      '--version',
    ]).then((r) => r.exitCode != 0)) {
      markTestSkipped('Typst is not installed');
      return;
    }
    const source =
        '#import "/_system/tylog.typ" as tylog\n'
        '```typ\n#tylog.ref-note("a")[a] #tylog.ref-note("b")[b]\n'
        '#tylog.ref-note("a")[a]\n```\n';
    final records = await detect(source);
    var edited = source;
    for (final record in records) {
      edited = applyEdits(edited, record)!;
    }
    final root = await Directory.systemTemp.createTemp('anthorum_raw_ref_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/notes').create(recursive: true);
    await Directory('${root.path}/_system').create();
    final repo = Directory.current.parent.parent;
    await File(
      '${repo.path}/typst/tylog/lib.typ',
    ).copy('${root.path}/_system/tylog.typ');
    await File('${root.path}/notes/imported.typ').writeAsString(edited);
    expect(await typstCompiles(root, 'notes/imported.typ'), isTrue);
  });
}
