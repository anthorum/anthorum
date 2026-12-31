import 'dart:io';

import 'package:button_walk/feature_maps.dart';
import 'package:flutter_test/flutter_test.dart';

const _index = '''
features:
  - {id: lamp, title: "Lamp", frames: [hall], mapped: true}
  - {id: door, title: "Door"}
''';

const _lamp = '''
id: lamp
flows:
  - {id: lamp.add, verb: add, expect: "Add lamp", on: [hall]}
  - {id: lamp.view, verb: view, expect: "Lamps", on: [hall, cellar]}
  - {id: lamp.dim, verb: act, expect: "Dim", on: [hall]}
not_needed: {edit: x, remove: x, undo: x, empty: x, error: x}
known_gaps: {lamp.dim: missing}
''';

const _texts = {
  'hall': {'Add lamp', 'All Lamps'},
  'cellar': {'Lamps'},
};

Directory _folder(String index, Map<String, String> maps) {
  final dir = Directory.systemTemp.createTempSync('feature_maps');
  File('${dir.path}/index.yaml').writeAsStringSync(index);
  for (final MapEntry(:key, :value) in maps.entries) {
    File('${dir.path}/$key.yaml').writeAsStringSync(value);
  }
  return dir;
}

Set<String> _textsOn(String screen) => _texts[screen]!;

List<String> _faults(
  String map, {
  String index = _index,
  Set<String> screens = const {'hall', 'cellar'},
}) {
  final dir = _folder(index, {'lamp': map});
  addTearDown(() => dir.deleteSync(recursive: true));
  final maps = readFeatureMaps(dir);
  return [
    ...indexFaults(readFeatureIndex(dir), maps, screens),
    for (final (file, yaml) in maps) ...[
      ...checklistFaults(file, yaml),
      for (final flow in (yaml['flows'] as List).cast<dynamic>())
        ...flowFaults(file, yaml, flow, screens, _textsOn),
    ],
  ];
}

void main() {
  final good = _folder(_index, {'lamp': _lamp});
  tearDownAll(() => good.deleteSync(recursive: true));

  group('declared tests', () {
    testFeatureMaps(
      maps: good,
      screens: _texts.keys.toSet(),
      textsOn: _textsOn,
    );
  });

  test('a good map has no faults', () => expect(_faults(_lamp), isEmpty));

  test('the index: twice, no map, unmarked map, unknown screen', () {
    final faults = _faults(
      _lamp,
      index: '''
features:
  - {id: door, title: "Door", mapped: true}
  - {id: door, title: "Door", frames: [attic]}
''',
    );
    expect(faults, [
      'the index lists door twice',
      'door is marked mapped but has no map',
      'lamp has a map but is not marked mapped in the index',
      'door names attic',
    ]);
  });

  test('the checklist: id, verb, unanswered verb, wrong gap', () {
    final faults = _faults(
      _lamp
          .replaceFirst('id: lamp\n', 'id: light\n')
          .replaceFirst('verb: act', 'verb: fly')
          .replaceFirst('undo: x, ', '')
          .replaceFirst(
            '{lamp.dim: missing}',
            '{lamp.dim: missing, lamp.off: later}',
          ),
      index: _index.replaceFirst('id: lamp', 'id: light'),
    ).join('\n');
    expect(faults, contains('the id is light'));
    expect(faults, contains('lamp.dim: unknown verb "fly"'));
    expect(faults, contains('no flow for "undo"'));
    expect(faults, contains('known_gaps names no flow lamp.off'));
    expect(faults, contains('not "later"'));
  });

  test('an expected text must be on every screen of its flow', () {
    expect(_faults(_lamp.replaceFirst('"Add lamp"', '"Buy lamp"')), [
      'lamp.add: a person expects "Buy lamp" (add) but it is not on [hall]',
    ]);
    expect(_faults(_lamp, screens: {'hall'}), [
      'lamp.view: a person expects "Lamps" (view) but it is not on [cellar]',
    ]);
    expect(_faults(_lamp.replaceFirst('on: [hall]', 'on: []')), [
      'lamp.add: no screen in "on"',
    ]);
  });

  test('known_gaps is a ratchet: a gap that shows must leave the list', () {
    final faults = _faults(_lamp.replaceFirst('"Dim"', '"Add"'));
    expect(faults.single, startsWith('lamp.dim now shows on every screen'));
  });
}
