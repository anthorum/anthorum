// Feature maps: every yaml file in a folder lists what a person expects to do
// with one feature, written from human logic first, and each expected text must
// show on the screens it belongs on. `index.yaml` in the same folder lists the
// features. A screen is any name the app chooses; the app says which names
// there are and which texts each shows.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// The human checklist every map answers: each verb has a flow or a reason
/// in `not_needed`.
const verbs = {'add', 'view', 'edit', 'remove', 'undo', 'empty', 'error'};

/// Extra verbs a flow may use beyond the checklist.
const extraVerbs = {'scope', 'act'};

/// The features of `index.yaml` in [maps].
List<YamlMap> readFeatureIndex(Directory maps) =>
    (loadYaml(File('${maps.path}/index.yaml').readAsStringSync())['features']
            as YamlList)
        .cast<YamlMap>();

/// The maps in [maps], each with its file path, in the order of the paths.
List<(String, YamlMap)> readFeatureMaps(Directory maps) => [
  for (final f in maps.listSync().whereType<File>().where(
    (f) => f.path.endsWith('.yaml') && f.uri.pathSegments.last != 'index.yaml',
  ))
    (f.path, loadYaml(f.readAsStringSync()) as YamlMap),
]..sort((a, b) => a.$1.compareTo(b.$1));

/// The index lists every feature once, has a map for each mapped one, and
/// names only screens that exist.
List<String> indexFaults(
  List<YamlMap> index,
  List<(String, YamlMap)> maps,
  Set<String> screens,
) {
  final ids = [for (final f in index) f['id'] as String];
  final mapped = {
    for (final f in index)
      if (f['mapped'] == true) f['id'] as String,
  };
  final found = {for (final (_, map) in maps) map['id'] as String};
  final seen = <String>{};
  return [
    for (final id in ids)
      if (!seen.add(id)) 'the index lists $id twice',
    for (final id in mapped.difference(found))
      '$id is marked mapped but has no map',
    for (final id in found.difference(mapped))
      '$id has a map but is not marked mapped in the index',
    for (final f in index)
      for (final frame
          in (f['frames'] as YamlList? ?? YamlList()).cast<String>())
        if (!screens.contains(frame)) '${f['id']} names $frame',
  ];
}

Map<String, String> _strings(YamlMap map, String key) =>
    (map[key] as YamlMap? ?? YamlMap()).cast<String, String>();

/// The map in [file] answers the whole checklist, with known verbs, and its
/// known gaps name its own flows.
List<String> checklistFaults(String file, YamlMap map) {
  final flows = (map['flows'] as YamlList).cast<YamlMap>();
  final notNeeded = _strings(map, 'not_needed');
  final used = {for (final f in flows) f['verb'] as String};
  final ids = {for (final f in flows) f['id']};
  final name = File(file).uri.pathSegments.last;
  return [
    if (name != '${map['id']}.yaml') '$file: the id is ${map['id']}',
    for (final f in flows)
      if (!verbs.contains(f['verb']) && !extraVerbs.contains(f['verb']))
        '${f['id']}: unknown verb "${f['verb']}"',
    for (final verb in verbs)
      if (!used.contains(verb) && !notNeeded.containsKey(verb))
        '$file: no flow for "$verb" and no reason in not_needed',
    for (final gap in _strings(map, 'known_gaps').entries) ...[
      if (!ids.contains(gap.key)) '$file: known_gaps names no flow ${gap.key}',
      if (!const {'missing', 'unframed'}.contains(gap.value))
        '${gap.key}: a gap is missing or unframed, not "${gap.value}"',
    ],
  ];
}

/// The text [flow] expects is on all its screens. `known_gaps` is a ratchet:
/// a flow listed there must still be absent from some screen.
List<String> flowFaults(
  String file,
  YamlMap map,
  YamlMap flow,
  Set<String> screens,
  Set<String> Function(String screen) textsOn,
) {
  final id = flow['id'] as String;
  final on = (flow['on'] as YamlList).cast<String>();
  if (on.isEmpty) return ['$id: no screen in "on"'];
  final absent = [
    for (final screen in on)
      if (!screens.contains(screen) ||
          !textsOn(screen).any((t) => t.contains(flow['expect'] as String)))
        screen,
  ];
  if (_strings(map, 'known_gaps').containsKey(id)) {
    return [
      if (absent.isEmpty)
        '$id now shows on every screen: remove it from known_gaps in $file',
    ];
  }
  return [
    if (absent.isNotEmpty)
      '$id: a person expects "${flow['expect']}" '
          '(${flow['why'] ?? flow['verb']}) but it is not on $absent',
  ];
}

void _expectNone(List<String> faults) =>
    expect(faults, isEmpty, reason: faults.join('\n'));

/// Declares the tests of the feature maps in [maps]. [screens] are the names
/// the maps and the index may use, [textsOn] gives the texts one of them shows.
void testFeatureMaps({
  required Directory maps,
  required Set<String> screens,
  required Set<String> Function(String screen) textsOn,
}) {
  final features = readFeatureMaps(maps);
  final index = readFeatureIndex(maps);

  test(
    'the index lists every feature once, and maps exist for mapped ones',
    () => _expectNone(indexFaults(index, features, screens)),
  );

  for (final (file, map) in features) {
    group(map['id'] as String, () {
      test(
        'answers the whole human checklist',
        () => _expectNone(checklistFaults(file, map)),
      );

      for (final flow in (map['flows'] as YamlList).cast<YamlMap>()) {
        test(
          '${flow['id']}: "${flow['expect']}" ${flow['verb']}',
          () => _expectNone(flowFaults(file, map, flow, screens, textsOn)),
        );
      }
    });
  }
}
