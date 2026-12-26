import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/models.dart';

import '../support/heal_test_support.dart';

void main() {
  test('every detector has a tier and a level (HEAL.1)', () {
    expect(detectorTier.keys.toSet(), healDetectors.keys.toSet());
    expect(detectorLevel.keys.toSet(), healDetectors.keys.toSet());
  });

  test('every detector is covered by a fixture test (HEAL.3)', () {
    final tests = Directory('test/heal')
        .listSync()
        .whereType<File>()
        .where(
          (f) =>
              f.path.endsWith('_test.dart') &&
              !f.path.endsWith('heal_levels_test.dart'),
        )
        .map((f) => f.readAsStringSync())
        .join('\n');
    final missing = [
      for (final name in healDetectors.keys)
        if (!tests.contains("'$name'")) name,
    ];
    expect(missing, isEmpty, reason: 'add a fixture test before the detector');
  });

  test('a level filter runs only the cheaper detectors', () async {
    final notes = [
      healNote('a', 'notes/A.typ', 'A'),
      healNote('lighting', 'notes/Lighting.typ', 'Lighting'),
    ];
    final files = {
      'notes/A.typ':
          '#tylog.ref-note("")[Empty] #tylog.ref-note("LIGHTING")[L]\n',
      'notes/Lighting.typ': '= Lighting\n',
    };
    final index = VaultIndex(
      notesByPath: {for (final note in notes) note.path: note},
      backlinksByTarget: const {},
      problems: [
        for (final target in ['', 'LIGHTING'])
          PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/A.typ',
            message: 'unresolved link: $target',
          ),
      ],
    );
    Future<Set<String>> detectors(Set<HealLevel>? levels) async => {
      for (final r in await detectHeal(
        index,
        (path) async => files[path]!,
        HealLedger(const []),
        now: DateTime.utc(2026, 12, 15),
        levels: levels,
      ))
        r.detector,
    };
    expect(await detectors(null), containsAll(['empty-target', 'case-only']));
    expect(await detectors({HealLevel.source}), {'empty-target'});
    expect(await detectors({HealLevel.compile}), isEmpty);
  });
}
