import 'dart:io';

import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/import/vault_import.dart';
import 'package:anthorum/import/vault_import_assets.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart' show scanNote;
import 'package:anthorum_core/storage.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The day is written on right after it was first read.
class _BusyDay extends LocalVaultStorage {
  _BusyDay(super.root, this.day, this.later);
  final String day, later;
  var reads = 0;

  @override
  Future<String> readText(String path) async {
    final text = await super.readText(path);
    if (path == day && ++reads == 1) await writeText(path, '$text$later');
    return text;
  }
}

void main() {
  late Directory root;
  late VaultStorage source, target;
  late AnthorumDatabase database;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('vault_import_');
    source = LocalVaultStorage(await Directory('${root.path}/old').create());
    target = LocalVaultStorage(await Directory('${root.path}/new').create());
    database = AnthorumDatabase(NativeDatabase.memory());
  });
  tearDown(() async {
    await database.close();
    await root.delete(recursive: true);
  });

  /// Stands in for the native library: a journal by its name, and each
  /// `![](…)` as the converter writes it.
  Future<ConvertedVaultNote?> convert(
    String dialect,
    String path,
    String markdown,
  ) async {
    final stem = path.split('/').last.replaceFirst('.md', '');
    final day = RegExp(r'^\d{4}_\d\d_\d\d$').hasMatch(stem)
        ? stem.replaceAll('_', '-')
        : null;
    final references = [
      for (final match in RegExp(r'!\[\]\(([^)]+)\)').allMatches(markdown))
        match[1]!,
    ];
    final body = markdown.replaceAllMapped(
      RegExp(r'!\[\]\(([^)]+)\)'),
      (match) => '#image("/assets/$dialect/${importAssetKey(match[1]!)}")',
    );
    return (
      relPath: day == null
          ? 'notes/$stem.typ'
          : 'daily/${day.substring(0, 4)}/${day.substring(5, 7)}/$day.typ',
      typst:
          '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(id: "$stem", title: "$stem", '
          'kind: "${day == null ? 'note' : 'daily'}", '
          'properties: ("import_source_name": "$stem.md",))\n\n'
          '= $stem\n\n$body',
      title: stem,
      kind: day == null ? 'note' : 'daily',
      date: day,
      aliases: <String>[],
      referencedAssets: references,
      wikilinkTargets: <String>[],
      diagnostics: <String>[],
    );
  }

  Future<VaultImportReport> run(
    String dialect, {
    VaultNoteConverter? converter,
    List<NoteRef> notes = const [],
  }) => importVault(
    opened: Vault.withStorage(target),
    source: source,
    dialect: dialect,
    database: database,
    notes: notes,
    onProgress: (_) {},
    cancelled: () => false,
    converter: converter ?? convert,
  );

  const day = 'daily/2025/01/2025-01-02.typ';
  const mine =
      '#import "/_system/tylog.typ" as tylog\n\n'
      '#show: tylog.note.with(id: "2025-01-02", title: "2025-01-02", '
      'kind: "daily", date: "2025-01-02")\n\n= 2025-01-02\n\nMine.\n';

  test(
    'a journal is added to a day once, however often it is imported',
    () async {
      await target.writeText(day, mine);
      await source.writeText('journals/2025_01_02.md', 'Fog in the harbour.\n');
      final first = await run('logseq');
      expect((first.appended, first.complete), (1, true));
      final text = await target.readText(day);
      expect(text, startsWith(mine));

      // Another page makes it a new import of the same journal.
      await source.writeText('pages/Boats.md', 'Two.\n');
      final second = await run('logseq');
      expect((second.pages, second.appended), (1, 0));
      expect(await target.readText(day), text);

      // Changed words are new, and counted as such.
      await source.writeText('journals/2025_01_02.md', 'Sun in the harbour.\n');
      final third = await run('logseq');
      expect((third.appended, third.changedCopies), (1, 1));
      expect(await target.readText(day), contains('Sun in the harbour.'));
    },
  );

  test('words written on the day during the import stay', () async {
    target = _BusyDay(Directory('${root.path}/new'), day, 'Later.\n');
    await target.writeText(day, mine);
    await source.writeText('journals/2025_01_02.md', 'Fog in the harbour.\n');
    await run('logseq');
    final text = await target.readText(day);
    expect(text, startsWith('${mine}Later.\n'));
    expect(text, contains('Fog in the harbour.'));
  });

  test('a page that came by sync keeps its name', () async {
    await source.writeText('pages/Boats.md', 'Two.\n');
    const other = 'Boats of the phone\n';
    final first = await run(
      'logseq',
      converter: (dialect, path, markdown) async {
        await target.writeText('notes/Boats.typ', other);
        return convert(dialect, path, markdown);
      },
    );
    expect(first.complete, isFalse);
    expect(await target.readText('notes/Boats.typ'), other);

    final second = await run('logseq');
    expect((second.pages, second.complete), (1, true));
    expect(await target.readText('notes/Boats.typ'), other);
    expect(
      (await target.list(path: 'notes')).where((e) => e.path.contains('Boats')),
      hasLength(2),
    );
  });

  test('a journal an older version added is known by its words', () async {
    const old = '$mine\n== From Logseq\n\nFog in the harbour.\n';
    await target.writeText(day, old);
    await source.writeText('journals/2025_01_02.md', 'Fog in the harbour.\n');
    expect((await run('logseq')).appended, 0);
    expect(await target.readText(day), old);
  });

  test('pictures of one name in two folders both arrive', () async {
    await source.writeText('a/pic.png', 'A');
    await source.writeText('b/pic.png', 'B');
    await source.writeText('files/Only one.png', 'C');
    await source.writeText('a/One.md', '![](pic.png)');
    await source.writeText('Two.md', '![](b/pic.png) ![](only%20one.png)');
    final report = await run('obsidian');
    expect((report.assetsCopied, report.assetsMissing), (3, 0));
    Future<List<String>> shown(String note) async => [
      for (final match in RegExp(
        r'#image\("/([^"]+)"\)',
      ).allMatches(await target.readText(note)))
        await target.readText(match[1]!),
    ];
    expect(await shown('notes/One.typ'), ['A']);
    expect(await shown('notes/Two.typ'), ['B', 'C']);
  });

  test('a picture never takes the place of another vault\'s', () async {
    await target.writeText('assets/obsidian/a/pic.png', 'older');
    await source.writeText('a/pic.png', 'newer');
    await source.writeText('One.md', '![](a/pic.png)');
    await run('obsidian');
    expect(await target.readText('assets/obsidian/a/pic.png'), 'older');
    expect(await target.readText('assets/obsidian/a/pic (2).png'), 'newer');
    expect(
      await target.readText('notes/One.typ'),
      contains('"/assets/obsidian/a/pic (2).png"'),
    );
  });

  test('missing files and unclear names are listed', () async {
    await source.writeText('x/a/pic.png', 'A');
    await source.writeText('x/b/pic.png', 'B');
    await source.writeText(
      'One.md',
      '![](pic.png) ![](gone.png) ![](../../no.png)',
    );
    final report = await run('obsidian');
    expect((report.assetsCopied, report.assetsMissing), (1, 2));
    expect(report.details.join('\n'), contains('gone.png: file not found'));
    expect(report.details.join('\n'), contains('used x/a/pic.png'));
  });

  test('a Markdown link to an imported page is a page link', () async {
    const links = [
      '[one](Amber.md)',
      '[two](../pages/Sea%20glass.md)',
      '[three](<Sea glass.md#Green part>)',
      '[four](../journals/2025_01_02.md)',
      // Left as they are:
      '[gone](Gone.md)',
      '[site](https://example.org/Amber.md)',
      '![picture](Amber.md)',
      '`[code](Amber.md)`',
      '```\n[code](Amber.md)\n```',
      '[twice](Twin.md)',
    ];
    await source.writeText('pages/Links.md', links.join('\n\n'));
    await source.writeText('pages/Amber.md', 'a');
    await source.writeText('pages/Sea glass.md', 'b');
    await source.writeText('journals/2025_01_02.md', 'c');
    await source.writeText('pages/Twin.md', 'd');
    await source.writeText('pages/100% sure.md', 'f');
    await source.writeText('pages/other/Twin.md', 'e');
    for (final dialect in ['obsidian', 'logseq']) {
      var seen = '';
      await run(
        dialect,
        converter: (dialect, path, text) {
          if (path.endsWith('Links.md')) seen = text;
          return convert(dialect, path, text);
        },
      );
      expect(seen.split('\n\n').take(4), [
        '[[Amber|one]]',
        '[[Sea glass|two]]',
        '[[Sea glass#Green part|three]]',
        // Only Logseq writes a journal's day with underscores.
        dialect == 'logseq' ? '[[2025-01-02|four]]' : '[[2025_01_02|four]]',
      ], reason: dialect);
      expect(seen, endsWith(links.skip(4).join('\n\n')), reason: dialect);
      await database.close();
      database = AnthorumDatabase(NativeDatabase.memory());
    }
  });

  test('a note that fails is named and the others are imported', () async {
    await source.writeText('pages/Bad.md', 'x');
    await source.writeText('pages/Good.md', 'y');
    final report = await run(
      'logseq',
      converter: (dialect, path, text) => path.contains('Bad')
          ? throw StateError('no')
          : convert(dialect, path, text),
    );
    expect((report.pages, report.complete), (1, false));
    expect(report.details.join(), contains('pages/Bad.md'));
  });

  /// The pages of the vault as the app knows them.
  Future<List<NoteRef>> pages() async => [
    for (final entry in await target.list(recursive: true))
      if (entry.path.endsWith('.typ'))
        scanNote(entry.path, await target.readText(entry.path)),
  ];

  test('equal pages of two folders are both imported, once', () async {
    await source.writeText('a/Plan.md', 'Same.');
    await source.writeText('b/Plan.md', 'Same.');
    await source.writeText('c/Plan.md', 'Other.');
    final first = await run('obsidian');
    expect((first.pages, first.unchanged, first.changedCopies), (3, 0, 0));
    expect(await target.exists('notes/Plan (3).typ'), isTrue);

    // One more page makes it a new import, which knows all three.
    await source.writeText('New.md', 'New.');
    final second = await run('obsidian', notes: await pages());
    expect((second.pages, second.unchanged), (1, 3));
    expect(await target.exists('notes/Plan (4).typ'), isFalse);
  });

  test('a second import of the same files says that nothing is new', () async {
    await source.writeText('pic.png', 'A');
    await source.writeText('One.md', '![](pic.png)');
    await run('obsidian');
    final again = await run('obsidian', notes: await pages());
    expect((again.pages, again.unchanged, again.skippedEmpty), (0, 1, 0));
    expect(
      (again.assetsCopied, again.assetsPresent, again.assetsSkipped),
      (0, 1, 0),
    );
  });

  test('a link counts as without a page only when it finds none', () async {
    await target.writeText(
      'notes/kept.typ',
      '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "k", title: "Trip/Plan", '
          'aliases: ("Journey",))\n= Trip/Plan\n',
    );
    await source.writeText('One.md', 'x');
    final report = await run(
      'obsidian',
      notes: await pages(),
      converter: (dialect, path, text) async {
        final note = (await convert(dialect, path, text))!;
        return (
          relPath: note.relPath,
          typst: note.typst,
          title: note.title,
          kind: note.kind,
          date: note.date,
          aliases: note.aliases,
          referencedAssets: note.referencedAssets,
          wikilinkTargets: ['Trip/Plan', 'Journey', 'kept', 'One', 'one', 'Go'],
          diagnostics: note.diagnostics,
        );
      },
    );
    // A page link looks at letter case, so `one` finds no page.
    expect(
      report.details.where((line) => line.startsWith('Link with no page')),
      ['Link with no page: one', 'Link with no page: Go'],
    );
  });
}
