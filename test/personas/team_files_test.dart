// Team roles (test/personas/team/*.yaml) are data for the night runner
// (tool/persona_audit/night.py --team): this keeps them loadable and complete.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import 'persona.dart';

void main() {
  final files =
      Directory('test/personas/team')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.yaml'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final roles = [
    for (final f in files) (f.path, loadYaml(f.readAsStringSync()) as YamlMap),
  ];
  final personaIds = Persona.loadAll().map((p) => p.id).toSet();

  test('the roles the owner chose are there (13 + explorer + 3 later)', () {
    expect(roles.map((r) => r.$2['id']).toSet(), {
      'beta_first_day', 'beta_month', 'beta_power', //
      'qa_flows', 'qa_data', 'qa_reach', //
      'design_system', 'design_interaction', 'design_words', //
      'performance', 'privacy', 'product_owner', 'chaos_monkey', //
      'explorer',
      // owner 2026-12-16/17: two devices, the desktop app, a supervisor
      'sync_tester', 'desktop_tester', 'supervisor',
    });
  });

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
      ], contains(r['run']));
      expect([null, 'desktop'], contains(r['platform']), reason: file);
      final checks = r['checks'] as YamlList;
      expect(checks, isNotEmpty, reason: file);
      for (final c in checks) {
        expect(checkIds.add(c['id'] as String), isTrue, reason: '${c['id']}');
        expect(c['check'], isA<String>());
      }
      if (r['run'] == 'lens') {
        final personas = r['personas'] as YamlList;
        // a desktop role reviews the desktop explorer's screens, not a persona's
        if (r['platform'] != 'desktop') {
          expect(personas, isNotEmpty, reason: file);
        }
        for (final p in personas) {
          expect(personaIds, contains(p), reason: '$file names $p');
        }
      }
    }
  });
}
