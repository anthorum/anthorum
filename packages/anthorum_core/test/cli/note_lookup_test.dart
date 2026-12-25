import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/typst_run.dart';
import 'package:test/test.dart';

void main() {
  late Directory vault;

  Future<File> note(String name, String id, String body) async {
    final file = File('${vault.path}/notes/$name.typ');
    await file.parent.create(recursive: true);
    return file.writeAsString(
      '#show: tylog.note.with(id: "$id", title: "$name")\n$body\n',
    );
  }

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_lookup_');
    addTearDown(() => vault.delete(recursive: true));
  });

  test('finds notes after each kind of change', () async {
    await note('a', 'one', 'x');
    final lookup = NoteLookup(vault);
    expect((await lookup.single('one')).path, 'notes/a.typ');
    // Same length: only the date tells.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await note('a', 'two', 'x');
    expect((await lookup.single('two')).source, contains('"two"'));
    await expectLater(lookup.single('one'), throwsFormatException);
    await note('b', 'two', 'y');
    await expectLater(
      lookup.single('two'),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('ambiguous'),
        ),
      ),
    );
    await File('${vault.path}/notes/a.typ').delete();
    expect((await lookup.single('two')).path, 'notes/b.typ');
  });

  test('the kept index equals a new scan', () async {
    String json(VaultIndex index) => jsonEncode([
      for (final n in index.notes) [n.id, n.path, n.title, n.outgoingLinks],
      for (final t in index.tasks) [t.id, t.text, t.status, t.notePath],
      index.backlinksByTarget,
    ]);
    Future<String> fresh() async => json(
      await scanVaultStorage(ReadOnlyVaultStorage(LocalVaultStorage(vault))),
    );
    await note('a', 'one', '#tylog.task(id: "t", text: "Aa")');
    await note('b', 'two', '#tylog.ref-note("one")[one]');
    final lookup = NoteLookup(vault);
    expect(json(await lookup.index()), await fresh());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await note('a', 'one', '#tylog.task(id: "t", text: "Bb")');
    expect(json(await lookup.index()), allOf(contains('Bb'), await fresh()));
    await File('${vault.path}/notes/b.typ').delete();
    expect(json(await lookup.index()), await fresh());
  });

  test('a page that never ends is stopped', () async {
    final result = await runTypst(
      ['30'],
      executable: 'sleep',
      timeout: const Duration(milliseconds: 200),
    );
    expect(result.exitCode, -1);
    expect(result.stderr, contains('stopped after'));
  }, testOn: '!windows');
}
