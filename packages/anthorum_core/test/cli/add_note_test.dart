import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/add_note.dart';
import 'package:test/test.dart';

import 'cli_runner.dart';

void main() {
  late CliRunner anthorum;
  late Directory vault, outside;

  setUpAll(() async => anthorum = await CliRunner.build());
  tearDownAll(() => anthorum.dispose());

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_add_note_');
    outside = await Directory.systemTemp.createTemp('anthorum_file_');
    addTearDown(() => vault.delete(recursive: true));
    addTearDown(() => outside.delete(recursive: true));
    final made = await anthorum(['init', vault.path]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
  });

  Future<File> file(String name, String text) =>
      File('${outside.path}/$name').writeAsString(text);

  Future<void> compiles(String path) async {
    final result = await Process.run('typst', [
      'compile',
      '--root',
      vault.path,
      '${vault.path}/$path',
      '${outside.path}/out.pdf',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  test('a page from a Markdown file, linked from its day', () async {
    final plan = await file('Garden plan.md', '# Beds\n\n- **two** beds # 1\n');
    final added = await anthorum([
      'add-note',
      vault.path,
      plan.path,
      '--id',
      'garden-plan',
    ]);
    expect(added.exitCode, 0, reason: '${added.stderr}');
    expect(added.stdout, 'notes/Garden plan.typ\ngarden-plan\n');
    final source = await File(
      '${vault.path}/notes/Garden plan.typ',
    ).readAsString();
    final note = scanNote('notes/Garden plan.typ', source);
    expect((note.id, note.title), ('garden-plan', 'Garden plan'));
    expect(source, contains('== Beds'));
    await compiles('notes/Garden plan.typ');

    const day = 'daily/2026/11/2026-11-05.typ';
    await Directory('${vault.path}/daily/2026/11').create(recursive: true);
    await File('${vault.path}/$day').writeAsString(emptyDailyTemplate(day)!);
    Future<ProcessResult> append(String id) => anthorum([
      'call',
      vault.path,
      'daily_append',
      jsonEncode({'date': '2026-11-05', 'text': 'Read #1:', 'link': id}),
    ]);
    final linked = await append('garden-plan');
    expect(linked.exitCode, 0, reason: '${linked.stderr}');
    final daily = await File('${vault.path}/$day').readAsString();
    expect(
      daily,
      matches(
        r'#text\("Read #1:"\) #(tylog|anthorum)\.ref-note\("garden-plan"\)\[Garden plan\]',
      ),
    );
    expect(scanNote(day, daily).outgoingLinks, contains('garden-plan'));
    await compiles(day);

    final unknown = await append('no-such-page');
    expect(unknown.exitCode, 1);
    expect(unknown.stderr, contains('Note not found'));
    expect(await File('${vault.path}/$day').readAsString(), daily);
  });

  test('a Typst file keeps its header, its text and its id', () async {
    const text =
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "soup", title: "Soup", tags: ("food",))\n\n'
        '= Steps\n';
    final first = await addNote(vault, await file('a.typ', text));
    expect(first, (path: 'notes/Soup.typ', id: 'soup'));
    expect(await File('${vault.path}/${first.path}').readAsString(), text);

    // The id is taken now; another one makes a second page.
    await expectLater(
      addNote(vault, File('${outside.path}/a.typ')),
      throwsFormatException,
    );
    final second = await addNote(
      vault,
      File('${outside.path}/a.typ'),
      id: 'soup-2',
    );
    expect(second, (path: 'notes/Soup 2.typ', id: 'soup-2'));
    final note = scanNote(
      second.path,
      await File('${vault.path}/${second.path}').readAsString(),
    );
    expect((note.id, note.title), ('soup-2', 'Soup'));
    expect(note.tags, ['food']);
  });

  test('a plain Typst file gets a header', () async {
    final note = await addNote(
      vault,
      await file('b.typ', '= Steps\n#strong[Boil]\n'),
      title: 'Tea',
      now: DateTime(2026, 11, 5, 9, 30),
    );
    expect(note, (path: 'notes/Tea.typ', id: '20261105-093000-tea'));
    expect(
      await File('${vault.path}/${note.path}').readAsString(),
      endsWith('= Steps\n#strong[Boil]\n'),
    );
    await compiles(note.path);
  });

  test('another kind of file is refused', () async {
    await expectLater(
      addNote(vault, await file('c.txt', 'x')),
      throwsFormatException,
    );
  });
}
