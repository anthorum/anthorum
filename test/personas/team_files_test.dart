// Team roles (test/personas/team/ and the shared packages/button_walk/roles/) are
// data for the night runner (tool/persona_audit/night.py --team): this keeps them
// loadable and complete.
import 'dart:convert';
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import '../support/newcomer_phone.dart';
import 'persona.dart';

void main() {
  final files = [
    for (final folder in ['packages/button_walk/roles', 'test/personas/team'])
      ...Directory(
        folder,
      ).listSync().whereType<File>().where((f) => f.path.endsWith('.yaml')),
  ]..sort((a, b) => a.path.compareTo(b.path));
  final roles = [
    for (final f in files) (f.path, loadYaml(f.readAsStringSync()) as YamlMap),
  ];
  final personaIds = Persona.loadAll().map((p) => p.id).toSet();

  test(
    'the roles the owner chose are there (13 + explorer + sync tester + supervisor + feature tester + picky designer + newcomer)',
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
        // owner 2026-12-27: one goal, only the screen
        'newcomer',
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
        'newcomer',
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

  test('the newcomer gets no word of the app as a hint', () {
    const shared = 'packages/button_walk/roles/newcomer.yaml';
    final role = readNewcomer(
      File('test/newcomer/jobs.yaml'),
      shared: File(shared),
      app: 'Anthorum',
    );
    // The text as it was when the kinds and the jobs were one file. A wanted
    // change of a wording changes this too.
    final text = jsonEncode([
      for (final t in role.types) [t.id, t.who, t.steps, t.sees],
      for (final j in role.jobs) [j.id, j.goal],
    ]);
    expect(
      '${sha256.convert(utf8.encode(text))}',
      'bc668595a686ab26c4d28bbfd7be39067eb7d917479f8d773a4fa2deff4aa3cb',
    );
    final hints = RegExp(
      r'\b(vault|library|journal|extension|sync|pair|import|attach|note|page|'
      r'space|search tab|more tab|settings? (page|menu)|share)s?\b',
      caseSensitive: false,
    );
    expect(role.jobs.map((j) => j.id).toSet(), hasLength(role.jobs.length));
    final yaml = loadYaml(File(shared).readAsStringSync()) as YamlMap;
    final knowing = {
      for (final type in yaml['types'] as YamlList)
        if (type['knows'] == true) type['id'] as String,
    };
    // One kind may know such apps' words: it measures what they cost.
    expect(knowing, {'versed'});
    expect(role.types.length, greaterThanOrEqualTo(10));
    expect(role.types.map((t) => t.id).toSet(), hasLength(role.types.length));
    for (final type in yaml['types'] as YamlList) {
      expect(type['from'], isA<String>(), reason: '${type['id']}');
    }
    for (final text in [
      for (final type in role.types)
        if (!knowing.contains(type.id)) type.who,
      for (final job in role.jobs) job.goal,
    ]) {
      expect(hints.stringMatch(text), isNull, reason: text);
    }
  });

  test('the made-up phone offers an app as its manifest says', () {
    const manifest = '''
      <intent-filter><action android:name="android.intent.action.SEND"/>
        <data android:mimeType="application/*"/></intent-filter>
      <intent-filter><action android:name="android.intent.action.VIEW"/>
        <data android:mimeType="application/octet-stream"/></intent-filter>''';
    expect(manifestTakes(manifest, 'SEND', 'application/pdf'), isTrue);
    expect(manifestTakes(manifest, 'VIEW', 'application/pdf'), isFalse);
    expect(manifestTakes(manifest, 'SEND', 'image/png'), isFalse);
    expect(manifestTakes(manifest, 'VIEW', 'application/octet-stream'), isTrue);
  });
}
