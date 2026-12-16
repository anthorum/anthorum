import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum_core/table.dart';

void main() {
  const doc = {
    'schema': 1,
    'id': 'user',
    'classes': {
      'person': {
        'fields': ['email', 'organization'],
      },
    },
    'slots': {
      'organization': {
        'type': 'entity',
        'label': 'Organization',
        'range': 'organization',
        'domain': ['person'],
      },
    },
  };

  void resetNotifiers() {
    kindRegistry.value = const {};
    ontologyDomains.value = const [];
  }

  setUp(resetNotifiers);
  tearDown(resetNotifiers);

  test('vault document supplies the organization slot', () {
    ontologyDomains.value = [doc];

    final slot = kindOntology.slotFor('person', 'organization');
    expect(slot, isNotNull);
    expect(slot?['type'], 'entity');
    expect(slot?['range'], 'organization');
  });

  test('vault slot supplies an entity column', () {
    ontologyDomains.value = [doc];

    final columns = columnsForKind(kindOntology, 'person', const []);
    final matches = columns.where((column) => column.name == 'organization');
    expect(matches, hasLength(1));
    final column = matches.single;
    expect(column.type, ColumnType.entity);
    expect(column.range, 'organization');
    expect(column.label, 'Organization');
  });

  test('ontology rebuilds when vault documents are cleared', () {
    ontologyDomains.value = [doc];
    expect(kindOntology.slotFor('person', 'organization'), isNotNull);

    ontologyDomains.value = const [];
    expect(kindOntology.slotFor('person', 'organization'), isNull);
  });

  test('registry label wins while the vault slot remains available', () {
    kindRegistry.value = {
      'person': {'label': 'Contact'},
    };
    ontologyDomains.value = [doc];

    expect(labelForKind('person'), 'Contact');
    expect(kindOntology.slotFor('person', 'organization'), isNotNull);
  });

  test('ontology is cached when inputs do not change', () {
    ontologyDomains.value = [doc];
    final first = kindOntology;

    expect(identical(kindOntology, first), isTrue);
  });
}
