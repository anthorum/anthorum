import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('formats declared fields and entity cardinality', () {
    final ontology = Ontology([
      {
        'schema': 1,
        'id': 't',
        'classes': {
          'thing': {},
          'lab': {
            'is_a': 'thing',
            'fields': ['capacity', 'location', 'members', 'note'],
          },
        },
        'slots': {
          'capacity': {'type': 'number'},
          'location': {'type': 'entity', 'range': 'place', 'max': 1},
          'members': {'type': 'entity', 'range': 'person'},
        },
      },
    ]);

    expect(erRowsFor(ontology, 'lab'), [
      'capacity: number',
      'location: place',
      'members: person[]',
      'note: string',
    ]);
  });

  test('unknown kind has no rows', () {
    expect(erRowsFor(Ontology([]), 'unknown'), isEmpty);
  });

  test('inherited fields come before declared fields', () {
    final ontology = Ontology([
      {
        'schema': 1,
        'id': 't',
        'classes': {
          'thing': {},
          'lab': {
            'is_a': 'thing',
            'fields': ['capacity', 'location', 'members', 'note'],
          },
          'room': {
            'is_a': 'lab',
            'fields': ['floor'],
          },
        },
        'slots': {
          'capacity': {'type': 'number'},
          'location': {'type': 'entity', 'range': 'place', 'max': 1},
          'members': {'type': 'entity', 'range': 'person'},
          'floor': {'type': 'number'},
        },
      },
    ]);

    expect(erRowsFor(ontology, 'room'), [
      'capacity: number',
      'location: place',
      'members: person[]',
      'note: string',
      'floor: number',
    ]);
  });

  test('entity slot without a range uses entity as its type', () {
    final ontology = Ontology([
      {
        'classes': {
          'kind': {
            'fields': ['x'],
          },
        },
        'slots': {
          'x': {'type': 'entity'},
        },
      },
    ]);

    expect(erRowsFor(ontology, 'kind'), ['x: entity']);
  });
}
