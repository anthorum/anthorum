// Team roles (test/personas/team/ and the shared packages/button_walk/roles/) are
// data for the night runner (tool/persona_audit/night.py --team): this keeps them
// loadable and complete.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import 'persona.dart';

void main() {
  final files = [
    for (final folder in ['packages/button_walk/roles', 'test/personas/team'])
      ...Directory(folder)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.yaml')),
  ]..sort((a, b) => a.path.compareTo(b.path));
  final roles = [
    for (final f in files) (f.path, loadYaml(f.readAsStringSync()) as YamlMap),
  ];
  final personaIds = Persona.loadAll().map((p) => p.id).toSet();

  test(
    'the roles the owner chose are there (13 + explorer + sync tester + supervisor + feature tester + picky designer)',
    () {
      expect(roles.map((r) => r.$2['id']).toSet(), {
        'beta_first_day', 'beta_month', 'beta_power', //
        'qa_flows', 'qa_data', 'qa_reach', //
        'design_system', 'design_interaction', 'design_words', //
        'performance', 'privacy', 'product_owner', 'chaos_monkey', //
        'explorer',
        // owner 2026-12-16/17: two devices, the desktop app, a supervisor
        'sync_tester', 'supervisor',
        // owner 2026-12-17: expected flows first, then the app
        'feature_tester',
        // owner 2026-12-22: asks why a design is like this at all
        'design_picky',
      });
    },
  );

  test('every role is complete and runnable', () {
    final checkIds = <String>{};
    for (final (file, r) in roles) {
      expect(file, endsWith('/${r['id']}.yaml'));
      expect(r['title'], isA<String>(), reason: file);
      expect(r['who'], isA<String>(), reason: file);
      expect(['beta', 'qa', 'design', 'extra'], contains(r['group']));
      expect([
        'lens',
        'monkey',
        'coldstart',
        'triage',
        'explore',
        'sync',
        'features',
      ], contains(r['run']));
      final runsOn = (r['runs_on'] as YamlList).cast<String>();
      expect(runsOn, isNotEmpty, reason: file);
      for (final p in runsOn) {
        expect(['phone', 'desktop'], contains(p), reason: file);
      }
      final checks = r['checks'] as YamlList;
      expect(checks, isNotEmpty, reason: file);
      for (final c in checks) {
        expect(checkIds.add(c['id'] as String), isTrue, reason: '${c['id']}');
        expect(c['check'], isA<String>());
        // a size-dependent check runs on one platform only
        expect(
          [null, 'phone', 'desktop'],
          contains(c['only']),
          reason: '${c['id']}',
        );
      }
      if (r['run'] == 'lens') {
        final personas = r['personas'] as YamlList;
        expect(personas, isNotEmpty, reason: file);
        for (final p in personas) {
          expect(personaIds, contains(p), reason: '$file names $p');
        }
      }
    }
  });

  test(
    'the role table in tool/persona_audit/README.md matches the role files',
    () {
      // one list for phone and desktop (owner, 2026-12-17): kept in sync here
      final readme = File('tool/persona_audit/README.md')
          .readAsStringSync()
          .split('## Roles: one list for phone and desktop')[1]
          .split('\n## ')
          .first;
      final rows = {
        for (final m in RegExp(
          r'^\| `(\w+)` \| ([a-z, ]+) \|',
          multiLine: true,
        ).allMatches(readme))
          m.group(1)!: m.group(2)!.trim(),
      };
      expect(rows.keys.toSet(), roles.map((r) => r.$2['id'] as String).toSet());
      for (final (file, r) in roles) {
        expect(
          rows[r['id']],
          (r['runs_on'] as YamlList).join(', '),
          reason: '$file runs_on vs README',
        );
      }
    },
  );
}
