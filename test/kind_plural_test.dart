import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/constants.dart';

void main() {
  test('built-in kinds have plural labels', () {
    const plurals = {
      'person': 'People',
      'organization': 'Organizations',
      'place': 'Places',
      'paper': 'Papers',
      'article': 'Articles',
      'note': 'Notes',
      'screenshot': 'Screenshots',
      'project': 'Projects',
      'task': 'Tasks',
      'idea': 'Ideas',
      'file': 'Files',
    };

    for (final entry in plurals.entries) {
      expect(
        pluralLabelForKind(entry.key, registry: const {}),
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('kinds without natural plurals keep their labels', () {
    const labels = {
      'daily': 'Journal',
      'research': 'Research',
      'audio': 'Audio',
    };

    for (final entry in labels.entries) {
      expect(
        pluralLabelForKind(entry.key, registry: const {}),
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('every labeled built-in kind has a nonempty plural', () {
    const kinds = [
      'note',
      'daily',
      'article',
      'audio',
      'task',
      'file',
      'project',
      'research',
      'idea',
      'screenshot',
      'person',
      'org',
      'organization',
      'company',
      'place',
      'website',
      'event',
      'paper',
      'chapter',
      'typst-file',
    ];

    for (final kind in kinds) {
      if (labelForKind(kind, registry: const {}) == 'Entity') continue;
      expect(
        pluralLabelForKind(kind, registry: const {}).trim(),
        isNotEmpty,
        reason: kind,
      );
    }
  });

  test('registry plural overrides the kind label', () {
    const registry = {
      'storage': {'label': 'Storage', 'plural': 'Storage units'},
    };

    expect(pluralLabelForKind('storage', registry: registry), 'Storage units');
  });

  test('registry label without plural is used as is', () {
    const registry = {
      'person': {'label': 'Contact'},
      'lab': {'label': 'Lab'},
    };

    expect(pluralLabelForKind('person', registry: registry), 'Contact');
    expect(pluralLabelForKind('lab', registry: registry), 'Lab');
  });

  test('unknown kind keeps labelForKind fallback', () {
    expect(
      pluralLabelForKind('mystery-kind', registry: const {}),
      labelForKind('mystery-kind', registry: const {}),
    );
  });

  test(
    'a registry label that only repeats the built-in name keeps the plural',
    () {
      // Real vaults carry {"person": {"label": "Person"}} in kinds.json (W56.T23).
      const registry = <String, dynamic>{
        'person': {'label': 'Person'},
        'organization': {'label': 'organization'},
        'place': {'label': ' Place '},
      };
      expect(pluralLabelForKind('person', registry: registry), 'People');
      expect(
        pluralLabelForKind('organization', registry: registry),
        'Organizations',
      );
      expect(pluralLabelForKind('place', registry: registry), 'Places');
    },
  );
}
