import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/constants.dart';

void main() {
  test('registry icon and label override built-ins', () {
    final registry = {
      'person': {'icon': 'science', 'label': 'Researcher'},
    };
    expect(iconForKind('person', registry: registry), Icons.science_outlined);
    expect(labelForKind('person', registry: registry), 'Researcher');
  });

  test('unknown icons and malformed entries fall back to built-ins', () {
    final registry = {
      'person': {'icon': 'future-icon', 'label': ''},
      'lab': {'icon': 'future-icon'},
      'place': 'invalid',
    };
    expect(iconForKind('person', registry: registry), Icons.person_outline);
    expect(labelForKind('person', registry: registry), 'Person');
    expect(iconForKind('lab', registry: registry), Icons.description_outlined);
    expect(
      iconForKind('place', registry: registry),
      Icons.location_on_outlined,
    );
    expect(labelForKind('lab', registry: registry), 'Entity');
  });

  test('thesis kinds have their own labels', () {
    expect(labelForKind('paper', registry: const {}), 'Paper');
    expect(labelForKind('chapter', registry: const {}), 'Chapter');
    expect(labelForKind('typst-file', registry: const {}), 'Typst file');
  });

  test('helpers use the active app registry', () {
    final previous = kindRegistry.value;
    addTearDown(() => kindRegistry.value = previous);
    kindRegistry.value = {
      'lab': {'icon': 'science', 'label': 'Lab'},
    };
    expect(iconForKind('lab'), Icons.science_outlined);
    expect(labelForKind('lab'), 'Lab');
  });
}
