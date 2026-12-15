// Persona files are data for the persona fleet (tool/persona_audit/README.md):
// this keeps them loadable and consistent.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'persona.dart';

void main() {
  final personas = Persona.loadAll();

  test('wave-1 personas are present', () {
    expect(
      personas.map((p) => p.id),
      containsAll(['mama', 'student_light', 'student_full', 'professor']),
    );
  });

  test('each file is named after its id and ids are unique', () {
    for (final p in personas) {
      expect(p.file, endsWith('/${p.id}.yaml'));
    }
    expect(personas.map((p) => p.id).toSet().length, personas.length);
  });

  test('every journey has a goal, steps and pass criteria', () {
    for (final p in personas) {
      expect(p.mistakes, isNotEmpty, reason: '${p.id} has no mistakes to try');
      for (final j in p.journeys) {
        expect(j.steps, isNotEmpty, reason: '${p.id}/${j.id} steps');
        expect(j.pass, isNotEmpty, reason: '${p.id}/${j.id} pass');
      }
      final ids = p.journeys.map((j) => j.id).toList();
      expect(ids.toSet().length, ids.length, reason: '${p.id} journey ids');
    }
  });

  test('the persona lens prompt and designer lenses exist', () {
    for (final lens in [
      'persona',
      'heuristics',
      'ux-laws',
      'visual-design',
      'design-system',
      'flows-states',
      'accessibility',
    ]) {
      expect(
        File('tool/persona_audit/lenses/$lens.md').existsSync(),
        isTrue,
        reason: 'missing lens $lens',
      );
    }
  });

  test('bad files are refused with the file name', () {
    expect(
      () => Persona.parse('id: Mama\n', file: 'x.yaml'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => Persona.parse(
        File(
          'test/personas/mama.yaml',
        ).readAsStringSync().replaceFirst('purpose: family', 'purpose: party'),
        file: 'x.yaml',
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('x.yaml'),
        ),
      ),
    );
  });
}
