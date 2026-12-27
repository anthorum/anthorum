import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/cli.dart';

void main() {
  test('CLI init, index, doctor, and export work without Flutter', () async {
    final typst = await Process.run('typst', ['--version']);
    if (typst.exitCode != 0) {
      markTestSkipped('Typst is not installed');
      return;
    }
    final repository = Directory.current.parent.parent.absolute;
    final root = await Directory.systemTemp.createTemp('anthorum_cli_');
    addTearDown(() => root.delete(recursive: true));
    final environment = {
      ...Platform.environment,
      'ANTHORUM_REPOSITORY_ROOT': repository.path,
    };

    final init = await _cli(['init', root.path], environment);
    expect(init.exitCode, 0, reason: init.stderr.toString());
    // The desktop client uploads whatever it finds in ~/Nextcloud, and the
    // search index carries note text. The app wrote this file; the CLI - the
    // context most likely to be pointed at a vault inside a synced folder -
    // did not.
    expect(
      await File('${root.path}/.sync-exclude.lst').readAsString(),
      allOf(contains('_index'), contains('.anthorum')),
    );
    const notePath = 'notes/CLI.typ';
    await File('${root.path}/$notePath').writeAsString(
      '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "cli", title: "CLI", kind: "note")
= CLI

#tylog.task(id: "cli-task", text: "Run the CLI", status: "done")
''',
    );

    final index = await _cli(['index', root.path, '--force'], environment);
    expect(index.exitCode, 0, reason: index.stderr.toString());
    expect(
      await File('${root.path}/${AnthorumVaultPaths.index}').exists(),
      isTrue,
    );
    expect(
      await File('${root.path}/${AnthorumVaultPaths.searchIndex}').exists(),
      isTrue,
    );
    final indexed = decodeVaultIndexBytes(
      await File('${root.path}/${AnthorumVaultPaths.index}').readAsBytes(),
    );
    expect(indexed.notes.map((note) => note.path), contains(notePath));

    // The desktop is where the expensive Typst inspection is cheap, so the CLI
    // must publish a donor: without one every phone recompiles the same notes
    // for itself (measured: 14.2 min on a P30 for notes the Mac had already
    // inspected). Same format the app publishes, so peers can read it.
    final donors = Directory('${root.path}/${AnthorumVaultPaths.indexDonors}')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    expect(donors, hasLength(1), reason: 'CLI must publish exactly one donor');
    final donor = (jsonDecode(donors.single.readAsStringSync()) as Map)
        .cast<String, Object?>();
    expect(donor['schema'], indexDonorSchema);
    expect(donor['indexVersion'], kVaultIndexVersion);
    expect(
      (donor['notes'] as List).map((n) => (n as Map)['path']),
      contains(notePath),
    );
    // Stable per machine: a second run republishes rather than accumulating a
    // new donor file per invocation.
    final again = await _cli(['index', root.path], environment);
    expect(again.exitCode, 0, reason: again.stderr.toString());
    expect(
      Directory('${root.path}/${AnthorumVaultPaths.indexDonors}')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .length,
      1,
    );

    final doctor = await _cli(['doctor', root.path], environment);
    expect(doctor.exitCode, 0, reason: doctor.stdout.toString());

    final pdf = File('${root.path}/outputs/CLI.pdf');
    final export = await _cli([
      'export',
      '${root.path}/$notePath',
      pdf.path,
    ], environment);
    expect(export.exitCode, 0, reason: export.stderr.toString());
    expect(await pdf.length(), greaterThan(100));
    // Each step is a separate `dart run`, which compiles the CLI (about 6 s
    // on a runner since the age crypto packages); five of them passed the
    // default 30 s.
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('CLI export draws Mermaid fences instead of printing code', () async {
    final typst = await Process.run('typst', ['--version']);
    if (typst.exitCode != 0) {
      markTestSkipped('Typst is not installed');
      return;
    }
    final repository = Directory.current.parent.parent.absolute;
    final root = await Directory.systemTemp.createTemp('anthorum_cli_mermaid_');
    addTearDown(() => root.delete(recursive: true));
    final environment = {
      ...Platform.environment,
      'ANTHORUM_REPOSITORY_ROOT': repository.path,
    };
    final note = File('${root.path}/flow.typ');
    await note.writeAsString(
      '= Flow\n\n```mermaid\nflowchart TD\n  A([Start]) --> B{Ok?}\n  B -->|Yes| C[Done]\n  B -->|No| A\n```\n',
    );
    final pdf = File('${root.path}/flow.pdf');
    final export = await _cli(['export', note.path, pdf.path], environment);
    expect(export.exitCode, 0, reason: export.stderr.toString());
    expect(await pdf.length(), greaterThan(100));
    // The transformed copy is gone again; the note is untouched.
    expect(
      root
          .listSync()
          .map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last)
          .toSet(),
      {'flow.typ', 'flow.pdf'},
    );
    expect(await note.readAsString(), contains('```mermaid'));
  });

  test('CLI inspector reports missing Typst clearly', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_no_typst_');
    addTearDown(() => root.delete(recursive: true));
    await File('${root.path}/note.typ').writeAsString('= Note');

    await expectLater(
      CliTypstInspector(
        root,
        executable: '__missing_typst__',
      ).inspect(const TypstDocumentInput(path: 'note.typ', source: '= Note')),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('Typst executable not found'),
        ),
      ),
    );
  });
  test(
    'CLI loans prints usage sorted by hours and leaves the vault alone',
    () async {
      final typst = await Process.run('typst', ['--version']);
      if (typst.exitCode != 0) {
        markTestSkipped('Typst is not installed');
        return;
      }
      final repository = Directory.current.parent.parent.absolute;
      final root = await Directory.systemTemp.createTemp('anthorum_cli_loans_');
      addTearDown(() => root.delete(recursive: true));
      final environment = {
        ...Platform.environment,
        'ANTHORUM_REPOSITORY_ROOT': repository.path,
      };
      expect((await _cli(['init', root.path], environment)).exitCode, 0);
      await File('${root.path}/notes/quest.typ').writeAsString(
        '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "TL-1", title: "Quest 3 [1]", kind: "equipment")
= Quest
''',
      );
      await File('${root.path}/notes/day.typ').writeAsString(
        '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "day", title: "Day", kind: "note")
#tylog.task(
  id: "loan-a",
  text: "Student took Quest",
  status: "done",
  properties: ("loan": true, "purpose": "lab", "equipment": ("TL-1",), "clocked": (("2026-11-10T09:00:00.000Z", "2026-11-10T11:00:00.000Z"),),),
)
''',
      );
      Future<List<String>> files() async => [
        for (final f in root.listSync(recursive: true).whereType<File>())
          '${f.path}:${f.lengthSync()}',
      ]..sort();
      final before = await files();
      final csv = File(
        '${root.parent.path}/anthorum_loans_${root.path.hashCode}.csv',
      );
      addTearDown(() async {
        if (await csv.exists()) await csv.delete();
      });
      final result = await _cli([
        'loans',
        root.path,
        '--csv',
        csv.path,
      ], environment);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final lines = result.stdout.toString().trim().split('\n');
      expect(lines.first, startsWith('Equipment\tLoans'));
      expect(lines[1], 'Quest 3 [1]\t1\t2.0\t2026-11-10\tlab: 2.0 h');
      expect(await csv.readAsString(), contains('"Quest 3 [1]","1","2.0"'));
      expect(await files(), before);
    },
  );
  test(
    'CLI loans writes JSONL outside the vault and refuses inside paths',
    () async {
      final typst = await Process.run('typst', ['--version']);
      if (typst.exitCode != 0) {
        markTestSkipped('Typst is not installed');
        return;
      }
      final repository = Directory.current.parent.parent.absolute;
      final root = await Directory.systemTemp.createTemp('anthorum_cli_jsonl_');
      addTearDown(() => root.delete(recursive: true));
      final environment = {
        ...Platform.environment,
        'ANTHORUM_REPOSITORY_ROOT': repository.path,
      };
      expect((await _cli(['init', root.path], environment)).exitCode, 0);
      await File('${root.path}/notes/day.typ').writeAsString(
        '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "day", title: "Day", kind: "note")
#tylog.task(
  id: "loan-1",
  text: "Borrow camera",
  status: "doing",
  assignees: ("Ada",),
  due: "2026-11-20",
  properties: ("loan": true, "equipment": ("CAM-1",), "borrower": "Ada", "purpose": "field",),
)
''',
      );
      final jsonl = File(
        '${root.parent.path}/anthorum_${root.path.hashCode}.jsonl',
      );
      addTearDown(() async {
        if (await jsonl.exists()) await jsonl.delete();
      });
      final result = await _cli([
        'loans',
        root.path,
        '--from',
        '2026-11-01',
        '--jsonl',
        jsonl.path,
      ], environment);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(
        await jsonl.readAsString(),
        '{"id":"loan-1","path":"notes/day.typ","status":"doing","equipment":["CAM-1"],"borrower":"Ada","student_number":null,"assignees":["Ada"],"purpose":"field","due":"2026-11-20","start":null,"end":null,"open":true,"channel":"llm"}\n',
      );

      final refused = await _cli([
        'loans',
        root.path,
        '--jsonl',
        '${root.path}/inside.jsonl',
      ], environment);
      expect(refused.exitCode, 64);
      expect(
        refused.stderr,
        contains('--jsonl output must be outside the vault'),
      );
      expect(await File('${root.path}/inside.jsonl').exists(), isFalse);
    },
  );
}

Future<ProcessResult> _cli(
  List<String> arguments,
  Map<String, String> environment,
) => Process.run(
  Platform.resolvedExecutable,
  [cliFile, ...arguments],
  workingDirectory: Directory.current.path,
  environment: environment,
);
