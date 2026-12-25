// Each test starts `dart run bin/anthorum.dart` up to four times, and each
// start compiles the CLI first (about 8-10 s on a CI runner): three of them in
// one test passed the default 30 s and failed PRs 215 and 230 (2026-12-17).
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

const _spec =
    '{"id":"demo-class","name":"Demo class","unit":"notes",'
    '"lang":"en","source_markers":["vault-A"]}';

Future<ProcessResult> _cli(List<String> args) => Process.run(
  Platform.resolvedExecutable,
  ['run', 'bin/anthorum.dart', ...args],
);

Future<Map<String, int>> _listing(Directory root) async => {
  for (final entity in root.listSync(recursive: true).whereType<File>())
    entity.path.substring(root.path.length + 1): await entity.length(),
};

Future<({Directory vault, File spec, File output})> _fixture() async {
  final vault = await Directory.systemTemp.createTemp('pack-build-cli-vault-');
  addTearDown(() => vault.delete(recursive: true));
  final init = await _cli(['init', vault.path]);
  expect(init.exitCode, 0, reason: '${init.stdout}\n${init.stderr}');

  await File('${vault.path}/notes/a1.typ').writeAsString('''
#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "a1", title: "First", kind: "note",
  properties: (import_source_path: "vault-A/a1.md",))
= First
#tylog.attachment("assets/obsidian/vault-A/handout.pdf")
''');
  await File('${vault.path}/notes/a2.typ').writeAsString('''
#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "a2", title: "Second", kind: "note",
  properties: (import_source_path: "vault-A/a2.md",))
= Second
A second imported note.
''');
  final attachment = File(
    '${vault.path}/assets/obsidian/vault-A/handout.pdf',
  );
  await attachment.parent.create(recursive: true);
  await attachment.writeAsBytes([1, 2, 3]);

  final indexed = await _cli(['index', vault.path]);
  expect(indexed.exitCode, 0, reason: '${indexed.stdout}\n${indexed.stderr}');
  // A directory uri ends in '/', so take the last non-empty segment: the
  // files must be named per vault, not shared by every test.
  final name = vault.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
  final spec = File('${vault.parent.path}/$name.json')
    ..writeAsStringSync(_spec);
  final output = File('${vault.parent.path}/$name.anthorumpack');
  addTearDown(() async {
    if (await output.exists()) await output.delete();
  });
  addTearDown(() async {
    if (await spec.exists()) await spec.delete();
  });
  return (
    vault: vault,
    spec: spec,
    output: output,
  );
}

Future<ProcessResult> _build(
  Directory vault,
  File spec,
  File output, {
  bool dryRun = false,
}) => _cli([
  'pack-build',
  '--vault',
  vault.path,
  '--spec',
  spec.path,
  '--out',
  output.path,
  if (dryRun) '--dry-run',
]);

void main() {
  test(
    'pack-build creates a validated pack without changing the vault',
    () async {
      final fixture = await _fixture();
      final before = await _listing(fixture.vault);

      final built = await _build(fixture.vault, fixture.spec, fixture.output);

      expect(built.exitCode, 0, reason: '${built.stdout}\n${built.stderr}');
      expect(
        built.stdout,
        contains('demo-class 1.0.0: 2 notes, 1 assets, 0 external links'),
      );
      expect(await fixture.output.exists(), isTrue);
      final validated = await _cli(['pack-validate', fixture.output.path]);
      expect(
        validated.exitCode,
        0,
        reason: '${validated.stdout}\n${validated.stderr}',
      );
      expect(
        validated.stdout,
        contains('demo-class 1.0.0: 3 files, 0 problems'),
      );
      expect(await _listing(fixture.vault), before);
    },
  );

  test(
    'pack-build dry-run prints counts, note paths, and external links only',
    () async {
      final fixture = await _fixture();
      final before = await _listing(fixture.vault);

      final result = await _build(
        fixture.vault,
        fixture.spec,
        fixture.output,
        dryRun: true,
      );

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(
        result.stdout,
        contains('demo-class 1.0.0: 2 notes, 1 assets, 0 external links'),
      );
      expect(result.stdout, contains('notes/a1.typ'));
      expect(result.stdout, contains('notes/a2.typ'));
      expect(result.stdout.toLowerCase(), contains('external links'));
      expect(await fixture.output.exists(), isFalse);
      expect(await _listing(fixture.vault), before);
    },
  );

  test(
    'pack-build treats missing, unreadable, and incomplete specs as usage errors',
    () async {
      final fixture = await _fixture();
      final before = await _listing(fixture.vault);
      final missingSpec = await _cli([
        'pack-build',
        '--vault',
        fixture.vault.path,
        '--out',
        fixture.output.path,
      ]);
      expect(missingSpec.exitCode, 64);
      expect(await fixture.output.exists(), isFalse);

      final unreadable = Directory('${fixture.spec.path}.unreadable')
        ..createSync();
      addTearDown(() => unreadable.delete(recursive: true));
      final unreadableResult = await _build(
        fixture.vault,
        File(unreadable.path),
        fixture.output,
      );
      expect(unreadableResult.exitCode, 64);
      expect(await fixture.output.exists(), isFalse);

      final incomplete = File('${fixture.spec.path}.incomplete')
        ..writeAsStringSync(
          jsonEncode({
            'id': 'demo-class',
            'name': 'Demo class',
            'unit': 'notes',
            'lang': 'en',
          }),
        );
      addTearDown(() async {
        if (await incomplete.exists()) await incomplete.delete();
      });
      final incompleteResult = await _build(
        fixture.vault,
        incomplete,
        fixture.output,
      );
      expect(incompleteResult.exitCode, 64);
      expect(await fixture.output.exists(), isFalse);
      expect(await _listing(fixture.vault), before);
    },
  );
}
