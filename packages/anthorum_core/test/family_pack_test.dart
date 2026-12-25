import 'dart:convert';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('family ontology restates the person fields', () {
    final ontology = Ontology([kCoreOntology, kFamilyOntology]);

    expect(ontology.fieldsFor('person'), [
      'email',
      'link',
      'parents',
      'adoptive_parents',
      'spouse',
      'partners',
      'born',
      'died',
      'names',
      'sex',
    ]);
  });

  for (final field in ['parents', 'adoptive_parents', 'partners']) {
    test('$field is a many-valued person relation', () {
      final slot = Ontology([
        kCoreOntology,
        kFamilyOntology,
      ]).slotFor('person', field);

      expect(slot?['type'], 'entity');
      expect(slot?['range'], 'person');
      expect(slot?['max'], isNull);
    });
  }

  test('spouse is a single-valued person relation', () {
    expect(
      Ontology([
        kCoreOntology,
        kFamilyOntology,
      ]).slotFor('person', 'spouse')?['max'],
      1,
    );
  });

  test('born is a date slot', () {
    expect(
      Ontology([
        kCoreOntology,
        kFamilyOntology,
      ]).slotFor('person', 'born')?['type'],
      'date',
    );
  });

  test('parents is limited to the person domain', () {
    expect(
      Ontology([
        kCoreOntology,
        kFamilyOntology,
      ]).slotFor('organization', 'parents'),
      isNull,
    );
  });

  test('family pack JSON decodes to the ontology document', () {
    final decoded = jsonDecode(familyPackJson());

    expect(decoded, kFamilyOntology);
    expect((decoded as Map)['id'], 'family');
  });

  test('family pack survives JSON decoding in the ontology merge', () {
    final ontology = Ontology([kCoreOntology, jsonDecode(familyPackJson())]);

    expect(ontology.fieldsFor('person'), [
      'email',
      'link',
      'parents',
      'adoptive_parents',
      'spouse',
      'partners',
      'born',
      'died',
      'names',
      'sex',
    ]);
  });

  test('the first pack is recognised only when untouched', () {
    expect(
      isFamilyPackV1(
        const JsonEncoder.withIndent('  ').convert(kFamilyOntologyV1),
      ),
      isTrue,
    );
    expect(isFamilyPackV1(familyPackJson()), isFalse);
    expect(isFamilyPackV1('{"mine": true}'), isFalse);
    expect(isFamilyPackV1('not json'), isFalse);
  });
}
